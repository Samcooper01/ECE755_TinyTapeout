///////////////////////////////////////////////////////////////////////////////
// Module: gemm_top_single_vu.sv
// Description: Tiny Tapeout top-level wrapper for FP4 GEMM 2x2 Core with
//              single-lane vector unit (area optimized version).
//
// Integrates:
//   gemm_control_unit  : FSM + all datapath control signals
//   gemm_systolic_array: 2x2 output-stationary PE mesh
//   vector_unit_single : 1-lane FP16->FP4 quantizer (processes outputs sequentially)
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_top_single_vu #(
    parameter ARRAY_SIZE = 2,
    parameter ACT_WIDTH  = 4,
    parameter WGT_WIDTH  = 4,
    parameter ACC_WIDTH  = 16,
    parameter FP4_WIDTH  = 4
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ena,        // TT enable, unused (design always active)

    // Tiny Tapeout standard pin interface
    input  logic [7:0]  ui_in,
    output logic [7:0]  uo_out,
    input  logic [7:0]  uio_in,
    output logic [7:0]  uio_out,
    output logic [7:0]  uio_oe
);

    // Suppress unused warning for TT ena pin
    logic _unused_ena;
    assign _unused_ena = ena;

    ///////////////////////////////////////////////////////////////////////////
    // Internal control signals (from gemm_control_unit)
    ///////////////////////////////////////////////////////////////////////////
    logic [ARRAY_SIZE-1:0]  h_pe_en;
    logic [ARRAY_SIZE-1:0]  v_pe_en;
    logic [ACC_WIDTH-1:0]   bias_bus;
    logic [ARRAY_SIZE-1:0]  ld_bias;

    logic [ARRAY_SIZE-1:0]  quant_en;
    logic                   relu_en;
    logic [ACC_WIDTH-1:0]   scale;
    logic                   col_sel;

    logic [7:0]             y_out_vec;  // {y_out[1][3:0], y_out[0][3:0]}

    ///////////////////////////////////////////////////////////////////////////
    // Internal datapath signals
    ///////////////////////////////////////////////////////////////////////////

    // Systolic array inputs
    logic [ARRAY_SIZE-1:0][ACT_WIDTH-1:0] i_col;   // activations: i_col[row]
    logic [ARRAY_SIZE-1:0][WGT_WIDTH-1:0] w_row;   // weights:     w_row[col]

    // Full accumulator output mesh: sa_out[col][row][ACC_WIDTH-1:0]
    logic [ARRAY_SIZE-1:0][ARRAY_SIZE-1:0][ACC_WIDTH-1:0] sa_out;

    // Column-selected output feeding vector unit
    logic [ARRAY_SIZE-1:0][ACC_WIDTH-1:0] col_out;

    // Single vector unit output and row selection
    logic [FP4_WIDTH-1:0] vu_out;
    logic row_sel;  // 0=row0, 1=row1
    logic [ARRAY_SIZE-1:0][FP4_WIDTH-1:0] y_out;  // Latched outputs

    ///////////////////////////////////////////////////////////////////////////
    // Activation and weight routing from input pins
    ///////////////////////////////////////////////////////////////////////////
    assign i_col[0] = ui_in[3:0];
    assign i_col[1] = ui_in[7:4];
    assign w_row[0] = uio_in[3:0];
    assign w_row[1] = uio_in[7:4];

    ///////////////////////////////////////////////////////////////////////////
    // Column mux: select one column of accumulators to feed vector unit
    ///////////////////////////////////////////////////////////////////////////
    genvar row;
    generate
        for (row = 0; row < ARRAY_SIZE; row++) begin : col_mux_gen
            assign col_out[row] = col_sel ? sa_out[1][row] : sa_out[0][row];
        end
    endgenerate

    ///////////////////////////////////////////////////////////////////////////
    // Row selection for single vector unit
    // Process one row at a time through the single quantizer
    ///////////////////////////////////////////////////////////////////////////
    logic [ACC_WIDTH-1:0] vu_input;
    logic vu_quant_en;
    
    // Simple counter for row selection during drain
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            row_sel <= 1'b0;
        end else if (|quant_en) begin
            row_sel <= ~row_sel;  // Toggle between rows
        end
    end

    // Mux the selected row to the vector unit
    assign vu_input = row_sel ? col_out[1] : col_out[0];
    assign vu_quant_en = quant_en[row_sel];

    // Latch outputs as they come from vector unit
    always_ff @(posedge clk) begin
        if (vu_quant_en) begin
            y_out[row_sel] <= vu_out;
        end
    end

    ///////////////////////////////////////////////////////////////////////////
    // Pack vector unit y_out for control unit result bus
    ///////////////////////////////////////////////////////////////////////////
    assign y_out_vec = {y_out[1], y_out[0]};

    ///////////////////////////////////////////////////////////////////////////
    // Control unit
    ///////////////////////////////////////////////////////////////////////////
    gemm_control_unit u_ctrl (
        .clk        (clk),
        .rst_n      (rst_n),
        .ui_in      (ui_in),
        .uio_in     (uio_in),
        .y_out_vec  (y_out_vec),

        .H_PE_EN    (h_pe_en),
        .V_PE_EN    (v_pe_en),
        .bias_bus   (bias_bus),
        .ld_bias    (ld_bias),

        .quant_en   (quant_en),
        .relu_en    (relu_en),
        .scale      (scale),
        .col_sel    (col_sel),

        .uio_out    (uio_out),
        .uio_oe     (uio_oe),
        .uo_out     (uo_out)
    );

    ///////////////////////////////////////////////////////////////////////////
    // Systolic array (2x2)
    ///////////////////////////////////////////////////////////////////////////
    gemm_systolic_array u_sa (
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
    // Single-lane vector unit (processes one row at a time)
    ///////////////////////////////////////////////////////////////////////////
    vector_unit_single u_vu (
        .clk        (clk),
        .relu_en    (relu_en),
        .quant_en   (vu_quant_en),
        .col_out    (vu_input),
        .scale      (scale),
        .y_out      (vu_out)
    );

endmodule