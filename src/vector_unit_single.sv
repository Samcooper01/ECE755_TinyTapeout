module vector_unit_single #(
    parameter int FP16_WIDTH = 16, // FP16 scale factor
    parameter int FP4_WIDTH = 4    // FP4 quantization width
) (
    input logic clk,
    input logic relu_en,
    input logic quant_en,                      // Single quantization enable signal
    input logic [FP16_WIDTH-1:0] col_out,      // 1 FP16 input data
    input logic [FP16_WIDTH-1:0] scale,        // 1 FP16 scale factor

    output logic [FP4_WIDTH-1:0] y_out         // 1 FP4 quantized output data
);

    logic [FP16_WIDTH-1:0] quant_in;           // Muxed input for quantization
    logic [FP16_WIDTH-1:0] quant_scale;        // Muxed scale for quantization
    logic [FP4_WIDTH-1:0]  reg_out;            // Register to hold quantized output after RELU
    logic [FP4_WIDTH-1:0]  mult_out;           // Output of the FP16 multiplication before quantization

    // Mux logic: If RELU is enabled and data is negative, or if quantization is disabled, set quantization input and scale to 0
    assign quant_in    = ((relu_en && col_out[FP16_WIDTH - 1]) || (!quant_en)) ? '0 : col_out; 
    assign quant_scale = ((relu_en && col_out[FP16_WIDTH - 1]) || (!quant_en)) ? '0 : scale;

    FloatP16x4 iFloat (.A(quant_scale), .B(quant_in), .Out(mult_out)); // FP16 multiplier instance for quantization scaling

    // RELU clamping & Quantization logic
    always_ff @(posedge clk) begin
        if (quant_en)
            reg_out <= mult_out; // take sign bit, MSB of mantissa, and 2 MSBs of exponent for FP4 E2M1
    end

    assign y_out = reg_out; // Output the quantized value

endmodule