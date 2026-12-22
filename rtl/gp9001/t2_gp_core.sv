// SPDX-License-Identifier: GPL-3.0-or-later
// GP9001 CPU port, VRAM, registers, frame epochs and state access, with the builder-facing ports (PHASE2 plan A3a).
`default_nettype none
module t2_gp_core (
    input  logic                  clk, rst,
    input  t2_board_pkg::board_t  board_id,
    // CPU
    input  logic                  req_valid, req_write,
    output logic                  req_ready,
    input  logic [23:0]           req_addr,
    input  logic [15:0]           req_data,
    input  logic [1:0]            req_lanes,
    input  logic [7:0]            req_tag,
    output logic                  rsp_valid, rsp_fault,
    input  logic                  rsp_ready,
    output logic [15:0]           rsp_data,
    output logic [7:0]            rsp_tag,
    input  logic [15:0]           status_word,
    output logic                  irq_ack,
    // capture
    input  logic                  capture_event,
    output logic                  capture_busy, capture_pending, capture_done,
    output logic [15:0]           capture_seq,
    output logic [15:0]           cnt_capture_deferred, cnt_capture_overrun, cnt_capture_collision, cnt_capture_ignored,
    // tile descriptor services: pair = {code, attr}, valid the next clock
    input  logic [2:0]            tile_en,
    input  logic [2:0][9:0]       tile_idx,
    output logic [2:0][31:0]      tile_pair,
    output logic [2:0]            tile_valid,
    // sprite descriptor service (the held generation) and job ownership
    input  logic                  spr_rd_en,
    input  logic [7:0]            spr_rd_index,
    output logic [63:0]           spr_rd_entry,
    output logic                  spr_rd_valid, spr_rd_gen_valid,
    output logic [15:0]           spr_rd_gen_seq,
    input  logic                  job_acquire, job_release,
    output logic                  job_held, job_gen_valid,
    output logic [15:0]           job_gen_seq,
    output logic                  job_gen_collided, job_acq_refused,
    output logic [15:0]           job_spr_scroll_y,
    output logic                  job_spr_scroll_y_valid,
    // live views
    output logic [15:0]           spr_scroll_x_live,      // register 6, live
    output logic [15:0]           spr_scroll_y_view,      // register 7, retained at capture
    output logic                  spr_scroll_y_view_valid,
    output logic [15:0]           sel_raw,
    output logic [255:0]          reg_raw_flat,
    output logic [15:0]           reg_flip, reg_written, pointer,
    output logic                  gp_present,
    output logic                  gp_sprite_write,
    // quiesce and the state port
    input  logic                  quiesce_req,
    output logic                  quiesce_ack,
    input  logic                  st_valid,
    output logic                  st_ready,
    input  logic                  st_write,
    input  logic [3:0]            st_region,
    input  logic [15:0]           st_index,
    input  logic [63:0]           st_wdata,
    output logic                  st_done,
    output logic [63:0]           st_rdata,
    output logic [1:0]            st_err,
    // state regions 3 and 4, served by the block top
    output logic                  st_ext_we,
    output logic [3:0]            st_ext_region,
    output logic [15:0]           st_ext_index,
    input  logic [63:0]           st_ext_rdata
);
    // ---- front end ----
    // chip 1's halves of the front end's ports are constant 0; object_valid is not needed by the epoch
    /* verilator lint_off UNUSEDSIGNAL */
    logic [1:0]        fe_present, fe_irq_ack;
    logic [1:0][15:0]  fe_pointer, fe_selector, fe_flip, fe_written;
    logic [1:0][255:0] fe_registers;
    logic [1:0][2:0]   fe_tile_valid;
    logic [1:0][2:0][31:0] fe_tile_pair;
    logic [1:0]        fe_object_valid;
    logic [1:0][63:0]  fe_object_entry;
    /* verilator lint_on UNUSEDSIGNAL */
    logic              sc_en;
    logic [7:0]        sc_entry;
    logic              fe_owns, fe_capture, fe_restore, fe_capture_valid, fe_restore_ready;
    logic [11:0]       fe_index, fe_word_count;
    logic [63:0]       fe_word, fe_capture_word;

    toaplan_gp_frontend #(.STATE_SERVICE(1'b1)) u_front (
        .clk(clk), .rst(rst), .board_id(board_id), .quiesce(quiesce_req),
        .req_valid(req_valid), .req_write(req_write), .req_ready(req_ready), .req_addr(req_addr),
        .req_data(req_data), .req_lanes(req_lanes), .req_tag(req_tag),
        .rsp_valid(rsp_valid), .rsp_fault(rsp_fault), .rsp_ready(rsp_ready), .rsp_data(rsp_data), .rsp_tag(rsp_tag),
        .gp_status({16'd0, status_word}), .gp_present(fe_present), .irq_ack(fe_irq_ack),
        .gp_pointer(fe_pointer), .gp_selector(fe_selector), .gp_registers(fe_registers),
        .gp_flip(fe_flip), .gp_written(fe_written),
        .tile_read({3'd0, tile_en}), .tile_index({30'd0, tile_idx}), .tile_valid(fe_tile_valid),
        .tile_pair(fe_tile_pair),
        .object_read({1'b0, sc_en}), .object_index({8'd0, sc_entry}), .object_valid(fe_object_valid),
        .object_entry(fe_object_entry), .gp_sprite_write(gp_sprite_write),
        .state_owns(fe_owns), .capture_request(fe_capture), .restore_valid(fe_restore), .state_index(fe_index),
        .restore_word(fe_word), .capture_valid(fe_capture_valid), .restore_ready(fe_restore_ready),
        .capture_word(fe_capture_word), .state_word_count(fe_word_count)
    );

    assign gp_present   = fe_present[0];
    assign irq_ack      = fe_irq_ack[0];
    assign pointer      = fe_pointer[0];
    assign sel_raw      = fe_selector[0];
    assign reg_raw_flat = fe_registers[0];
    assign reg_flip     = fe_flip[0];
    assign reg_written  = fe_written[0];
    assign tile_valid   = fe_tile_valid[0];
    assign spr_scroll_x_live = fe_registers[0][16*rzgp_pkg::REG_SP_X +: 16];

    // the tile builder reads {code, attr}; the VRAM serves {attr, code}
    genvar p;
    generate for (p = 0; p < 3; p++) begin : pair_order
        assign tile_pair[p] = {fe_tile_pair[0][p][15:0], fe_tile_pair[0][p][31:16]};
    end endgenerate

    // ---- quiesce acknowledge: a full clock of quiesce, no CPU reply outstanding, the epoch idle ----
    logic quiesce_req_d, quiesce_ack_q, epoch_idle, cmd_idle;
    assign cmd_idle = !rsp_valid;
    always_ff @(posedge clk) begin
        if (rst) begin
            quiesce_req_d <= 1'b0;
            quiesce_ack_q <= 1'b0;
        end else begin
            quiesce_req_d <= quiesce_req;
            quiesce_ack_q <= quiesce_req && quiesce_req_d && cmd_idle && epoch_idle;
        end
    end
    assign quiesce_ack = quiesce_ack_q;

    // ---- epoch ----
    logic [15:0] spr_scroll_y_live;
    assign spr_scroll_y_live = fe_registers[0][16*rzgp_pkg::REG_SP_Y +: 16];
    logic        gen_we, gen_rd_en, bk_we, slot_we, yview_we;
    logic [9:0]  gen_addr;
    logic [63:0] gen_wdata, bk_wdata, bk_rdata, raw_entry;
    logic [1:0]  slot_we_idx;
    logic [17:0] slot_wdata, slot_meta0, slot_meta1, slot_meta2;
    logic [16:0] yview_wdata;

    rzgp_epoch u_epoch (
        .clk(clk), .rst(rst),
        .capture_event(capture_event && gp_present), .quiesce_req(quiesce_req), .st_mode(quiesce_ack_q),
        .sc_en(sc_en), .sc_entry(sc_entry), .sc_data(fe_object_entry[0]),
        .live_sprite_write(gp_sprite_write),
        .spr_scroll_y_live(spr_scroll_y_live),
        .job_acquire(job_acquire && gp_present), .job_release(job_release),
        .job_held(job_held), .job_gen_valid(job_gen_valid), .job_gen_seq(job_gen_seq),
        .job_gen_collided(job_gen_collided), .job_acq_refused(job_acq_refused),
        .job_spr_scroll_y(job_spr_scroll_y), .job_spr_scroll_y_valid(job_spr_scroll_y_valid),
        .spr_scroll_y_view(spr_scroll_y_view), .spr_scroll_y_view_valid(spr_scroll_y_view_valid),
        .spr_rd_en(spr_rd_en), .spr_rd_index(spr_rd_index), .spr_rd_entry(raw_entry),
        .spr_rd_valid(spr_rd_valid), .spr_rd_gen_valid(spr_rd_gen_valid), .spr_rd_gen_seq(spr_rd_gen_seq),
        .capture_busy(capture_busy), .capture_pending(capture_pending), .capture_done(capture_done),
        .capture_seq(capture_seq),
        .cnt_deferred(cnt_capture_deferred), .cnt_overrun(cnt_capture_overrun),
        .cnt_collision(cnt_capture_collision), .cnt_ignored(cnt_capture_ignored),
        .epoch_idle(epoch_idle),
        .st_gen_we(gen_we), .st_gen_rd_en(gen_rd_en), .st_gen_addr(gen_addr), .st_gen_wdata(gen_wdata),
        .bk_we(bk_we), .bk_wdata(bk_wdata), .bk_rdata(bk_rdata),
        .slot_we(slot_we), .slot_we_idx(slot_we_idx), .slot_wdata(slot_wdata),
        .slot_meta0(slot_meta0), .slot_meta1(slot_meta1), .slot_meta2(slot_meta2),
        .yview_we(yview_we), .yview_wdata(yview_wdata)
    );

    // a descriptor of a generation that is not valid reads as 0
    assign spr_rd_entry = spr_rd_gen_valid ? raw_entry : 64'd0;

    // ---- state port ----
    // state access only while the quiesce is both requested and acknowledged
    logic quiesced;
    assign quiesced = quiesce_ack_q && quiesce_req;
    t2_gp_state u_state (
        .clk(clk), .rst(rst), .quiesced(quiesced),
        .st_valid(st_valid), .st_ready(st_ready), .st_write(st_write), .st_region(st_region),
        .st_index(st_index), .st_wdata(st_wdata), .st_done(st_done), .st_rdata(st_rdata), .st_err(st_err),
        .fe_owns(fe_owns), .fe_capture(fe_capture), .fe_restore(fe_restore), .fe_index(fe_index),
        .fe_word(fe_word), .fe_capture_valid(fe_capture_valid), .fe_restore_ready(fe_restore_ready),
        .fe_capture_word(fe_capture_word), .fe_word_count(fe_word_count),
        .gen_we(gen_we), .gen_rd_en(gen_rd_en), .gen_addr(gen_addr), .gen_wdata(gen_wdata), .gen_rdata(raw_entry),
        .bk_we(bk_we), .bk_wdata(bk_wdata), .bk_rdata(bk_rdata),
        .slot_we(slot_we), .slot_we_idx(slot_we_idx), .slot_wdata(slot_wdata),
        .slot_meta0(slot_meta0), .slot_meta1(slot_meta1), .slot_meta2(slot_meta2),
        .yview_we(yview_we), .yview_wdata(yview_wdata),
        .yview_rdata({spr_scroll_y_view_valid, spr_scroll_y_view}),
        .counters_rdata({cnt_capture_ignored, cnt_capture_collision, cnt_capture_overrun, cnt_capture_deferred}),
        .ext_we(st_ext_we), .ext_region(st_ext_region), .ext_index(st_ext_index), .ext_rdata(st_ext_rdata)
    );
endmodule
`default_nettype wire
