/*
 * Copyright (c) 2024 Group5
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_um_example (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  // Instantiate the GEMM top module with 2x2 array and single vector unit (area optimized)
  gemm_top_single_vu #(
      .ARRAY_SIZE(2),
      .ACT_WIDTH(4),
      .WGT_WIDTH(4),
      .ACC_WIDTH(16),
      .FP4_WIDTH(4)
  ) u_gemm_top (
      .clk      (clk),
      .rst_n    (rst_n),
      .ena      (ena),
      .ui_in    (ui_in),
      .uo_out   (uo_out),
      .uio_in   (uio_in),
      .uio_out  (uio_out),
      .uio_oe   (uio_oe)
  );

endmodule
