// SPDX-License-Identifier: GPL-3.0-or-later
// TP-020 I/O beside the shared 68000 side: the map's reply to the bus owner, the I/O words, the coin latch and the sound command latch.
`default_nettype none

module t2_tp020_io (
    input  logic        clk,
    input  logic        rst,                    // the 68000's reset
    // requests from toaplan_main_bus while TP-020's flag is set (not the program ROM's reads, not the GP9001)
    input  logic        req_valid,
    input  logic        req_write,
    output logic        req_ready,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [23:0] req_addr,               // A0 unread: the bus owner's word address
    input  logic [15:0] req_data,               // D15-D8 unread: the latches take the low byte
    input  logic [1:0]  req_lanes,              // {upper, lower}; the upper unread
    /* verilator lint_on UNUSEDSIGNAL */
    output logic        rsp_valid,
    input  logic        rsp_ready,
    output logic [15:0] rsp_data,
    // the 68000's pins for the selects the board holds for the whole cycle
    input  logic        as_n,
    input  logic [23:12] eab_hi,
    // the work RAM: one clock at the accept, the word back on the next clock
    output logic        work_en,
    input  logic [15:0] work_rdata,
    // palette (t2_palette's CPU port): select and read data
    output logic        pal_sel,
    input  logic [15:0] pal_rdata,
    // switches and inputs (1 = on or pressed, as the 68000 reads them); jmpr is the DIP word's jumper byte
    input  logic [7:0]  dswa,
    input  logic [7:0]  dswb,
    input  logic [7:0]  jmpr,
    input  logic [7:0]  in1,
    input  logic [7:0]  in2,
    input  logic [7:0]  sys,
    // the coin latch at 0x180041: counters and lockouts, no pin on MiSTer
    output logic [7:0]  coin_ctrl,
    // the sound command latch's MCU side: its read of 0x84 (one clock, at its decode), the latch, port A's input pins
    input  logic        mcu_take,
    output logic [7:0]  mcu_cmd,
    output logic [7:0]  mcu_pa,
    // state access: {pending, the command latch, the coin latch}
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [63:0] st_in,                  // bits 63-17 unused
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [63:0] st_out
);
    localparam logic [7:0]  A_WORK = 8'h08;     // A23-A16: work RAM, 0x080000-0x08FFFF
    localparam logic [11:0] A_PAL = 12'h0C0, A_IO = 12'h180;   // A23-A12: palette, I/O
    localparam logic [10:0] IO_DSWA = 11'h000, IO_DSWB = 11'h008, IO_SYS = 11'h010, IO_JMPR = 11'h018,
                            IO_COIN = 11'h020, IO_IN1 = 11'h028, IO_IN2 = 11'h030, IO_CMD = 11'h038;   // A11-A1
    localparam logic [15:0] NONE = 16'h0000;    // an unselected read
    localparam logic [2:0]  JMPR_HI = 3'b000;   // JMPR bits 7-5

    // board-timed select: AS and the palette window
    assign pal_sel = !as_n && eab_hi == A_PAL;

    // the reply in progress
    typedef enum logic [1:0] { Q_NONE, Q_WORK, Q_PAL, Q_IO } reply_e;
    reply_e      reply, reply_d;
    logic [15:0] io_q;                          // (d) the reply word of an accepted I/O or unselected read
    logic [7:0]  cmd;                           // (a) the sound command latch
    logic        pending;                       // (a) a command written and not yet taken by the MCU
    logic [10:0] io_w;
    logic        accept, is_work, is_pal, is_io, io_wr, cmd_wr;
    assign io_w      = req_addr[11:1];
    assign is_work   = req_addr[23:16] == A_WORK;
    assign is_pal    = req_addr[23:12] == A_PAL;
    assign is_io     = req_addr[23:12] == A_IO;
    assign accept    = req_valid && req_ready;
    assign io_wr     = accept && req_write && is_io;
    assign cmd_wr    = io_wr && io_w == IO_CMD;
    assign req_ready = !rst && reply == Q_NONE;
    assign rsp_valid = !rst && reply != Q_NONE;
    assign work_en   = accept && is_work;

    // the reply's word: the accepted request's source
    always_comb begin
        case (reply)
            Q_WORK:  rsp_data = work_rdata;
            Q_PAL:   rsp_data = pal_rdata;
            default: rsp_data = io_q;
        endcase
    end

    // next reply: the accepted request's region, back to Q_NONE when the bus owner takes it
    always_comb begin
        reply_d = reply;
        if (accept) begin
            if (is_work) reply_d = Q_WORK;
            else if (is_pal) reply_d = Q_PAL;
            else reply_d = Q_IO;                // the I/O words, anything unselected
        end else begin
            case (reply)
                Q_WORK, Q_PAL, Q_IO: if (rsp_valid && rsp_ready) reply_d = Q_NONE;
                default: ;                      // Q_NONE waits for a request
            endcase
        end
    end

    // reply state register
    always_ff @(posedge clk) begin
        if (rst) reply <= Q_NONE;
        else reply <= reply_d;
    end

    // the I/O word an accepted read returns, 0x0000 otherwise
    always_ff @(posedge clk) begin
        if (rst) io_q <= NONE;
        else if (accept) begin
            io_q <= NONE;
            if (is_io && !req_write) begin
                case (io_w)
                    IO_DSWA: io_q <= {dswa, dswa};
                    IO_DSWB: io_q <= {dswb, dswb};
                    IO_SYS:  io_q <= {jmpr, sys};
                    IO_JMPR: io_q <= {2{JMPR_HI, !pending, jmpr[3:0]}};
                    IO_IN1:  io_q <= {in1, in1};
                    IO_IN2:  io_q <= {in2, in2};
                    default: io_q <= NONE;
                endcase
            end
        end
    end

    // the coin latch: an accepted LDS write of 0x180040/1, bits 7-0
    always_ff @(posedge clk) begin
        if (rst) coin_ctrl <= 8'd0;
        else if (st_load) coin_ctrl <= st_in[7:0];
        else if (io_wr && req_lanes[0] && io_w == IO_COIN) coin_ctrl <= req_data[7:0];
    end

    // the sound command latch: D7-D0 of any accepted write of 0x180070/1
    always_ff @(posedge clk) begin
        if (rst) cmd <= 8'd0;
        else if (st_load) cmd <= st_in[15:8];
        else if (cmd_wr) cmd <= req_data[7:0];
    end

    // pending: set by the 68000's write, cleared by the MCU's take; the take wins on a shared clock
    always_ff @(posedge clk) begin
        if (rst) pending <= 1'b0;
        else if (st_load) pending <= st_in[16];
        else if (mcu_take) pending <= 1'b0;
        else if (cmd_wr) pending <= 1'b1;
    end

    assign mcu_cmd = cmd;
    assign mcu_pa  = {8{pending}};
    assign st_out  = {47'd0, pending, cmd, coin_ctrl};
endmodule

`default_nettype wire
