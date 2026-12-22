// SPDX-License-Identifier: GPL-3.0-or-later
// TP-023/TP-024 raster port: an 8-bit line counter stepped at each HSYNC fall and loaded with 0xEF in VSYNC, read
// through a latch taken as the select falls.
`default_nettype none

module t2_rasterport (
    input  logic        clk,
    input  logic        rst,                     // platform reset: the counter runs through a board reset, as the syncs
    input  logic        hs_n,                    // the GP9001 block's syncs and blank
    input  logic        vs_n,
    input  logic        fblank_n,
    input  logic        sel,                     // the map's select: AS low, region 0x6xxxxx
    input  logic        hold,                    // the board halt: the count stands (the syncs run on)
    output logic [15:0] rdata,
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] st_in,                   // bits 31-27 are not stored
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] st_out
);
    localparam logic [7:0] LOAD  = 8'hEF;        // the 74LS163 pair's parallel inputs
    localparam logic [4:0] FLOAT = 5'b11111;     // D13-D9, unconnected LS inputs

    logic        hs_q, vs_q, sel_q;              // (a) each input's level one clock earlier, for its edge
    logic [7:0]  count;                          // (a) the counter
    logic [15:0] latch;                          // (a) the 74LS374 pair

    always_ff @(posedge clk) begin
        if (rst) {hs_q, vs_q, sel_q} <= 3'b110;
        else if (st_load) {hs_q, vs_q, sel_q} <= st_in[26:24];
        else {hs_q, vs_q, sel_q} <= {hs_n, vs_n, sel};
    end

    // at the HSYNC fall: the load if VSYNC was already low, else one up
    always_ff @(posedge clk) begin
        if (rst) count <= 8'hFF;
        else if (st_load) count <= st_in[23:16];
        else if (hs_q && !hs_n && !hold) count <= vs_q ? count + 8'd1 : LOAD;
    end

    // the select's first clock: the levels and the count
    always_ff @(posedge clk) begin
        if (rst) latch <= '1;
        else if (st_load) latch <= st_in[15:0];
        else if (sel && !sel_q) latch <= {hs_n, vs_n, FLOAT, fblank_n, count};
    end

    assign rdata  = latch;
    assign st_out = {5'd0, hs_q, vs_q, sel_q, count, latch};
endmodule

`default_nettype wire
