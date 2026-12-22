// SPDX-License-Identifier: GPL-3.0-or-later
// High scores from MAME hiscore.dat: ToaplanV25's layout (index 5), score file (index 2) and work-RAM walk, with a
// per-line write test, a bounded 68000 hold (or a board halt) for the restore, the score word and the force-off.
`default_nettype none

module t2_score #(
    parameter int HOLD_WAIT  = 1024,       // clocks to wait for the 68000 hold before the attempt is abandoned
    parameter int HALT_WAIT  = 4194304,    // clocks to wait for the board halt (about three frames)
    parameter int APPLY_MAX  = 1024        // clocks the restore walk may take under the hold
) (
    input  logic        clk,
    input  logic        rst_plat,          // platform reset
    input  logic        rst_board,         // board reset: index 5 and the score file are taken only while it is high
    input  logic        fo_hs,             // force-off (debug build; 0 in the release)
    input  logic        use_halt,          // 1: the restore holds the board through t2_halt; 0: the 68000 hold
    // hps_io
    input  logic        ioctl_download,
    input  logic        ioctl_upload,
    input  logic        ioctl_wr,
    input  logic [15:0] ioctl_index,
    input  logic [26:0] ioctl_addr,
    input  logic [7:0]  ioctl_dout,
    output logic [7:0]  ioctl_din,
    output logic        ioctl_upload_req,
    // OSD
    input  logic        osd_status,
    input  logic        autosave,          // status[7]
    input  logic        save_cmd,          // status[8], a one-clock pulse
    output logic        layout_valid,      // to mask bit 4 (lines hidden without a layout)
    // the raster point of the scan, and the save-state system
    input  logic        scan_tick,         // one clock per frame
    input  logic        ss_busy,           // save states busy: no new scan
    output logic        hs_busy,           // a walk or a restore under way: save states unavailable
    input  logic        ss_fail_clear,     // a failed load before its reset: clear the score state
    // work-RAM service port (toaplan_work_ram, out of t2_board)
    output logic        svc_req,
    output logic        svc_write,
    output logic        svc_owns,
    output logic [14:0] svc_addr,
    output logic [15:0] svc_data,
    output logic [1:0]  svc_lanes,
    input  logic        svc_ready,
    input  logic        svc_done,
    input  logic [15:0] svc_q,
    // the 68000's work-RAM writes (t2_board's port A)
    input  logic        cpu_wr,
    input  logic [14:0] cpu_addr,
    input  logic [1:0]  cpu_lanes,
    // the 68000 hold with repay (toaplan_main_bus B14, t2_cpu_repay patch C)
    output logic        hs_hold_req,
    input  logic        hs_held,
    // the board-halt fallback (t2_halt)
    output logic        hs_halt_req,
    input  logic        hs_halt_ok,
    // state word, device 0x35 (class B)
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0] st_in,             // bits 1-0 are the word's; 31-2 are 0
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] st_out
);
    // ---- index 1 byte 0: the board id the layout is checked against (the loader takes its own at index 0) ----
    logic [2:0] pend_board;
    always_ff @(posedge clk) begin
        if (rst_plat) pend_board <= 3'd0;
        else if (ioctl_download && ioctl_index == 16'd1 && ioctl_wr && ioctl_addr == 27'd0) pend_board <= ioctl_dout[2:0];
    end

    // ---- the layout (index 5), its download registered once ----
    logic        l_inv, l_dl, l_wr;
    logic [26:0] l_addr;
    logic [7:0]  l_data;
    always_ff @(posedge clk) begin
        l_inv  <= ioctl_download && ioctl_index == 16'd1;
        l_dl   <= ioctl_download && ioctl_index == 16'd5 && rst_board;
        l_wr   <= ioctl_wr;
        l_addr <= ioctl_addr;
        l_data <= ioctl_dout;
    end
    logic [31:0] title;
    logic [2:0]  ranges, spans;
    logic [8:0]  bytes_n, r_len, s_len;
    logic [15:0] r_off, s_off;
    logic [7:0]  r_first, r_last;
    logic [1:0]  query;
    logic [63:0] line_lo, line_hi;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [14:0] first_word, last_word;    // the bounding span: not used (the write test is per line)
    /* verilator lint_on UNUSEDSIGNAL */
    toaplan_score_layout layout (
        .clk(clk), .reset(rst_plat), .invalidate(l_inv), .download(l_dl), .wr(l_wr), .board_id(pend_board),
        .address(l_addr), .data(l_data), .query(query), .valid(layout_valid), .title_id(title),
        .range_count(ranges), .score_bytes(bytes_n), .first_word(first_word), .last_word(last_word),
        .range_offset(r_off), .range_length(r_len), .range_first(r_first), .range_last(r_last),
        .line_lo(line_lo), .line_hi(line_hi), .span_count(spans), .span_offset(s_off), .span_length(s_len)
    );

    // ---- the 68000's writes, registered once, tested against each line at byte precision ----
    logic        cw_q;
    logic [14:0] ca_q;
    logic [1:0]  cl_q;
    logic [15:0] wb_lo, wb_hi;
    logic        hit;
    wire  [3:0]  line_in = {ranges > 3'd3, ranges > 3'd2, ranges > 3'd1, ranges > 3'd0};    // the layout's lines, one bit each
    always_ff @(posedge clk) begin
        cw_q <= cpu_wr && cpu_lanes != 2'b00;
        ca_q <= cpu_addr;
        cl_q <= cpu_lanes;
    end
    assign wb_lo = {ca_q, !cl_q[1]};    // the high lane is the even byte
    assign wb_hi = {ca_q, cl_q[0]};     // the low lane is the odd byte
    always_comb begin
        hit = 1'b0;
        for (int i = 0; i < 4; i++)
            if (line_in[i] && wb_lo <= line_hi[16*i +: 16] && line_lo[16*i +: 16] <= wb_hi) hit = cw_q;
    end

    // ---- the hold or halt, its grant and its bounds ----
    logic       hold_request, granted, applied, abandon, walk_abort;
    logic       walk_start, walk_restore, walk_guard, walk_busy, walk_done, walk_matched, capture;
    logic [7:0] walk_offset, capture_data, walk_data;
    logic [22:0] wait_cnt;
    logic [10:0] apply_cnt;
    assign granted = use_halt ? hs_halt_ok : hs_held;
    always_ff @(posedge clk) begin
        if (rst_board || !hold_request) applied <= 1'b0;
        else if (walk_start && walk_restore) applied <= 1'b1;
    end
    always_ff @(posedge clk) begin
        abandon <= 1'b0;
        walk_abort <= 1'b0;
        if (rst_board || !hold_request || abandon) begin
            wait_cnt <= '0;
            apply_cnt <= '0;
        end else if (!applied) begin
            if (!granted) wait_cnt <= wait_cnt + 23'd1;
            if (!granted && {9'd0, wait_cnt} == (use_halt ? HALT_WAIT - 1 : HOLD_WAIT - 1)) abandon <= 1'b1;
        end else begin
            apply_cnt <= apply_cnt + 11'd1;
            if ({21'd0, apply_cnt} == APPLY_MAX - 1) begin
                abandon <= 1'b1;
                walk_abort <= 1'b1;
            end
        end
    end

    // ---- the score file (index 2) ----
    logic [7:0] upload_data;
    logic       upload_request;
    logic [2:0] st_word;
    /* verilator lint_off PINCONNECTEMPTY */
    toaplan_score_file scores (
        .clk(clk), .reset(rst_plat || (ioctl_download && ioctl_index == 16'd1)), .live(!rst_board && !ss_fail_clear),
        .frame_start(scan_tick), .prefix_eeprom(1'b0), .scan_block(ss_busy || fo_hs),
        .restore_initialized(1'b0), .restored_initialized(1'b0), .initialized(),
        .rx(ioctl_download && ioctl_index == 16'd2 && rst_board), .tx(ioctl_upload && ioctl_index == 16'd2),
        .wr(ioctl_wr), .host_addr(ioctl_addr), .host_data(ioctl_dout), .upload_data(upload_data),
        .osd(osd_status), .autosave(autosave), .save_command(save_cmd), .upload_request(upload_request),
        .layout_valid(layout_valid), .title_id(title), .score_bytes(bytes_n), .changed_during_capture(hit),
        .paused(granted), .hold_request(hold_request), .walk_start(walk_start), .walk_restore(walk_restore),
        .walk_check_guards(walk_guard), .walk_done(walk_done), .walk_matched(walk_matched), .capture(capture),
        .walk_offset(walk_offset), .capture_data(capture_data), .walk_data(walk_data), .abandon(abandon),
        .st_load(st_load), .st_in(st_in[1:0]), .st_word(st_word)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- the walk over the work RAM's service port ----
    logic        w_req, w_write;
    logic [14:0] w_addr;
    logic [15:0] w_data;
    logic [1:0]  w_lanes;
    toaplan_score_walk walk (
        .clk(clk), .reset(rst_board || !layout_valid || walk_abort || ss_fail_clear || st_load), .start(walk_start),
        .restore(walk_restore), .layout_valid(layout_valid), .check_guards(walk_guard), .range_count(ranges),
        .range_query(query), .range_offset(r_off), .range_length(r_len), .range_first(r_first),
        .range_last(r_last), .span_count(spans), .span_offset(s_off), .span_length(s_len), .busy(walk_busy),
        .done(walk_done), .matched(walk_matched), .ram_req(w_req), .ram_write(w_write), .ram_addr(w_addr),
        .ram_lanes(w_lanes), .ram_data(w_data), .ram_ready(svc_ready), .ram_done(svc_done), .ram_q(svc_q),
        .file_offset(walk_offset), .file_data(walk_data), .capture(capture), .capture_data(capture_data)
    );

    // ---- outputs: the force-off selects at each one ----
    assign svc_req   = w_req && !fo_hs;
    assign svc_write = w_write;
    assign svc_addr  = w_addr;
    assign svc_data  = w_data;
    assign svc_lanes = w_lanes;
    always_ff @(posedge clk) begin
        hs_hold_req <= hold_request && !use_halt && !fo_hs && !rst_board;
        hs_halt_req <= hold_request && use_halt && !fo_hs && !rst_board;
        svc_owns    <= hold_request && granted && !fo_hs;
        hs_busy     <= walk_busy || hold_request;
        ioctl_upload_req <= upload_request && !fo_hs;
    end
    assign ioctl_din = upload_data;
    assign st_out = {29'd0, st_word};
endmodule

`default_nettype wire
