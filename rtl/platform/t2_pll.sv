// SPDX-License-Identifier: GPL-3.0-or-later
// From MiSTer-devel/Arcade-RaizingMD_MiSTer b718fb0 rtl/raizing_clocks.sv lines 3-26, TheJesusFish, GPL-3.0-or-later.
// Modified: inner module renamed raizing_clock81 to t2_pll81.
module pll (
    input refclk,rst,
    output locked,outclk_0,outclk_1
);
    // Keeps the pll|pll_inst|altera_pll_i hierarchy used by the SDC clock groups.
    t2_pll81 pll_inst(.*);
endmodule

module t2_pll81 (
    input refclk,rst,
    output locked,outclk_0,outclk_1
);
    altera_pll #(
        .fractional_vco_multiplier("false"),
        .reference_clock_frequency("50.0 MHz"),.operation_mode("direct"),
        .number_of_clocks(2),
        .output_clock_frequency0("81.000000 MHz"),.phase_shift0("0 ps"),.duty_cycle0(50),
        .output_clock_frequency1("81.000000 MHz"),.phase_shift1("2469 ps"),.duty_cycle1(50),
        .pll_type("General"),.pll_subtype("General")
    ) altera_pll_i (
        .refclk(refclk),.rst(rst),.locked(locked),.outclk({outclk_1,outclk_0}),
        .fbclk(1'b0),.fboutclk()
    );
endmodule
