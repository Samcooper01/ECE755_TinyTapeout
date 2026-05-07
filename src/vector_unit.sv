module vector_unit #(
    parameter int FP16_WIDTH = 16,
    parameter int FP4_WIDTH  = 4,
    parameter int LANES      = 4   // one per PE (ROWS*COLS)
) (
    input  logic                                    clk,
    input  logic                                    relu_en,
    input  logic        [LANES-1:0]                 quant_en,  // one-hot per cycle
    input  logic        [LANES-1:0][FP16_WIDTH-1:0] col_out,
    input  logic        [FP16_WIDTH-1:0]            scale,

    output logic        [LANES-1:0][FP4_WIDTH-1:0]  y_out
);

    // Single shared FloatP16x4 — fed by LANES:1 mux (quant_en is one-hot)
    logic [FP16_WIDTH-1:0] quant_in_mux;
    logic [FP16_WIDTH-1:0] quant_scale_mux;
    logic [FP4_WIDTH-1:0]  mult_out;

    always_comb begin
        quant_in_mux    = '0;
        quant_scale_mux = '0;
        for (int i = 0; i < LANES; i++) begin
            if (quant_en[i]) begin
                quant_in_mux    = (relu_en && col_out[i][FP16_WIDTH-1]) ? '0 : col_out[i];
                quant_scale_mux = (relu_en && col_out[i][FP16_WIDTH-1]) ? '0 : scale;
            end
        end
    end

    FloatP16x4 iFloat (.A(quant_scale_mux), .B(quant_in_mux), .Out(mult_out));

    // Per-lane output registers — each latches mult_out when its quant_en fires
    logic [LANES-1:0][FP4_WIDTH-1:0] reg_out;

    genvar i;
    generate
        for (i = 0; i < LANES; i++) begin : gen_out_reg
            always_ff @(posedge clk) begin
                if (quant_en[i])
                    reg_out[i] <= mult_out;
            end
            assign y_out[i] = reg_out[i];
        end
    endgenerate

endmodule