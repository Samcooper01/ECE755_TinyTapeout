// Truncated 11x11 unsigned multiplier – top 6 bits only.
// Instantiates the Dadda reduction tree to get the carry-save pair
// (z0, z1), then adds only bits [21:16] of each vector with a small
// 6-cell ripple-carry adder (HA + 5xFA).
// Output p[5:0] = bits [21:16] of the full 22-bit product.
// p[5] = bit 21, p[0] = bit 16.
module dadda_mul_trunc
(
  input  logic [10:0] x,
  input  logic [10:0] y,
  output logic  [5:0] p        // p[5] = bit 21, p[0] = bit 16
);

  logic [21:0] z0, z1;

  dadda_reduced u_dadda (
    .x  (x),
    .y  (y),
    .z0 (z0),
    .z1 (z1)
  );

  // 6-bit ripple-carry adder over bits [21:16] only
  logic [6:1] carry;

  ha u_ha_16 (z0[16], z1[16], p[0], carry[1]);

  genvar i;
  generate
    for (i = 1; i <= 5; i++) begin : g_fa
      fa u_fa (z0[16+i], z1[16+i], carry[i], p[i], carry[i+1]);
    end
  endgenerate

endmodule
