// SPDX-License-Identifier: GPL-3.0-or-later
// TP-033's 0x700000 word: a 10-bit line count cleared at the VSYNC fall and stepped at each HSYNC fall, read with an
// HSYNC flag and the region jumpers through a latch taken as the select starts.
`default_nettype none

module t2_sb2_vcount (
    input  logic        clk,
    input  logic        rst,                     // platform reset: the count runs through a board reset, as the syncs
    input  logic        hs_n,                    // the GP9001 block's syncs
    input  logic        vs_n,
    input  logic        sel,                     // the 0x700000 select: AS low, region 7, word 0
    input  logic [3:0]  jmpr,                    // the region jumpers, JMPR bits 13-10
    input  logic        hold,                    // the board halt: the count stands (the syncs run on)
    output logic [15:0] rdata,
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] st_in,                   // bits 31-29 are not stored
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] st_out
);
    localparam logic       B15_HSYNCZ = 1'b0;    // bit 15: 0 HSYNC active high (provisional), 1 HSYNCZ (RPP 7's)
    localparam logic       B14  = 1'b0;          // bit 14, as MAME reads it
    localparam logic [9:0] MAX  = 10'd1023;      // the count holds here
    localparam logic [9:0] L262 = 10'd20;        // the count on L 262, where the raster's reset leaves the frame

    logic        hs_q, vs_q, sel_q;              // (a) each input's level one clock earlier, for its edge
    logic [9:0]  count;                          // (a) the line count
    logic [15:0] latch;                          // (a) the read latch

    always_ff @(posedge clk) begin
        if (rst) {hs_q, vs_q, sel_q} <= 3'b110;
        else if (st_load) {hs_q, vs_q, sel_q} <= st_in[2:0];
        else {hs_q, vs_q, sel_q} <= {hs_n, vs_n, sel};
    end

    // cleared at the VSYNC fall, else one up at the HSYNC fall, held at MAX
    always_ff @(posedge clk) begin
        if (rst) count <= L262;
        else if (st_load) count <= st_in[28:19];
        else if (hold) count <= count;
        else if (vs_q && !vs_n) count <= 10'd0;
        else if (hs_q && !hs_n && count != MAX) count <= count + 10'd1;
    end

    // the select's first clock: the HSYNC flag, bit 14, the jumpers and the count
    always_ff @(posedge clk) begin
        if (rst) latch <= 16'h0000;
        else if (st_load) latch <= st_in[18:3];
        else if (sel && !sel_q) latch <= {B15_HSYNCZ ? hs_n : !hs_n, B14, jmpr, count};
    end

    assign rdata  = latch;
    assign st_out = {3'd0, count, latch, hs_q, vs_q, sel_q};
endmodule

`default_nettype wire
