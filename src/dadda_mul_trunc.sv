// Truncated 11x11 unsigned multiplier – top 5 bits only.
// Instantiates the Dadda reduction tree to get the carry-save pair
// (z0, z1), then adds only bits [21:17] of each vector with a small
// 5-cell ripple-carry adder (HA + 4×FA).
// Output p[4:0] = bits [21:17] of the full 22-bit product.
// Carry-out of bit 21 is discarded (truncation error is accepted).
module dadda_mul_trunc
(
  input  logic [10:0] x,
  input  logic [10:0] y,
  output logic  [4:0] p        // p[4] = bit 21, p[0] = bit 17
);

  // --- carry-save outputs from the Dadda tree ---
  logic [21:0] z0, z1;

  dadda_reduced u_dadda (
    .x  (x),
    .y  (y),
    .z0 (z0),
    .z1 (z1)
  );

  // --- 5-bit ripple-carry adder over bits [21:17] only ---
  // No carry-in from the truncated lower bits.
  logic [5:1] carry;   // carry[5] = overflow from bit 21, discarded

  // Bit 17 (p[0]): HA – no carry-in
  ha u_ha_17 (z0[17], z1[17], p[0], carry[1]);

  // Bits 18..21 (p[1..4]): FA chain
  genvar i;
  generate
    for (i = 1; i <= 4; i++) begin : g_fa
      fa u_fa (z0[17+i], z1[17+i], carry[i], p[i], carry[i+1]);
    end
  endgenerate
  // carry[5] is the overflow from bit 21 – discarded (truncation accepted)

endmodule
