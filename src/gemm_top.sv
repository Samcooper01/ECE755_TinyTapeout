///////////////////////////////////////////////////////////////////////////////
// Module: gemm_top.sv
// Description: Tiny Tapeout top-level wrapper for the FP4 GEMM 2x2 Core.
//
// Integrates:
//   gemm_control_unit  : FSM + all datapath control signals
//   gemm_systolic_array: 2x2 output-stationary PE mesh (ROWS=2, COLS=2)
//   vector_unit        : 4-lane FP16->FP4 quantizer (1 shared FloatP16x4)
//
// Pin mapping:
//   ui_in[7:0]  : primary input bus
//     [3:0]  a_row0   (FP4 activation, row 0)         during STREAM
//     [7:4]  a_row1   (FP4 activation, row 1)         during STREAM
//     [7:0]  K_LEN[7:0]                               during CFG
//     [7:0]  bias/scale upper byte                    during LOAD
//     [0]    START pulse                               during IDLE
//
//   uio[7:0] : bidirectional bus
//     Input during IDLE/CFG/LOAD/STREAM:
//       [0]    RELU_EN                                 during CFG
//       [1]    SKIP_BIAS                               during CFG
//       [2]    SKIP_SCALE                              during CFG
//       [3:0]  w_col0 (FP4 weight, col 0)             during STREAM
//       [7:4]  w_col1 (FP4 weight, col 1)             during STREAM
//       [7:0]  bias/scale lower byte                  during LOAD
//     Output during DRAIN:
//       drain_cnt=0: {y[row0,col1], y[row0,col0]}
//       drain_cnt=1: {y[row1,col1], y[row1,col0]}
//
//   uo_out[7:0] : status bus (always output)
//     [2:0]  phase[2:0]    FSM state
//     [3]    busy
//     [4]    drain_valid
//     [5]    drain_cnt     0=row-0 results, 1=row-1 results
//     [6]    tile_done     1-cycle pulse
//     [7]    reserved (0)
//
// Lane-to-PE flattening (col_out / y_out):
//   Lane 0 = PE[row=0][col=0] = sa_out[col=0][row=0]
//   Lane 1 = PE[row=0][col=1] = sa_out[col=1][row=0]
//   Lane 2 = PE[row=1][col=0] = sa_out[col=0][row=1]
//   Lane 3 = PE[row=1][col=1] = sa_out[col=1][row=1]
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_top #(
    parameter ROWS      = 2,
    parameter COLS      = 2,
    parameter ACT_WIDTH = 4,
    parameter WGT_WIDTH = 4,
    parameter ACC_WIDTH = 16,
    parameter FP4_WIDTH = 4
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ena,

    // Tiny Tapeout standard pin interface
    input  logic [7:0]  ui_in,
    output logic [7:0]  uo_out,
    input  logic [7:0]  uio_in,
    output logic [7:0]  uio_out,
    output logic [7:0]  uio_oe
);

    logic _unused_ena;
    assign _unused_ena = ena;

    localparam LANES = ROWS * COLS;  // 4

    ///////////////////////////////////////////////////////////////////////////
    // Internal control signals
    ///////////////////////////////////////////////////////////////////////////
    logic [ROWS-1:0]     h_pe_en;
    logic [COLS-1:0]     v_pe_en;
    logic [ACC_WIDTH-1:0] bias_bus;
    logic [COLS-1:0]     ld_bias;

    logic [LANES-1:0]    quant_en;
    logic                relu_en;
    logic [ACC_WIDTH-1:0] scale;

    ///////////////////////////////////////////////////////////////////////////
    // Internal datapath signals
    ///////////////////////////////////////////////////////////////////////////
    logic [ROWS-1:0][ACT_WIDTH-1:0]              i_col;
    logic [COLS-1:0][WGT_WIDTH-1:0]              w_row;
    logic [COLS-1:0][ROWS-1:0][ACC_WIDTH-1:0]    sa_out;   // 2D: [col][row]
    logic [LANES-1:0][ACC_WIDTH-1:0]             col_out;  // flattened lanes
    logic [LANES-1:0][FP4_WIDTH-1:0]             y_out;

    ///////////////////////////////////////////////////////////////////////////
    // Activation and weight routing (during STREAM):
    //   ui_in[3:0]  -> a_row0    ui_in[7:4]  -> a_row1
    //   uio_in[3:0] -> w_col0    uio_in[7:4] -> w_col1
    ///////////////////////////////////////////////////////////////////////////
    assign i_col[0] = ui_in[3:0];
    assign i_col[1] = ui_in[7:4];
    assign w_row[0] = uio_in[3:0];
    assign w_row[1] = uio_in[7:4];

    ///////////////////////////////////////////////////////////////////////////
    // Flatten sa_out[col][row] -> col_out[lane]
    //   Lane j+col*COLS maps row j, col col (j=row index, iterating row-major)
    //   Simpler: lane = col + row*COLS
    //     col_out[0] = sa_out[0][0]  (col=0, row=0)
    //     col_out[1] = sa_out[1][0]  (col=1, row=0)
    //     col_out[2] = sa_out[0][1]  (col=0, row=1)
    //     col_out[3] = sa_out[1][1]  (col=1, row=1)
    ///////////////////////////////////////////////////////////////////////////
    genvar j;
    generate
        for (j = 0; j < COLS; j++) begin : col_flat_gen
            assign col_out[j]        = sa_out[j][0];  // col j, row 0
            assign col_out[j + COLS] = sa_out[j][1];  // col j, row 1
        end
    endgenerate

    ///////////////////////////////////////////////////////////////////////////
    // Control unit
    ///////////////////////////////////////////////////////////////////////////
    gemm_control_unit #(
        .ROWS(ROWS), .COLS(COLS),
        .ACC_WIDTH(ACC_WIDTH), .FP4_WIDTH(FP4_WIDTH)
    ) u_ctrl (
        .clk        (clk),
        .rst_n      (rst_n),
        .ui_in      (ui_in),
        .uio_in     (uio_in),
        .y_out_vec  (y_out),
        .H_PE_EN    (h_pe_en),
        .V_PE_EN    (v_pe_en),
        .bias_bus   (bias_bus),
        .ld_bias    (ld_bias),
        .quant_en   (quant_en),
        .relu_en    (relu_en),
        .scale      (scale),
        .uio_out    (uio_out),
        .uio_oe     (uio_oe),
        .uo_out     (uo_out)
    );

    ///////////////////////////////////////////////////////////////////////////
    // Systolic array (2x2)
    ///////////////////////////////////////////////////////////////////////////
    gemm_systolic_array #(
        .ROWS(ROWS), .COLS(COLS),
        .ACT_WIDTH(ACT_WIDTH), .WGT_WIDTH(WGT_WIDTH), .ACC_WIDTH(ACC_WIDTH)
    ) u_sa (
        .clk        (clk),
        .i_col      (i_col),
        .w_row      (w_row),
        .h_pe_en    (h_pe_en),
        .v_pe_en    (v_pe_en),
        .bias       (bias_bus),
        .ld_bias    (ld_bias),
        .sa_out     (sa_out)
    );

    ///////////////////////////////////////////////////////////////////////////
    // Vector unit (4 lanes, 1 shared FloatP16x4)
    ///////////////////////////////////////////////////////////////////////////
    vector_unit #(
        .FP16_WIDTH(ACC_WIDTH),
        .FP4_WIDTH(FP4_WIDTH),
        .LANES(LANES)
    ) u_vu (
        .clk        (clk),
        .relu_en    (relu_en),
        .quant_en   (quant_en),
        .col_out    (col_out),
        .scale      (scale),
        .y_out      (y_out)
    );

endmodule