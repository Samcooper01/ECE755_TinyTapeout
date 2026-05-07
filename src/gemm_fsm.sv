///////////////////////////////////////////////////////////////////////////////
// Module: gemm_fsm.sv
// Description: Streaming FSM for the FP4 GEMM Tiny Tapeout (2x2) design.
//
//   Five states: IDLE, CFG, LOAD, STREAM, DRAIN
//
//   IDLE   : indefinite, waits for START pulse on ui_in[0]
//   CFG    : 1 cycle, captures K_LEN and control flags
//   LOAD   : 0..2 cycles; sub-phases skipped per SKIP_BIAS/SKIP_SCALE
//              load_cnt=0: bias col0
//              load_cnt=1: bias col1
//              load_cnt=2: shared scale
//   STREAM : K+3 cycles (stream_cnt 0..K+2)
//            quant stagger: lanes 0-2 fire at K,K+1,K+2; lane 3 at drain_cnt=0
//   DRAIN  : 2 cycles (drain_cnt 0..1)
//
// Counter ranges:
//   load_cnt   [1:0]  0..2
//   stream_cnt [8:0]  0..K+2  (K up to 256)
//   drain_cnt  [0]    0..1
//
// Config registers (captured in CFG, valid from LOAD onward):
//   K_LEN_r       [7:0]  inner dimension K, 1-256
//   RELU_EN_r     [0]    enable ReLU in vector unit during drain
//   SKIP_BIAS_r   [0]    skip bias load sub-phases (chained tiles)
//   SKIP_SCALE_r  [0]    skip scale load sub-phases (chained tiles)
//
// uio_in CFG mapping:
//   uio_in[0]   = RELU_EN
//   uio_in[1]   = SKIP_BIAS
//   uio_in[2]   = SKIP_SCALE
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_fsm (
    input  logic        clk,
    input  logic        rst_n,

    // Input bus, sampled for START detection and config capture
    input  logic [7:0]  ui_in,
    input  logic [7:0]  uio_in,

    // Current FSM state (directly encodes phase[2:0] for status bus)
    output logic [2:0]  state_out,

    // Sub-phase counters (registered)
    output logic [1:0]  load_cnt,
    output logic [8:0]  stream_cnt,
    output logic        drain_cnt,

    // Config registers (valid from LOAD phase onward)
    output logic [7:0]  K_LEN_r,
    output logic        RELU_EN_r,
    output logic        SKIP_BIAS_r,
    output logic        SKIP_SCALE_r,

    // Phase-active flags (combinational decode of state)
    output logic        load_active,
    output logic        stream_active,
    output logic        drain_active,

    // 1-cycle pulse asserted on the last DRAIN cycle
    output logic        tile_done
);

    ///////////////////////////////////////////////////////////////////////////
    // State encoding
    ///////////////////////////////////////////////////////////////////////////
    typedef enum logic [2:0] {
        IDLE   = 3'b000,
        CFG    = 3'b001,
        LOAD   = 3'b010,
        STREAM = 3'b011,
        DRAIN  = 3'b100
    } state_t;

    state_t state, next_state;

    ///////////////////////////////////////////////////////////////////////////
    // Internal registers
    ///////////////////////////////////////////////////////////////////////////
    logic [1:0] load_cnt_r;
    logic [8:0] stream_cnt_r;
    logic       drain_cnt_r;

    logic [7:0] K_LEN_r_int;
    logic       RELU_EN_r_int;
    logic       SKIP_BIAS_r_int;
    logic       SKIP_SCALE_r_int;

    // STREAM exit threshold (hardcoded for 2x2):
    //   stream_cnt == K+2  (lanes 0,1,2 quant at K,K+1,K+2; lane 3 at drain_cnt=0)
    logic [8:0] stream_exit;
    assign stream_exit = {1'b0, K_LEN_r_int} + 9'd2;

    ///////////////////////////////////////////////////////////////////////////
    // State register
    ///////////////////////////////////////////////////////////////////////////
    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) state <= IDLE;
        else        state <= next_state;
    end

    ///////////////////////////////////////////////////////////////////////////
    // Config register capture (single cycle while state == CFG)
    //
    // ui_in[7:0]  = K_LEN
    // uio_in[0]   = RELU_EN
    // uio_in[1]   = SKIP_BIAS
    // uio_in[2]   = SKIP_SCALE
    ///////////////////////////////////////////////////////////////////////////
    always_ff @(posedge clk) begin
        if (state == CFG) begin
            K_LEN_r_int      <= ui_in[7:0];
            RELU_EN_r_int    <= uio_in[0];
            SKIP_BIAS_r_int  <= uio_in[1];
            SKIP_SCALE_r_int <= uio_in[2];
        end
    end

    ///////////////////////////////////////////////////////////////////////////
    // Counter register logic
    //
    // load_cnt sub-phases (2x2 hardcoded):
    //   0: bias col0   1: bias col1   2: shared scale
    //   SKIP_BIAS jump: load_cnt -> 2 (skip to scale)
    //   SKIP_SCALE exit: at load_cnt==1 (end of bias)
    //   Full exit:       at load_cnt==2 (end of scale)
    ///////////////////////////////////////////////////////////////////////////
    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) begin
            load_cnt_r   <= 2'd0;
            stream_cnt_r <= 9'd0;
            drain_cnt_r  <= 1'b0;
        end
        else begin
            case (state)
                CFG: begin
                    load_cnt_r   <= 2'd0;
                    stream_cnt_r <= 9'd0;
                    drain_cnt_r  <= 1'b0;
                end

                LOAD: begin
                    if (load_cnt_r == 2'd0 && SKIP_BIAS_r_int)
                        load_cnt_r <= 2'd2;  // jump to scale sub-phase
                    else
                        load_cnt_r <= load_cnt_r + 2'd1;
                end

                STREAM: stream_cnt_r <= stream_cnt_r + 9'd1;

                DRAIN:  drain_cnt_r  <= drain_cnt_r + 1'b1;

                default: begin
                    load_cnt_r   <= 2'd0;
                    stream_cnt_r <= 9'd0;
                    drain_cnt_r  <= 1'b0;
                end
            endcase
        end
    end

    ///////////////////////////////////////////////////////////////////////////
    // Next-state logic
    ///////////////////////////////////////////////////////////////////////////
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (ui_in[0])
                    next_state = CFG;
            end

            CFG: begin
                // Skip LOAD entirely if both bias and scale are skipped
                if (uio_in[1] && uio_in[2])
                    next_state = STREAM;
                else
                    next_state = LOAD;
            end

            LOAD: begin
                if ((load_cnt_r == 2'd1 && SKIP_SCALE_r_int) ||
                    (load_cnt_r == 2'd2))
                    next_state = STREAM;
            end

            STREAM: begin
                if (stream_cnt_r == stream_exit)
                    next_state = DRAIN;
            end

            DRAIN: begin
                if (drain_cnt_r == 1'b1)
                    next_state = IDLE;
            end

            default: next_state = IDLE;
        endcase
    end

    ///////////////////////////////////////////////////////////////////////////
    // Output assignments
    ///////////////////////////////////////////////////////////////////////////
    assign state_out     = state;
    assign load_cnt      = load_cnt_r;
    assign stream_cnt    = stream_cnt_r;
    assign drain_cnt     = drain_cnt_r;

    assign K_LEN_r       = K_LEN_r_int;
    assign RELU_EN_r     = RELU_EN_r_int;
    assign SKIP_BIAS_r   = SKIP_BIAS_r_int;
    assign SKIP_SCALE_r  = SKIP_SCALE_r_int;

    assign load_active   = (state == LOAD);
    assign stream_active = (state == STREAM);
    assign drain_active  = (state == DRAIN);

    // tile_done: 1-cycle pulse on the last DRAIN cycle
    assign tile_done = drain_active && (drain_cnt_r == 1'b1);
endmodule