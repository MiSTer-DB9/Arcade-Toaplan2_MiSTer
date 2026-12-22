// SPDX-License-Identifier: GPL-3.0-or-later
// GP9001 block: raster, CPU port and VRAM, sprite and tile builders, mix, graphics adapter and render-window monitor.
`default_nettype none
module t2_gp9001
    import t2_board_pkg::*;
(
    input  logic             clk,
    input  logic             rst_plat,          // platform reset: the raster
    input  logic             rst,               // board reset: everything else
    input  logic             gp_ce,
    input  logic             pix_ce,
    input  board_t           board_id,
    input  logic [7:0]       variant,
    // CPU
    input  logic             req_valid, req_write,
    output logic             req_ready,
    input  logic [23:0]      req_addr,
    input  logic [15:0]      req_data,
    input  logic [1:0]       req_lanes,
    input  logic [7:0]       req_tag,
    output logic             rsp_valid, rsp_fault,
    input  logic             rsp_ready,
    output logic [15:0]      rsp_data,
    output logic [7:0]       rsp_tag,
    output logic             vint,
    output logic [8:0]       line,              // the raster's line L and clock g (the recorder's interrupt positions)
    output logic [9:0]       g,
    output logic [6:0]       stub_cnt,          // the raster's count inside the 0x4200 stub
    output logic             stub,              // inside the stub (the CRT sync position holds there)
    output logic             boundary,          // the quiesce boundary: the pix_ce of line 250, h 0 (one clock)
    output logic             frame_long,        // register 0x0E bit 9: the long frame
    input  logic             state_hold,        // the board halt: no epoch capture, the builders still render
    input  logic             vint_hold,         // the board halt: no new interrupt
    input  logic             vint_load,         // a save state's load: the interrupt latch alone
    input  logic             vint_in,
    // video
    output logic [10:0]      pix_index,         // palette index, one clock after pix_ce
    output logic             hs_n, vs_n, fblank_n, frame_start,
    output logic [8:0]       px,
    output logic [7:0]       py,
    output logic             pde, phs, pvs, phblank, pvblank,
    // graphics lanes to toaplan_sdram
    input  logic             gfx_rst,           // the SDRAM controller's reset or not yet initialized
    output logic [2:0]       gfx_request,
    input  logic [2:0]       gfx_ready,
    output logic [2:0][21:0] gfx_addr,
    output logic [2:0][7:0]  gfx_tag,
    input  logic [2:0]       gfx_response,
    output logic [2:0]       gfx_consume,
    input  logic [2:0][63:0] gfx_data,
    input  logic [2:0][7:0]  gfx_response_tag,
    // quiescence and the state port (regions 0-4)
    input  logic             freeze,
    output logic             quiesced,
    input  logic             st_valid,
    output logic             st_ready,
    input  logic             st_write,
    input  logic [3:0]       st_region,
    input  logic [15:0]      st_index,
    input  logic [63:0]      st_wdata,
    output logic             st_done,
    output logic [63:0]      st_rdata,
    output logic [1:0]       st_err,
    // render-window record words (debug) and the sticky fault
    output logic [31:0]      rw_w10, rw_w11,
    output logic             gp_fault
);
    localparam logic [3:0] REGION_RASTER = 4'd3, REGION_DIAG = 4'd4;
    localparam int REG14_BIT9 = 16 * 14 + 9;
    localparam int SPR_PROFILE = rzspr_pkg::PROFILE_GAREGGA;
    localparam int TILE_PROFILE = rztile_pkg::PROFILE_GAREGGA;

    // signals shared between the parts
    logic        status0, irq_ack, st_ext_we;
    logic [49:0] ras_st;
    logic [3:0]  st_ext_region;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [255:0] regs;                             // registers 0-6 and 14 are read
    logic [15:0] flips;                             // flips 0-7 are read
    logic [15:0] st_ext_index;                      // bits 3:0 select the word
    /* verilator lint_on UNUSEDSIGNAL */
    assign frame_long = regs[REG14_BIT9];
    logic        pixel_ce, lhbl, lvbl, active, cap_event, drain, rebuild, spr_dl, tile_dl;
    logic        spr_idle, tile_idle, mem_idle;
    logic [8:0]  h, scan_y, render_y;

    // ---- raster ----
    t2_raster u_raster (
        .clk(clk), .reset(rst_plat), .gp_ce(gp_ce), .pix_ce(pix_ce), .frame_long(regs[REG14_BIT9]),
        .irq_ack(irq_ack), .vint_clear(rst), .vint_hold(vint_hold), .vint_load(vint_load), .vint_in(vint_in),
        .stub_cnt(stub_cnt),
        .st_load(st_ext_we && st_region == REGION_RASTER),
        .st_in(st_wdata[49:0]), .st_out(ras_st), .g(g), .line(line), .stub(stub), .hs_n(hs_n), .vs_n(vs_n),
        .fblank_n(fblank_n), .status0(status0), .vint(vint), .frame_start(frame_start), .px(px), .py(py), .pde(pde),
        .phs(phs), .pvs(pvs), .phblank(phblank), .pvblank(pvblank)
    );

    // ---- GP part ----
    logic        qack, cap_busy, cap_pending, job_held, job_gen_valid, job_y_valid, spr_valid, spr_gen_valid;
    logic [15:0] job_gen_seq, job_y, spr_gen_seq, cnt_overrun, cnt_deferred;
    logic [63:0] spr_entry, ext_rdata;
    logic [2:0]  tile_valid, tile_en;
    logic [2:0][31:0] tile_pairs;
    logic [2:0][9:0]  tile_idx;
    logic        job_acquire, job_release, spr_rd_en;
    logic [7:0]  spr_rd_index;
    // the core's diagnostic and live-view outputs, which nothing in this block reads
    /* verilator lint_off UNUSEDSIGNAL */
    logic        cap_done, coll, refused, yv_valid, present, sprw;
    logic [15:0] cap_seq, cnt_coll, cnt_ign, xlive, yview, sel, written, pointer;
    /* verilator lint_on UNUSEDSIGNAL */
    t2_gp_core u_core (
        .clk(clk), .rst(rst), .board_id(board_id),
        .req_valid(req_valid), .req_write(req_write), .req_ready(req_ready), .req_addr(req_addr),
        .req_data(req_data), .req_lanes(req_lanes), .req_tag(req_tag),
        .rsp_valid(rsp_valid), .rsp_fault(rsp_fault), .rsp_ready(rsp_ready), .rsp_data(rsp_data), .rsp_tag(rsp_tag),
        .status_word({15'd0, status0}), .irq_ack(irq_ack),
        .capture_event(cap_event), .capture_busy(cap_busy), .capture_pending(cap_pending), .capture_done(cap_done),
        .capture_seq(cap_seq), .cnt_capture_deferred(cnt_deferred), .cnt_capture_overrun(cnt_overrun),
        .cnt_capture_collision(cnt_coll), .cnt_capture_ignored(cnt_ign),
        .tile_en(tile_en), .tile_idx(tile_idx), .tile_pair(tile_pairs), .tile_valid(tile_valid),
        .spr_rd_en(spr_rd_en), .spr_rd_index(spr_rd_index), .spr_rd_entry(spr_entry), .spr_rd_valid(spr_valid),
        .spr_rd_gen_valid(spr_gen_valid), .spr_rd_gen_seq(spr_gen_seq),
        .job_acquire(job_acquire), .job_release(job_release), .job_held(job_held), .job_gen_valid(job_gen_valid),
        .job_gen_seq(job_gen_seq), .job_gen_collided(coll), .job_acq_refused(refused),
        .job_spr_scroll_y(job_y), .job_spr_scroll_y_valid(job_y_valid),
        .spr_scroll_x_live(xlive), .spr_scroll_y_view(yview), .spr_scroll_y_view_valid(yv_valid),
        .sel_raw(sel), .reg_raw_flat(regs), .reg_flip(flips), .reg_written(written), .pointer(pointer),
        .gp_present(present), .gp_sprite_write(sprw), .quiesce_req(freeze || quiesced), .quiesce_ack(qack),
        .st_valid(st_valid), .st_ready(st_ready), .st_write(st_write), .st_region(st_region), .st_index(st_index),
        .st_wdata(st_wdata), .st_done(st_done), .st_rdata(st_rdata), .st_err(st_err),
        .st_ext_we(st_ext_we), .st_ext_region(st_ext_region), .st_ext_index(st_ext_index), .st_ext_rdata(ext_rdata)
    );

    // ---- RZ's raster meanings ----
    logic [31:0] map_st;
    t2_gp_rzmap u_map (
        .clk(clk), .reset(rst), .g(g), .L(line), .stub(stub), .pix_ce(pix_ce), .freeze(freeze),
        .state_hold(state_hold), .state_access(st_valid || !st_ready), .gp_quiesce_ack(qack), .gp_idle(!rsp_valid),
        .copy_idle(!cap_busy && !cap_pending && !job_held), .sprite_idle(spr_idle), .tile_idle(tile_idle),
        .memory_idle(mem_idle), .pixel_ce(pixel_ce), .h(h), .lhbl(lhbl), .scan_y(scan_y), .lvbl(lvbl),
        .active(active), .render_y(render_y), .capture_event(cap_event), .boundary(boundary), .quiesced(quiesced),
        .drain(drain), .rebuild(rebuild), .spr_deadline(spr_dl), .tile_deadline(tile_dl),
        .st_h_load(1'b0), .st_h_value(9'd0), .st_rdata(map_st)
    );

    // ---- sprite builder ----
    logic        srq_valid, srq_ready, srs_valid, srs_ready, srs_error, s_fault, s_miss, s_skip;
    logic        s_ol, s_os, s_od;
    logic [22:0] srq_addr;
    logic [7:0]  srq_tag, srs_tag;
    logic [31:0] srs_data;
    logic [14:0] spr_pixel;
    rzspr_scanline #(.PROFILE(SPR_PROFILE), .MEM_AW(23), .EXT_TAG(1'b1)) u_spr (
        .narrow(2'd0), .early_bias(1'b0), .clk(clk), .rst(rebuild), .pixel_ce(pixel_ce), .active(active),
        .lhbl(lhbl), .lvbl(lvbl), .drain(drain), .h(h), .render_y(render_y),
        .flip_x(flips[6]), .flip_y(flips[7]), .scroll_x(regs[111:96]), .banks(32'd0),
        .gp_acquire(job_acquire), .gp_release(job_release), .gp_held(job_held), .gp_job_valid(job_gen_valid),
        .gp_job_seq(job_gen_seq), .gp_job_y(job_y), .gp_job_y_valid(job_y_valid),
        .gp_read(spr_rd_en), .gp_index(spr_rd_index), .gp_read_valid(spr_valid),
        .gp_read_gen_valid(spr_gen_valid), .gp_read_seq(spr_gen_seq), .gp_entry(spr_entry),
        .rom_req_valid(srq_valid), .rom_req_ready(srq_ready), .rom_req_addr(srq_addr), .rom_req_tag(srq_tag),
        .rom_rsp_valid(srs_valid), .rom_rsp_ready(srs_ready), .rom_rsp_data(srs_data), .rom_rsp_tag(srs_tag),
        .rom_rsp_error(srs_error), .idle(spr_idle), .pixel(spr_pixel), .deadline_miss(s_miss),
        .row_skipped(s_skip), .fault(s_fault), .obs_late(s_ol), .obs_skip(s_os), .obs_done(s_od)
    );

    // ---- tile builder ----
    logic [26:0] src_x, src_y;
    logic [2:0]  src_dir, tm_req, tm_ok;
    logic [65:0] tm_addr;
    logic [95:0] tm_data;
    logic [44:0] tile_pixels;
    logic [17:0] t_fault;
    logic        t_ol, t_os, t_od;
    /* verilator lint_off UNUSEDSIGNAL */
    logic        org_ok;                         // the origin's profile check, not read
    /* verilator lint_on UNUSEDSIGNAL */
    rztile_origin #(.PROFILE(TILE_PROFILE)) u_org (
        .narrow(2'd0), .scroll(regs[95:0]), .axis(flips[5:0]), .render_y(render_y),
        .source_x(src_x), .source_y(src_y), .source_descending(src_dir), .profile_ok(org_ok)
    );
    rztile_scanline #(.PROFILE(TILE_PROFILE), .MEM_AW(22)) u_tile (
        .narrow(2'd0), .clk(clk), .rst(rebuild), .pixel_ce(pixel_ce), .lhbl(lhbl), .drain(drain),
        .h(h), .scan_y(scan_y), .render_y(render_y), .source_x(src_x), .source_y(src_y),
        .source_dir(src_dir), .banks(32'd0), .desc_en(tile_en), .desc_index(tile_idx), .desc_valid(tile_valid),
        .desc_pair(tile_pairs), .mem_req(tm_req), .mem_addr(tm_addr), .mem_ok(tm_ok), .mem_data(tm_data),
        .pixels(tile_pixels), .idle(tile_idle), .fault(t_fault), .obs_late(t_ol), .obs_skip(t_os), .obs_done(t_od)
    );

    // ---- graphics adapter ----
    logic        ad_fault, ad_clear;
    logic [63:0] ad_st;
    assign ad_clear = st_ext_we && st_region == REGION_DIAG && st_index == 16'd8;
    t2_gfx_adapter u_ad (
        .clk(clk), .rst(gfx_rst), .board(board_id), .variant(variant),
        .spr_rst(rebuild), .spr_req_valid(srq_valid), .spr_req_ready(srq_ready), .spr_req_addr(srq_addr),
        .spr_req_tag(srq_tag), .spr_rsp_valid(srs_valid), .spr_rsp_ready(srs_ready), .spr_rsp_data(srs_data),
        .spr_rsp_tag(srs_tag), .spr_rsp_error(srs_error),
        .tile_rst(rebuild), .tile_mem_req(tm_req), .tile_mem_addr(tm_addr), .tile_mem_ok(tm_ok),
        .tile_mem_data(tm_data),
        .gfx_request(gfx_request), .gfx_ready(gfx_ready), .gfx_addr(gfx_addr), .gfx_tag(gfx_tag),
        .gfx_response(gfx_response), .gfx_consume(gfx_consume), .gfx_data(gfx_data),
        .gfx_response_tag(gfx_response_tag),
        .st_index(st_ext_index[1:0]), .st_rdata(ad_st), .st_clear(ad_clear), .st_idle(mem_idle), .fault(ad_fault)
    );

    // ---- mix: the palette index, registered in the clock after pix_ce ----
    logic [10:0] sel_index;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [2:0]  winner;                         // the winning layer, not read
    /* verilator lint_on UNUSEDSIGNAL */
    rzvideo_select u_sel (
        .tile_opaque({|tile_pixels[40:30], |tile_pixels[25:15], |tile_pixels[10:0]}),
        .tile_rank({tile_pixels[44:41], tile_pixels[29:26], tile_pixels[14:11]}),
        .tile_index({tile_pixels[40:30], tile_pixels[25:15], tile_pixels[10:0]}),
        .sprite_opaque(|spr_pixel[10:0]), .sprite_rank(spr_pixel[14:11]), .sprite_index(spr_pixel[10:0]),
        .text_opaque(1'b0), .text_index(11'd0), .palette_index(sel_index), .winner(winner)
    );
    logic pce_q;
    always_ff @(posedge clk) begin
        if (rst) pce_q <= 1'b0;
        else     pce_q <= pix_ce;
    end
    always_ff @(posedge clk) begin
        if (rst)        pix_index <= 11'd0;
        else if (pce_q) pix_index <= sel_index;
    end

    // ---- render-window monitor, its frame edge at the rise of pvblank ----
    logic        pvb_q, mon_clear;
    logic [31:0] mon_st;
    always_ff @(posedge clk) begin
        if (rst) pvb_q <= 1'b0;
        else     pvb_q <= pvblank;
    end
    assign mon_clear = st_ext_we && st_region == REGION_DIAG && st_index == 16'd0;
    /* verilator lint_off PINCONNECTEMPTY */
    t2_gp_rwmon u_mon (
        .clk(clk), .reset(rst), .frame_edge(pvblank && !pvb_q), .late({t_ol, s_ol}), .skip({t_os, s_os}),
        .done({t_od, s_od}), .deadline({tile_dl, spr_dl}), .spr_fault(s_fault), .tile_fault(|t_fault),
        .adapter_fault(ad_fault), .epoch_overrun(cnt_overrun), .epoch_deferred(cnt_deferred),
        .rec_w10(rw_w10), .rec_w11(rw_w11), .line_done(), .st_index(st_ext_index[2:0]), .st_clear(mon_clear),
        .st_rdata(mon_st)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- state regions 3 and 4: the raster word; the monitor (0-7), adapter (8-10) and mapping block (11) ----
    logic [63:0] diag;
    always_comb begin
        if (!st_ext_index[3])             diag = {32'd0, mon_st};
        else if (st_ext_index[1:0] == 2'd3) diag = {32'd0, map_st};
        else                              diag = ad_st;
        ext_rdata = (st_ext_region == REGION_RASTER) ? {14'd0, ras_st} : diag;
    end

    // ---- sticky fault: builders' faults, late and skipped lines, the adapter ----
    always_ff @(posedge clk) begin
        if (rst) gp_fault <= 1'b0;
        else     gp_fault <= gp_fault || s_fault || s_miss || s_skip || (|t_fault) || ad_fault;
    end
endmodule
`default_nettype wire
