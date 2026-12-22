// SPDX-License-Identifier: GPL-3.0-or-later
// TP-024 text layer (ToaplanV25's toaplan_text with T12 and T4): its RAMs on the 68000's bus with a state port, and its pixel.
`default_nettype none

module t2_text_tp024 (
    input  logic        clk,
    input  logic        rst,                     // board reset
    // CPU side: one clock per accepted access in regions 4-5; the word on the next clock
    input  logic        cpu_en,
    input  logic        cpu_write,
    input  logic [23:0] cpu_addr,
    input  logic [15:0] cpu_data,
    input  logic [1:0]  cpu_lanes,
    output logic [15:0] cpu_rdata,
    // state access: whole words while st_own; the word read on the clock after st_access
    input  logic        st_own,
    input  logic        st_access,
    input  logic        st_write,
    input  logic [23:0] st_addr,
    input  logic [15:0] st_wdata,
    output logic [15:0] st_rdata,
    // video side: the GP block's pixel-rate raster; the text index for the palette's mux (0 transparent)
    input  logic        pix_ce,
    input  logic [8:0]  px,
    input  logic [7:0]  py,
    input  logic        pvblank,
    output logic [10:0] pixel,
    output logic        fault
);
    localparam logic [15:0] OPEN = 16'hFFFF;     // a read outside the four RAMs

    // the four ranges: map 0x400000-0x401FFF, select 0x402000-0x402FFF, scroll 0x403000-0x403FFF, glyphs 0x500000-0x50FFFF
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic mapped(input logic [23:0] a);
        return a[23:13] == 11'h200 || a[23:12] == 12'h402 || a[23:12] == 12'h403 || a[23:16] == 8'h50;
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    logic        acc, wr;
    logic [23:0] addr;
    logic [15:0] wdata;
    logic [1:0]  lanes;
    assign acc   = st_own ? st_access : cpu_en;
    assign wr    = st_own ? st_write : cpu_write;
    assign addr  = st_own ? st_addr : cpu_addr;
    assign wdata = st_own ? st_wdata : cpu_data;
    assign lanes = st_own ? 2'b11 : cpu_lanes;

    logic hit_q;                                 // (a) the access in flight was to a RAM
    always_ff @(posedge clk) if (acc) hit_q <= mapped(addr);

    logic [15:0] word;
    // the 9-bit line: py is line[7:0], and lines 256-262 are the only blanked lines with py below 7
    logic [8:0] line9;
    assign line9 = {pvblank && py < 8'd7, py};
    /* verilator lint_off PINCONNECTEMPTY */
    toaplan_text #(.STATE_SERVICE(1'b0), .TP024(1'b1)) text (
        .clk(clk), .rst(rst), .pixel_ce(pix_ce), .x(px), .y(line9),
        .cpu_access(acc), .cpu_write(wr), .cpu_addr(addr), .cpu_data(wdata), .cpu_lanes(lanes), .cpu_word(word),
        .pixel(pixel), .fault(fault), .state_owns(1'b0), .capture_request(1'b0), .restore_valid(1'b0),
        .state_index(14'd0), .restore_word(64'd0), .capture_valid(), .restore_ready(), .capture_word());
    /* verilator lint_on PINCONNECTEMPTY */

    assign cpu_rdata = hit_q ? word : OPEN;
    assign st_rdata  = cpu_rdata;
endmodule

`default_nettype wire
