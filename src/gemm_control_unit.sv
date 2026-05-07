///////////////////////////////////////////////////////////////////////////////
// Module: gemm_control_unit.sv
// Description: Control Unit for the FP4 GEMM Tiny Tapeout (2x2) design.
//              Wraps gemm_fsm and generates all hardware control signals.
//
// Responsibilities:
//   H_PE_EN / V_PE_EN  : stream-cycle-gated systolic enables
//   ld_bias / bias_bus  : one-hot column bias load in LOAD sub-phases 0..1
//   scale_reg capture   : {ui_in, uio_in} stored in LOAD sub-phase 2
//   quant_en            : per-lane staggered enables (4 total, 1 fires/cycle)
//   scale               : single shared scale register
//   uio_oe / uio_out    : all-output during DRAIN, carries FP4 results
//   uo_out              : 8-bit status bus (always output)
//
// PE enable derivation for 2x2 array (1 cycle per hop east or south):
//   H_PE_EN[0] = pe_en_0  (row 0: no extra delay)
//   H_PE_EN[1] = pe_en_1  (row 1: 1-cycle delay to match south v_en pipeline)
//   V_PE_EN[0] = pe_en_0  (col 0: no east delay)
//   V_PE_EN[1] = pe_en_1  (col 1: 1-cycle east delay)
//
// Quant stagger (1 shared FloatP16x4):
//   Lane 0 (PE[0][0]): stream_cnt == K
//   Lane 1 (PE[0][1]): stream_cnt == K+1
//   Lane 2 (PE[1][0]): stream_cnt == K+2 (acc stable from K)
//   Lane 3 (PE[1][1]): drain_cnt  == 0   (acc stable from K+1)
//
// Lane-to-PE mapping (matches gemm_top col_out flattening):
//   Lane 0 = PE[row=0][col=0] = col_out[0] = sa_out[0][0]
//   Lane 1 = PE[row=0][col=1] = col_out[1] = sa_out[1][0]
//   Lane 2 = PE[row=1][col=0] = col_out[2] = sa_out[0][1]
//   Lane 3 = PE[row=1][col=1] = col_out[3] = sa_out[1][1]
//
// Drain output (uio_out):
//   drain_cnt=0: {y[1], y[0]} = row-0 results (col1 upper, col0 lower)
//   drain_cnt=1: {y[3], y[2]} = row-1 results (col1 upper, col0 lower)
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_control_unit #(
    parameter ROWS      = 2,
    parameter COLS      = 2,
    parameter ACC_WIDTH = 16,
    parameter FP4_WIDTH = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    // Tiny Tapeout pin inputs
    input  logic [7:0]  ui_in,
    input  logic [7:0]  uio_in,

    // Vector unit FP4 result bus: y_out_vec[lane] (flattened ROWS*COLS lanes)
    input  logic [ROWS*COLS-1:0][FP4_WIDTH-1:0]  y_out_vec,

    // Systolic array control
    output logic [ROWS-1:0]      H_PE_EN,
    output logic [COLS-1:0]      V_PE_EN,
    output logic [ACC_WIDTH-1:0] bias_bus,
    output logic [COLS-1:0]      ld_bias,

    // Vector unit control
    output logic [ROWS*COLS-1:0] quant_en,
    output logic                 relu_en,
    output logic [ACC_WIDTH-1:0] scale,

    // Tiny Tapeout pin outputs
    output logic [7:0]  uio_out,
    output logic [7:0]  uio_oe,
    output logic [7:0]  uo_out
);

    ///////////////////////////////////////////////////////////////////////////
    // FSM instantiation
    ///////////////////////////////////////////////////////////////////////////
    logic [2:0]  state;
    logic [1:0]  load_cnt;
    logic [8:0]  stream_cnt;
    logic        drain_cnt;
    logic [7:0]  K_LEN_r;
    logic        RELU_EN_r, SKIP_BIAS_r, SKIP_SCALE_r;
    logic        load_active, stream_active, drain_active, tile_done;

    gemm_fsm u_fsm (
        .clk          (clk),
        .rst_n        (rst_n),
        .ui_in        (ui_in),
        .uio_in       (uio_in),
        .state_out    (state),
        .load_cnt     (load_cnt),
        .stream_cnt   (stream_cnt),
        .drain_cnt    (drain_cnt),
        .K_LEN_r      (K_LEN_r),
        .RELU_EN_r    (RELU_EN_r),
        .SKIP_BIAS_r  (SKIP_BIAS_r),
        .SKIP_SCALE_r (SKIP_SCALE_r),
        .load_active  (load_active),
        .stream_active(stream_active),
        .drain_active (drain_active),
        .tile_done    (tile_done)
    );

    ///////////////////////////////////////////////////////////////////////////
    // PE enable chain
    //
    // pe_en_0: high while stream_cnt < K_LEN_r
    // pe_en_1: 1-cycle flop delay of pe_en_0
    //
    // H_PE_EN[0] = pe_en_0  (row 0 — no south delay)
    // H_PE_EN[1] = pe_en_1  (row 1 — matches 1-cycle south v_en propagation)
    // V_PE_EN[0] = pe_en_0  (col 0 — no east delay)
    // V_PE_EN[1] = pe_en_1  (col 1 — 1-cycle east delay)
    ///////////////////////////////////////////////////////////////////////////
    logic [8:0] K_ext;
    assign K_ext = {1'b0, K_LEN_r};

    logic pe_en_0, pe_en_1;
    assign pe_en_0 = stream_active && (stream_cnt < K_ext);

    always_ff @(posedge clk, negedge rst_n) begin
        if (!rst_n) pe_en_1 <= 1'b0;
        else        pe_en_1 <= pe_en_0;
    end

    assign H_PE_EN[0] = pe_en_0;
    assign H_PE_EN[1] = pe_en_1;
    assign V_PE_EN[0] = pe_en_0;
    assign V_PE_EN[1] = pe_en_1;

    ///////////////////////////////////////////////////////////////////////////
    // ld_bias and bias_bus
    //
    // LOAD sub-phases 0..1: one-hot ld_bias[j] per cycle.
    // bias_bus = {ui_in, uio_in}.
    ///////////////////////////////////////////////////////////////////////////
    always_comb begin
        ld_bias  = 2'b00;
        bias_bus = '0;
        if (load_active && !SKIP_BIAS_r) begin
            bias_bus = {ui_in, uio_in};
            if (load_cnt == 2'd0) ld_bias = 2'b01;
            if (load_cnt == 2'd1) ld_bias = 2'b10;
        end
    end

    ///////////////////////////////////////////////////////////////////////////
    // Scale register (single shared scale for all 4 lanes)
    //
    // Captured at LOAD sub-phase load_cnt=2.
    // Preserved across tiles when SKIP_SCALE_r is set.
    ///////////////////////////////////////////////////////////////////////////
    logic [ACC_WIDTH-1:0] scale_reg;

    always_ff @(posedge clk) begin
        if (load_active && !SKIP_SCALE_r && (load_cnt == 2'd2))
            scale_reg <= {ui_in, uio_in};
    end

    assign scale   = scale_reg;
    assign relu_en = RELU_EN_r;

    ///////////////////////////////////////////////////////////////////////////
    // Quantization enables (one lane per cycle, quant_en is one-hot)
    //
    // Lane 0 (PE[0][0]): stream_cnt == K
    // Lane 1 (PE[0][1]): stream_cnt == K+1
    // Lane 2 (PE[1][0]): stream_cnt == K+2 (= stream_exit; acc stable from K)
    // Lane 3 (PE[1][1]): drain_cnt  == 0   (acc stable from K+1)
    ///////////////////////////////////////////////////////////////////////////
    assign quant_en[0] = stream_active && (stream_cnt == K_ext);
    assign quant_en[1] = stream_active && (stream_cnt == K_ext + 9'd1);
    assign quant_en[2] = stream_active && (stream_cnt == K_ext + 9'd2);
    assign quant_en[3] = drain_active  && (drain_cnt  == 1'b0);

    ///////////////////////////////////////////////////////////////////////////
    // Bidirectional pin control
    //
    // uio_oe: all-output during DRAIN, all-input otherwise
    // uio_out:
    //   drain_cnt=0: {y[1], y[0]} — row 0 (col1 upper nibble, col0 lower)
    //   drain_cnt=1: {y[3], y[2]} — row 1 (col1 upper nibble, col0 lower)
    ///////////////////////////////////////////////////////////////////////////
    assign uio_oe = drain_active ? 8'hFF : 8'h00;

    always_comb begin
        uio_out = 8'h00;
        if (drain_active)
            uio_out = drain_cnt ? {y_out_vec[3], y_out_vec[2]}
                                : {y_out_vec[1], y_out_vec[0]};
    end

    ///////////////////////////////////////////////////////////////////////////
    // Status bus: uo_out[7:0] (always output)
    //   [2:0]  phase      : FSM state encoding
    //   [3]    busy       : 1 in any non-IDLE state
    //   [4]    drain_valid: 1 during both DRAIN cycles
    //   [5]    drain_cnt  : 0=first, 1=second drain cycle
    //   [6]    tile_done  : 1-cycle pulse on last DRAIN cycle
    //   [7]    BLANK
    ///////////////////////////////////////////////////////////////////////////
    assign uo_out[2:0] = state;
    assign uo_out[3]   = (state != 3'b000);
    assign uo_out[4]   = drain_active;
    assign uo_out[5]   = drain_active && drain_cnt;
    assign uo_out[6]   = tile_done;
    assign uo_out[7]   = 1'b0;

endmodule