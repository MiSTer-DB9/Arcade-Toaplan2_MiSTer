// SPDX-License-Identifier: GPL-3.0-or-later
// The sprite and tile builders' raster meanings, made from this core's raster (PHASE2 plan 4.2 A2, A2.1).
`default_nettype none

module t2_gp_rzmap #(
    parameter logic [8:0] H_LEAD = 9'd1           // h leads the raster's column by this many enables (T-GP-ALIGN)
) (
    input  logic        clk,
    input  logic        reset,
    // raster
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [9:0]  g,                         // GP clock in the line; even on pix_ce, so bit 0 is not read
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [8:0]  L,
    input  logic        stub,                      // high on the pixel enables of the 0x4200 stub
    input  logic        pix_ce,
    // quiescence requests and idles
    input  logic        freeze,
    input  logic        state_hold,
    input  logic        state_access,
    input  logic        gp_quiesce_ack,
    input  logic        gp_idle,
    input  logic        copy_idle,
    input  logic        sprite_idle,
    input  logic        tile_idle,
    input  logic        memory_idle,
    // the builders' meanings
    output logic        pixel_ce,
    output logic [8:0]  h,
    output logic        lhbl,
    output logic [8:0]  scan_y,
    output logic        lvbl,
    output logic        active,
    output logic [8:0]  render_y,
    output logic        capture_event,
    output logic        boundary,
    output logic        quiesced,
    output logic        drain,
    output logic        rebuild,
    output logic        spr_deadline,
    output logic        tile_deadline,
    // state access: one read-only word; a load of h for benches
    input  logic        st_h_load,
    input  logic [8:0]  st_h_value,
    output logic [31:0] st_rdata
);
    localparam logic [9:0] H_BASE = 10'd346 + {1'b0, H_LEAD};   // h at g = 0 is (H_BASE) mod 432
    localparam logic [9:0] H_AT_STEP = (10'd431 + H_BASE >= 10'd432) ? 10'd431 + H_BASE - 10'd432 : 10'd431 + H_BASE;

    // h for the raster position g (g even): ((g - 172) / 2 + H_LEAD) mod 432
    logic [9:0] h_sum;
    logic [8:0] h_next;
    always_comb begin
        h_sum = {1'b0, g[9:1]} + H_BASE;
        h_next = (h_sum >= 10'd432) ? 9'(h_sum - 10'd432) : h_sum[8:0];
    end

    // h: loaded on each pixel enable, held through the stub
    always_ff @(posedge clk) begin
        if (reset) h <= H_AT_STEP[8:0];
        else if (st_h_load) h <= st_h_value;
        else if (pix_ce && !stub) h <= h_next;
    end

    // the first clock with h at 320
    always_ff @(posedge clk) begin
        if (reset) tile_deadline <= 1'b0;
        else tile_deadline <= pix_ce && !stub && h_next == 9'd320;
    end

    // lvbl: falls as h reaches 320 on row 239, rises as h reaches 320 on row 262
    always_ff @(posedge clk) begin
        if (reset) lvbl <= 1'b1;
        else if (pix_ce && !stub && h_next == 9'd320) begin
            if (L == 9'd239) lvbl <= 1'b0;
            else if (L == 9'd262) lvbl <= 1'b1;
        end
    end

    always_comb begin
        pixel_ce = pix_ce;
        lhbl = h < 9'd320;
        scan_y = L;
        active = lhbl && lvbl;
        render_y = (L == 9'd262) ? 9'd0 : L + 9'd1;
        boundary = pix_ce && h == 9'd0 && L == 9'd250;
        spr_deadline = pix_ce && h == 9'd431;
    end

    // capture: one clock at the fall of lvbl, unless reset, freeze, state hold or quiesced
    logic lvbl_hist;
    always_ff @(posedge clk) begin
        if (reset) lvbl_hist <= 1'b1;
        else lvbl_hist <= lvbl;
    end
    assign capture_event = lvbl_hist && !lvbl && !(reset || freeze || state_hold || quiesced);

    // quiescence: entered and left only at the boundary
    logic services_idle;
    assign services_idle = gp_idle && copy_idle && sprite_idle && tile_idle && memory_idle;
    always_ff @(posedge clk) begin
        if (reset) quiesced <= 1'b0;
        else if (boundary) begin
            if (!quiesced && freeze && gp_quiesce_ack && services_idle) quiesced <= 1'b1;
            else if (quiesced && !freeze && gp_idle && copy_idle && !state_access) quiesced <= 1'b0;
        end
    end
    assign drain = reset || freeze || quiesced;
    assign rebuild = reset || quiesced;

    assign st_rdata = {h, L, render_y, lhbl, lvbl, active, quiesced, lvbl_hist};
endmodule

`default_nettype wire
