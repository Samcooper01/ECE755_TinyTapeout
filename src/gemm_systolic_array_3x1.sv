///////////////////////////////////////////////////////////////////////////////
// Module: gemm_systolic_array_3x1.sv
// Description: 3x1 systolic array (3 rows, 1 column) for GEMM operations
//
// Array structure:
//   PE[0,0]  (row 0, col 0)
//   PE[1,0]  (row 1, col 0)
//   PE[2,0]  (row 2, col 0)
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_systolic_array_3x1 #(
    parameter ARRAY_ROWS = 3,
    parameter ARRAY_COLS = 1,
    parameter ACT_WIDTH  = 4,
    parameter WGT_WIDTH  = 4,
    parameter ACC_WIDTH  = 16
) (
    input  logic clk,
    input  logic [ARRAY_ROWS-1:0][ACT_WIDTH-1:0] i_col,   // Activation inputs (one per row)
    input  logic [ARRAY_COLS-1:0][WGT_WIDTH-1:0] w_row,   // Weight input (single column)
    input  logic [ARRAY_ROWS-1:0] h_pe_en,                // Horizontal enable per row
    input  logic [ARRAY_COLS-1:0] v_pe_en,                // Vertical enable (single column)
    input  logic [ACC_WIDTH-1:0]  bias,                   // Bias value
    input  logic [ARRAY_ROWS-1:0] ld_bias,                // Load bias per row

    output logic [ARRAY_COLS-1:0][ARRAY_ROWS-1:0][ACC_WIDTH-1:0] sa_out  // Output: [col][row]
);

    // Internal signals for PE connections
    logic [ARRAY_ROWS-1:0][ACT_WIDTH-1:0] a_out;
    logic [ARRAY_ROWS-1:0] h_en_out;

    // Generate 3x1 array
    genvar row;
    generate
        for (row = 0; row < ARRAY_ROWS; row++) begin : gen_row
            gemm_pe #(
                .ACT_WIDTH(ACT_WIDTH),
                .WGT_WIDTH(WGT_WIDTH),
                .ACC_WIDTH(ACC_WIDTH)
            ) pe (
                .clk      (clk),
                .a_in     (i_col[row]),
                .h_en_in  (h_pe_en[row]),
                .w_in     (w_row[0]),
                .v_en_in  (v_pe_en[0]),
                .bias     (bias),
                .ld_bias  (ld_bias[row]),
                .a_out    (a_out[row]),
                .h_en_out (h_en_out[row]),
                .w_out    (),  // Not used in single column
                .v_en_out (),  // Not used in single column
                .acc_out  (sa_out[0][row])
            );
        end
    endgenerate

endmodule