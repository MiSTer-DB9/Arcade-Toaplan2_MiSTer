// SPDX-License-Identifier: GPL-3.0-or-later
// TP-033 I/O beside the shared 68000 side: the map's reply to the bus owner, the I/O words and the bank and coin latches.
`default_nettype none

module t2_tp033_io (
    input  logic        clk,
    input  logic        rst,                    // the 68000's reset
    // requests from toaplan_main_bus while TP-033's flag is set (not the program ROM's reads, not the GP9001)
    input  logic        req_valid,
    input  logic        req_write,
    output logic        req_ready,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [23:0] req_addr,               // A19-A6 and A0 unread: the regions and the I/O words mirror
    input  logic [15:0] req_data,               // D15-D8 unread: the latches and the sound chips are on the low byte
    input  logic [1:0]  req_lanes,              // {upper, lower}; the upper unread
    /* verilator lint_on UNUSEDSIGNAL */
    output logic        rsp_valid,
    input  logic        rsp_ready,
    output logic [15:0] rsp_data,
    // the 68000's pins for the selects the board holds for the whole cycle
    input  logic        as_n,
    input  logic [23:20] eab_hi,
    // the shared work RAM: one clock at the accept, the word back on the next clock
    output logic        work_en,
    input  logic [15:0] work_rdata,
    // palette (t2_palette's CPU port): select and read data
    output logic        pal_sel,
    input  logic [15:0] pal_rdata,
    // YM2151 and M6295: one clock at the accept, the byte back on the next clock
    output logic        snd_sel,
    output logic        snd_write,
    output logic [1:0]  snd_addr,               // 0 M6295, 2 YM2151 address, 3 YM2151 data and status
    output logic [7:0]  snd_wdata,
    input  logic [7:0]  snd_rdata,
    // switches, inputs (1 = on or pressed, as the 68000 reads them) and the 0x700000 word
    input  logic [7:0]  dswa,
    input  logic [7:0]  dswb,
    input  logic [7:0]  in1,
    input  logic [7:0]  in2,
    input  logic [7:0]  in3,
    input  logic [7:0]  in4,
    input  logic [7:0]  sys,
    input  logic [15:0] vc_word,                // {b15, b14, JMPR[13:10], count[9:0]}
    // the latches: the M6295's A18 (0x700031 bit 0) and the coin latch (0x700035 bits 4-0)
    output logic        oki_bank,
    output logic [4:0]  coin_ctrl,
    // the recorder's bank event: one clock at the accept that writes the bank latch, with the written low byte
    output logic        bank_ev,
    output logic [7:0]  bank_d,
    // state access: {the 0x700000 counter (reserved), {bank, coin latch}}
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [63:0] st_in,                  // bits 63-6 unused
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [63:0] st_out
);
    localparam logic [3:0] R_WORK = 4'h1, R_PAL = 4'h4, R_YM = 4'h5, R_OKI = 4'h6, R_IO = 4'h7;
    localparam logic [3:0] IO_VC = 4'h0, IO_DSWA = 4'h1, IO_DSWB = 4'h2, IO_IN1 = 4'h3, IO_IN2 = 4'h4, IO_IN3 = 4'h5,
                           IO_IN4 = 4'h6, IO_SYS = 4'h7, IO_BANK = 4'hC, IO_COIN = 4'hD;
    localparam logic [7:0]  HI = 8'h00;         // the upper byte of the I/O words and the sound chips' replies
    localparam logic [15:0] OPEN = 16'hFFFF;    // a selected but unconnected read

    // board-timed selects: AS and the 1 MB region, A23 low
    assign pal_sel = !as_n && !eab_hi[23] && eab_hi == R_PAL;

    // the reply in progress
    typedef enum logic [2:0] { Q_NONE, Q_WORK, Q_PAL, Q_SND, Q_IO } reply_e;
    reply_e      reply, reply_d;
    logic [15:0] io_q;                          // (a) the I/O word an accepted read returns
    logic [3:0]  region, io_w;
    logic        sel, accept, is_snd, io_wr;
    assign region = req_addr[23:20];
    assign io_w   = req_addr[5:2];
    assign sel    = !req_addr[23];
    assign accept = req_valid && req_ready;
    assign is_snd = region == R_YM || region == R_OKI;
    assign io_wr  = accept && req_write && region == R_IO && req_lanes[0];
    assign req_ready = !rst && reply == Q_NONE && sel;
    assign rsp_valid = !rst && reply != Q_NONE;
    assign work_en   = accept && region == R_WORK;

    // the reply's word: the accepted request's source
    always_comb begin
        case (reply)
            Q_WORK:  rsp_data = work_rdata;
            Q_PAL:   rsp_data = pal_rdata;
            Q_SND:   rsp_data = {HI, snd_rdata};
            default: rsp_data = io_q;
        endcase
    end

    // next reply: the accepted request's region, none once the response is taken
    always_comb begin
        reply_d = reply;
        if (accept) begin
            case (region)
                R_WORK:       reply_d = Q_WORK;
                R_PAL:        reply_d = Q_PAL;
                R_YM, R_OKI:  reply_d = Q_SND;
                default:      reply_d = Q_IO;           // the I/O words, ROM writes, unmapped regions
            endcase
        end else if (rsp_valid && rsp_ready) reply_d = Q_NONE;
    end

    // reply state register
    always_ff @(posedge clk) begin
        if (rst) reply <= Q_NONE;
        else reply <= reply_d;
    end

    // the I/O word an accepted read returns, open bus otherwise
    always_ff @(posedge clk) begin
        if (rst) io_q <= OPEN;
        else if (accept) begin
            io_q <= OPEN;
            if (region == R_IO && !req_write) begin
                case (io_w)
                    IO_VC:   io_q <= vc_word;
                    IO_DSWA: io_q <= {HI, dswa};
                    IO_DSWB: io_q <= {HI, dswb};
                    IO_IN1:  io_q <= {HI, in1};
                    IO_IN2:  io_q <= {HI, in2};
                    IO_IN3:  io_q <= {HI, in3};
                    IO_IN4:  io_q <= {HI, in4};
                    IO_SYS:  io_q <= {HI, sys};
                    default: io_q <= OPEN;
                endcase
            end
        end
    end

    // the sound chips' strobe and register: M6295 in region 6, YM2151 in region 5 with A0 from A1
    always_comb begin
        snd_sel   = accept && is_snd;
        snd_write = req_write;
        snd_addr  = (region == R_OKI) ? 2'd0 : {1'b1, req_addr[1]};
        snd_wdata = req_data[7:0];
    end

    // the bank latch's write: an accepted LDS write of word 12 (0x700030)
    assign bank_ev = io_wr && io_w == IO_BANK;
    assign bank_d  = req_data[7:0];

    // the M6295 bank latch: the low byte of 0x700030, bit 0
    always_ff @(posedge clk) begin
        if (rst) oki_bank <= 1'b0;
        else if (st_load) oki_bank <= st_in[5];
        else if (bank_ev) oki_bank <= req_data[0];
    end

    // the coin latch: counters and lockouts, the low byte of 0x700034, bits 4-0
    always_ff @(posedge clk) begin
        if (rst) coin_ctrl <= 5'd0;
        else if (st_load) coin_ctrl <= st_in[4:0];
        else if (io_wr && io_w == IO_COIN) coin_ctrl <= req_data[4:0];
    end
    assign st_out = {32'd0, 26'd0, oki_bank, coin_ctrl};
endmodule

`default_nettype wire
