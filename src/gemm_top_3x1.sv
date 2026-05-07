///////////////////////////////////////////////////////////////////////////////
// Module: gemm_top_3x1.sv
// Description: Simplified Tiny Tapeout wrapper for 3x1 GEMM array
//
// Integrates:
//   gemm_systolic_array_3x1: 3 rows × 1 column PE array
//   vector_unit_3lane      : 3-lane FP16->FP4 quantizer
//
// Simplified design without complex FSM - direct datapath control
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_top_3x1 #(
    parameter ARRAY_ROWS = 3,
    parameter ARRAY_COLS = 1,
    parameter ACT_WIDTH  = 4,
    parameter WGT_WIDTH  = 4,
    parameter ACC_WIDTH  = 16,
    parameter FP4_WIDTH  = 4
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

    // Suppress unused warning
    logic _unused_ena;
    assign _unused_ena = ena;

    ///////////////////////////////////////////////////////////////////////////
    // Simple control signals
    ///////////////////////////////////////////////////////////////////////////
    logic [ARRAY_ROWS-1:0] h_pe_en;
    logic v_pe_en;
    logic [ACC_WIDTH-1:0]  bias;
    logic [ARRAY_ROWS-1:0] ld_bias;
    
    logic [ARRAY_ROWS-1:0] quant_en;
    logic relu_en;
    logic [ACC_WIDTH-1:0]  scale;

    ///////////////////////////////////////////////////////////////////////////
    // Datapath signals
    ///////////////////////////////////////////////////////////////////////////
    logic [ARRAY_ROWS-1:0][ACT_WIDTH-1:0] i_col;
    logic [WGT_WIDTH-1:0] w_in;
    logic [ARRAY_COLS-1:0][ARRAY_ROWS-1:0][ACC_WIDTH-1:0] sa_out;
    logic [ARRAY_ROWS-1:0][FP4_WIDTH-1:0] y_out;

    ///////////////////////////////////////////////////////////////////////////
    // Input mapping
    // ui_in[3:0]   = activation row 0
    // ui_in[7:4]   = activation row 1
    // uio_in[3:0]  = activation row 2
    // uio_in[7:4]  = weight input
    ///////////////////////////////////////////////////////////////////////////
    assign i_col[0] = ui_in[3:0];
    assign i_col[1] = ui_in[7:4];
    assign i_col[2] = uio_in[3:0];
    assign w_in     = uio_in[7:4];

    ///////////////////////////////////////////////////////////////////////////
    // Simple control - always enabled for continuous operation
    ///////////////////////////////////////////////////////////////////////////
    assign h_pe_en = 3'b111;  // All rows enabled
    assign v_pe_en = 1'b1;    // Column enabled
    assign ld_bias = 3'b000;  // No bias loading (accumulate mode)
    assign bias = 16'h0000;   // Zero bias
    
    assign quant_en = 3'b111; // All quantizers enabled
    assign relu_en = 1'b0;    // No RELU
    assign scale = 16'h3C00;  // FP16 value of 1.0 (no scaling)

    ///////////////////////////////////////////////////////////////////////////
    // Output mapping
    // uo_out[3:0]  = quantized output row 0
    // uo_out[7:4]  = quantized output row 1
    // uio_out[3:0] = quantized output row 2
    // uio_out[7:4] = status/unused
    ///////////////////////////////////////////////////////////////////////////
    assign uo_out = {y_out[1], y_out[0]};
    assign uio_out = {4'b0000, y_out[2]};
    
    // Set bidirectional pins as outputs during operation
    assign uio_oe = 8'b11110000;  // Upper 4 bits output, lower 4 bits input

    ///////////////////////////////////////////////////////////////////////////
    // 3x1 Systolic array
    ///////////////////////////////////////////////////////////////////////////
    gemm_systolic_array_3x1 u_sa (
        .clk      (clk),
        .i_col    (i_col),
        .w_row    ({w_in}),
        .h_pe_en  (h_pe_en),
        .v_pe_en  ({v_pe_en}),
        .bias     (bias),
        .ld_bias  (ld_bias),
        .sa_out   (sa_out)
    );

    ///////////////////////////////////////////////////////////////////////////
    // 3-lane vector unit
    ///////////////////////////////////////////////////////////////////////////
    vector_unit_3lane u_vu (
        .clk      (clk),
        .relu_en  (relu_en),
        .quant_en (quant_en),
        .col_out  (sa_out[0]),  // All 3 rows from single column
        .scale    (scale),
        .y_out    (y_out)
    );

endmodule