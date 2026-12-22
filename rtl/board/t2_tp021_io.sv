// SPDX-License-Identifier: GPL-3.0-or-later
// TP-021 I/O beside the shared 68000 side: the map's reply to the bus owner, the shared-RAM window, the spinner counters, the jumpers and the coin latch.
`default_nettype none

module t2_tp021_io (
    input  logic        clk,
    input  logic        rst,                    // the 68000's reset
    // requests from toaplan_main_bus while TP-021's flag is set (not the program ROM's reads, not the GP9001)
    input  logic        req_valid,
    input  logic        req_write,
    output logic        req_ready,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [23:0] req_addr,               // A0 unread: the bus owner's word address
    input  logic [15:0] req_data,               // D15-D8 unread: the latch and the shared RAM take the low byte
    input  logic [1:0]  req_lanes,              // {upper, lower}; the upper unread
    /* verilator lint_on UNUSEDSIGNAL */
    output logic        rsp_valid,
    input  logic        rsp_ready,
    output logic [15:0] rsp_data,
    output logic        rsp_late,               // after a shared-RAM read's reply, while AS stays low: rsp_data follows the RAM
    // the 68000's pins for the selects the board holds for the whole cycle
    input  logic        as_n,
    input  logic [23:12] eab_hi,
    // the work RAM: one clock at the accept, the word back on the next clock
    output logic        work_en,
    input  logic [15:0] work_rdata,
    // palette (t2_palette's CPU port): select and read data
    output logic        pal_sel,
    input  logic [15:0] pal_rdata,
    // the shared RAM's 68000 port (t2_shram): a request at the accept, the byte back with sh_done; re-read until AS rises
    output logic        sh_req,
    output logic        sh_write,
    output logic [10:0] sh_addr,
    output logic [7:0]  sh_wdata,
    output logic        sh_reread,
    input  logic [7:0]  sh_q,
    input  logic        sh_done,
    // the jumpers (the DIP word's bits 19-16) and the players' spinners {toggle per update, signed delta}
    input  logic [3:0]  jmpr,
    input  logic        hold,                   // the board halt: no count; the toggle re-synced at the release, no delta
    input  logic [8:0]  spin1,
    input  logic [8:0]  spin2,
    // the coin latch at 0x181001: counters and lockouts, no pin on MiSTer
    output logic [7:0]  coin_ctrl,
    // state access: {toggles 2 and 1, consumed and current of players 2 and 1, the coin latch}
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [63:0] st_in,                  // bits 63-42 unused
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [63:0] st_out
);
    localparam logic [9:0]  A_WORK = 10'h020;   // A23-A14: work RAM, 0x080000-0x083FFF, no mirror
    localparam logic [11:0] A_PAL = 12'h0C0, A_SHR = 12'h180, A_IO = 12'h181;   // A23-A12: palette, shared RAM, I/O
    localparam logic [10:0] IO_COIN = 11'h000, IO_JMPR = 11'h006;              // A11-A1: 0x181000/1, 0x18100C/D
    localparam logic [23:1] A_P1 = 23'h08_0000, A_P2 = 23'h02_0000;            // A23-A1: 0x100000/1, 0x040000/1
    localparam logic [15:0] NONE = 16'hFFFF;    // an unselected read (D62)
    localparam logic [7:0]  SH_HI = 8'hFF;      // the shared RAM's upper byte on a read

    // board-timed select: AS and the palette window
    assign pal_sel = !as_n && eab_hi == A_PAL;

    // the reply in progress: Q_SHW waits for the shared RAM's byte, Q_SHR holds it, Q_LATE follows the RAM after it
    typedef enum logic [2:0] { Q_NONE, Q_WORK, Q_PAL, Q_SHW, Q_SHR, Q_LATE, Q_IO } reply_e;
    reply_e      reply, reply_d;
    logic [15:0] io_q;                          // (a) the reply word held: an I/O or spinner read's, or a waiting shared-RAM reply's
    logic [10:0] io_w;
    logic        accept, is_work, is_pal, is_shr, is_io, is_p1, is_p2, io_wr, rd_p1, rd_p2;
    assign io_w    = req_addr[11:1];
    assign is_work = req_addr[23:14] == A_WORK;
    assign is_pal  = req_addr[23:12] == A_PAL;
    assign is_shr  = req_addr[23:12] == A_SHR;
    assign is_io   = req_addr[23:12] == A_IO;
    assign is_p1   = req_addr[23:1] == A_P1;
    assign is_p2   = req_addr[23:1] == A_P2;
    assign accept  = req_valid && req_ready;
    assign io_wr   = accept && req_write && is_io && req_lanes[0];
    assign rd_p1   = accept && !req_write && is_p1;
    assign rd_p2   = accept && !req_write && is_p2;
    assign req_ready = !rst && (reply == Q_NONE || reply == Q_LATE);
    assign rsp_late  = !rst && reply == Q_LATE;
    assign work_en   = accept && is_work;

    // the reply's valid: at once, or with the shared RAM's byte
    always_comb begin
        case (reply)
            Q_WORK, Q_PAL, Q_SHR, Q_IO: rsp_valid = !rst;
            Q_SHW:                      rsp_valid = !rst && sh_done;
            default:                    rsp_valid = 1'b0;
        endcase
    end

    // the reply's word: the accepted request's source; the shared RAM's byte under 0xFF, held in io_q while it waits
    always_comb begin
        case (reply)
            Q_WORK:              rsp_data = work_rdata;
            Q_PAL:               rsp_data = pal_rdata;
            Q_SHW, Q_LATE:       rsp_data = {SH_HI, sh_q};
            default:             rsp_data = io_q;
        endcase
    end

    // next reply: the accepted request's region; a shared-RAM read is late from its transfer until AS rises
    always_comb begin
        reply_d = reply;
        if (accept) begin
            if (is_work) reply_d = Q_WORK;
            else if (is_pal) reply_d = Q_PAL;
            else if (is_shr && !req_write) reply_d = Q_SHW;
            else reply_d = Q_IO;                // the jumpers, the spinners, shared-RAM writes, anything unselected
        end else begin
            case (reply)
                Q_SHW:   if (sh_done) reply_d = rsp_ready ? Q_LATE : Q_SHR;
                Q_SHR:   if (rsp_ready) reply_d = Q_LATE;
                Q_LATE:  if (as_n) reply_d = Q_NONE;
                Q_NONE:  ;
                Q_WORK, Q_PAL, Q_IO: if (rsp_valid && rsp_ready) reply_d = Q_NONE;
                default: reply_d = Q_NONE;      // the unused code returns to Q_NONE
            endcase
        end
    end

    // reply state register
    always_ff @(posedge clk) begin
        if (rst) reply <= Q_NONE;
        else reply <= reply_d;
    end

    // the shared RAM: the request at the accept, a write only with LDS (D7-D0); re-read from the reply's start until AS rises
    always_comb begin
        sh_req    = accept && is_shr && (!req_write || req_lanes[0]);
        sh_write  = req_write;
        sh_addr   = req_addr[11:1];
        sh_wdata  = req_data[7:0];
        sh_reread = reply == Q_SHW || reply == Q_SHR || reply == Q_LATE;
    end

    // the spinners: a toggle change adds the delta (mod 256); a read returns the change since the last read and consumes it
    logic [7:0] cur1, con1, cur2, con2;         // (a) each player's position and the position its last read returned
    logic       tog1, tog2;                     // (a) each player's last toggle seen
    logic [7:0] d1, d2;
    logic       hold_q;                         // (a) the halt's hold one clock ago: counts end a clock after it rises
    assign d1 = cur1 - con1;
    assign d2 = cur2 - con2;
    always_ff @(posedge clk) hold_q <= hold;
    always_ff @(posedge clk) begin
        if (rst) {cur1, con1, tog1} <= {8'd0, 8'd0, spin1[8]};
        else if (st_load) {cur1, con1, tog1} <= {st_in[15:8], st_in[23:16], st_in[40]};
        else begin
            if (rd_p1) con1 <= cur1;
            if (hold_q && !hold) tog1 <= spin1[8];
            else if (!hold_q && spin1[8] != tog1) {cur1, tog1} <= {cur1 + spin1[7:0], spin1[8]};
        end
    end
    always_ff @(posedge clk) begin
        if (rst) {cur2, con2, tog2} <= {8'd0, 8'd0, spin2[8]};
        else if (st_load) {cur2, con2, tog2} <= {st_in[31:24], st_in[39:32], st_in[41]};
        else begin
            if (rd_p2) con2 <= cur2;
            if (hold_q && !hold) tog2 <= spin2[8];
            else if (!hold_q && spin2[8] != tog2) {cur2, tog2} <= {cur2 + spin2[7:0], spin2[8]};
        end
    end

    // the reply word an accepted read returns, 0xFFFF otherwise; the shared RAM's byte at sh_done
    always_ff @(posedge clk) begin
        if (rst) io_q <= NONE;
        else if (accept) begin
            io_q <= NONE;
            if (!req_write) begin
                if (is_p1) io_q <= {{8{d1[7]}}, d1};
                else if (is_p2) io_q <= {{8{d2[7]}}, d2};
                else if (is_io && io_w == IO_JMPR) io_q <= {12'h000, jmpr};
            end
        end else if (reply == Q_SHW && sh_done) io_q <= {SH_HI, sh_q};
    end

    // the coin latch: an accepted LDS write of 0x181000/1, bits 7-0
    always_ff @(posedge clk) begin
        if (rst) coin_ctrl <= 8'd0;
        else if (st_load) coin_ctrl <= st_in[7:0];
        else if (io_wr && io_w == IO_COIN) coin_ctrl <= req_data[7:0];
    end
    assign st_out = {22'd0, tog2, tog1, con2, cur2, con1, cur1, coin_ctrl};
endmodule

`default_nettype wire
