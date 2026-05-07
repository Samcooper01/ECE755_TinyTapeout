///////////////////////////////////////////////////////////////////////////////
// Module: gemm_systolic_array.sv
// Description: 1xN Systolic Array for GEMM compute (Tiny Tapeout).
//              ROWS is hardcoded to 1 at synthesis; COLS is the runtime-
//              configurable column count (max 3, gated externally via V_PE_EN).
//
//              Data flow:
//                Activations  : single row enters left edge (col 0), flow EAST
//                Weights      : enter top row (row 0), flow SOUTH (1 hop only)
//                Enables      : H_PE_EN[0] enters PE[0][0].h_en_in
//                               V_PE_EN[j] enters PE[0][j].v_en_in
//                               ripple east (h) / south (v) through pipeline regs
//
//              Bias:
//                BIAS[ACC_WIDTH-1:0] broadcast; LD_BIAS[j] one-hot per column
//
//              Output:
//                sa_out[COLS-1:0][ACC_WIDTH-1:0] — 1D, one acc per column
//                (no row index needed with ROWS=1)
//
// Connections:
//   i_col[0]      → PE[0][0].a_in
//   w_row[j]      → PE[0][j].w_in
//   H_PE_EN[0]    → PE[0][0].h_en_in
//   V_PE_EN[j]    → PE[0][j].v_en_in
//   PE[0][j].a_out    → PE[0][j+1].a_in
//   PE[0][j].h_en_out → PE[0][j+1].h_en_in
//   PE[0][j].w_out    → (unused; ROWS=1, no row below)
//   PE[0][j].v_en_out → (unused; ROWS=1)
//   PE[0][j].acc_out  → sa_out[j]
//
// Author: Group5
///////////////////////////////////////////////////////////////////////////////

module gemm_systolic_array #(
    parameter ROWS       = 1,
    parameter COLS       = 3,
    parameter ACT_WIDTH  = 4,
    parameter WGT_WIDTH  = 4,
    parameter ACC_WIDTH  = 16
) (
    // Global
    input  logic                                clk,

    // Activation inputs (one per row — ROWS=1)
    input  logic [ROWS-1:0][ACT_WIDTH-1:0]     i_col,

    // Weight inputs (one per column)
    input  logic [COLS-1:0][WGT_WIDTH-1:0]     w_row,

    // PE enable vectors
    input  logic [ROWS-1:0]                     h_pe_en,   // 1-bit for ROWS=1
    input  logic [COLS-1:0]                     v_pe_en,

    // Bias
    input  logic [ACC_WIDTH-1:0]                bias,
    input  logic [COLS-1:0]                     ld_bias,   // one-hot per column

    // Accumulator outputs: 2D [col][row] — supports any ROWS
    output logic [COLS-1:0][ROWS-1:0][ACC_WIDTH-1:0] sa_out
);

    ///////////////////////////////////////////////////////////////////////////
    // Internal mesh wires
    // a_mesh   : activations flow east  — [row][col_boundary]
    // w_mesh   : weights flow south     — [row_boundary][col]
    // h_en_mesh: h-enable flows east    — [row][col_boundary]
    // v_en_mesh: v-enable flows south   — [row_boundary][col]
    // acc_mesh : accumulator per PE     — [row][col]
    ///////////////////////////////////////////////////////////////////////////
    logic [ROWS-1:0][COLS:0][ACT_WIDTH-1:0]    a_mesh;
    logic [ROWS:0][COLS-1:0][WGT_WIDTH-1:0]    w_mesh;
    logic [ROWS-1:0][COLS:0]                    h_en_mesh;
    logic [ROWS:0][COLS-1:0]                    v_en_mesh;
    logic [ROWS-1:0][COLS-1:0][ACC_WIDTH-1:0]  acc_mesh;

    ///////////////////////////////////////////////////////////////////////////
    // Boundary connections
    ///////////////////////////////////////////////////////////////////////////
    genvar i, j;
    generate
        for (i = 0; i < ROWS; i++) begin : boundary_h
            assign a_mesh[i][0]    = i_col[i];
            assign h_en_mesh[i][0] = h_pe_en[i];
        end

        for (j = 0; j < COLS; j++) begin : boundary_v
            assign w_mesh[0][j]    = w_row[j];
            assign v_en_mesh[0][j] = v_pe_en[j];
        end
    endgenerate

    // Bias demux — one entry per column
    logic [COLS-1:0][ACC_WIDTH-1:0] bias_col;
    generate
        for (j = 0; j < COLS; j++) begin : bias_demux
            assign bias_col[j] = ld_bias[j] ? bias : '0;
        end
    endgenerate

    ///////////////////////////////////////////////////////////////////////////
    // PE grid — ROWS x COLS (1x3 for Tiny Tapeout target)
    ///////////////////////////////////////////////////////////////////////////
    generate
        for (i = 0; i < ROWS; i++) begin : row_gen
            for (j = 0; j < COLS; j++) begin : col_gen
                gemm_pe pe_inst (
                    .clk      (clk),

                    .a_in     (a_mesh[i][j]),
                    .h_en_in  (h_en_mesh[i][j]),
                    .a_out    (a_mesh[i][j+1]),
                    .h_en_out (h_en_mesh[i][j+1]),

                    .w_in     (w_mesh[i][j]),
                    .v_en_in  (v_en_mesh[i][j]),
                    .w_out    (w_mesh[i+1][j]),
                    .v_en_out (v_en_mesh[i+1][j]),

                    .bias     (bias_col[j]),
                    .ld_bias  (ld_bias[j]),

                    .acc_out  (acc_mesh[i][j])
                );
            end
        end
    endgenerate

    ///////////////////////////////////////////////////////////////////////////
    // Output: sa_out[j][i] = acc_mesh[i][j]
    ///////////////////////////////////////////////////////////////////////////
    generate
        for (i = 0; i < ROWS; i++) begin : row_out_gen
            for (j = 0; j < COLS; j++) begin : col_out_gen
                assign sa_out[j][i] = acc_mesh[i][j];
            end
        end
    endgenerate

endmodule