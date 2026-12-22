// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_rom_layout.sv, TheJesusFish, GPL-3.0-or-later.
// Modified: package constants for this core's fixed 4 MB image; the per-board map replaced by the range map below.
`default_nettype none

// SDRAM word addresses {chip, ba[1:0], row, col} of the image regions; the package name is the wrapper's.
package toaplan_rom_pkg;
    localparam logic [25:0] GP0_BASE    = 26'h1000000;  // graphics, banks 2/3
    localparam logic [25:0] GP1_BASE    = 26'h1000000;  // second graphics fetch port, same region
    localparam logic [25:0] OKI_BASE    = 26'h0040000;  // sound region, banks 0/1
    localparam logic [25:0] MIRROR      = 26'h0800000;  // pair partner: bank bit 0 flipped
    localparam logic [23:0] IMAGE_BYTES = 24'h400000;   // every set's index-0 image
endpackage

// Index-0 image byte offset to the primary SDRAM word address (PHASE1_PLATFORM_PLAN.md 6, SDRAM word map).
module t2_rom_layout (
    input  logic [23:0] byte_addr,   // even byte of a word
    output logic [25:0] word_addr,
    output logic        valid
);
    import toaplan_rom_pkg::*;
    localparam logic [23:0] GFX_A = 24'h080000;
    localparam logic [23:0] GFX_B = 24'h200000;
    localparam logic [23:0] SND   = 24'h380000;

    logic [22:0] off_a, off_b, off_s;    // word offsets into each region

    assign off_a = byte_addr[23:1] - GFX_A[23:1];
    assign off_b = byte_addr[23:1] - GFX_B[23:1];
    assign off_s = byte_addr[23:1] - SND[23:1];

    // Program and sound words in order; graphics: one burst holds one row of cells 2n and 2n+1 from both halves.
    always_comb begin
        valid = !byte_addr[0] && byte_addr < IMAGE_BYTES;
        if (byte_addr < GFX_A)      word_addr = {3'd0, byte_addr[23:1]};
        else if (byte_addr < GFX_B) word_addr = GP0_BASE | {2'd0, off_a[22:4], off_a[2:0], off_a[3], 1'b0};
        else if (byte_addr < SND)   word_addr = GP0_BASE | {2'd0, off_b[22:4], off_b[2:0], off_b[3], 1'b1};
        else                        word_addr = OKI_BASE | {3'd0, off_s};
    end
endmodule

`default_nettype wire
