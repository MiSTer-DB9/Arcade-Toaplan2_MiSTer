// SPDX-License-Identifier: GPL-3.0-or-later
// TP-024 I/O beside the shared 68000 side: the map's reply to the bus owner, the raster port and the text layer.
`default_nettype none

module t2_tp024_io (
    input  logic        clk,
    input  logic        rst_plat,               // platform reset: the raster port's counter
    input  logic        rst,                    // the 68000's reset
    // requests from toaplan_main_bus while TP-024's flag is set (not the program ROM's reads, not the GP9001)
    input  logic        req_valid,
    input  logic        req_write,
    output logic        req_ready,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [23:0] req_addr,               // A19-A16 and A0 unread: the regions mirror
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [15:0] req_data,
    input  logic [1:0]  req_lanes,              // {upper, lower}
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
    // M6295 and YM2151: one clock at the accept, the byte back on the next clock
    output logic        snd_sel,
    output logic        snd_write,
    output logic [1:0]  snd_addr,               // 0 M6295, 2 YM2151 address, 3 YM2151 data and status
    output logic [7:0]  snd_wdata,
    input  logic [7:0]  snd_rdata,
    // switches and inputs (1 = on or pressed, as the 68000 reads them)
    input  logic [7:0]  dswa,
    input  logic [7:0]  dswb,
    input  logic [7:0]  jmpr,
    input  logic [7:0]  in1,
    input  logic [7:0]  in2,
    input  logic [7:0]  sys,
    output logic [3:0]  coin_ctrl,              // the coin latch at 0x70001F
    // the GP9001 block's syncs and blank, for the raster port
    input  logic        hs_n,
    input  logic        vs_n,
    input  logic        fblank_n,
    // the GP9001 block's pixel-rate raster, for the text layer, and its index for the palette's mux
    input  logic        pix_ce,
    input  logic [8:0]  px,
    input  logic [7:0]  py,
    input  logic        pvblank,
    output logic [10:0] tx_index,
    output logic        tx_fault,
    input  logic        hold,                   // the board halt: the raster port's count stands
    // state access: {the raster port, the coin latch}
    input  logic        st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [63:0] st_in,                  // bits 31-4 unused
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [63:0] st_out,
    // state access to the text RAMs: whole words while tx_st_own
    input  logic        tx_st_own,
    input  logic        tx_st_access,
    input  logic        tx_st_write,
    input  logic [23:0] tx_st_addr,
    input  logic [15:0] tx_st_wdata,
    output logic [15:0] tx_st_rdata
);
    localparam logic [3:0] R_WORK = 4'h1, R_PAL = 4'h3, R_TEXT = 4'h4, R_CHAR = 4'h5, R_RP = 4'h6, R_IO = 4'h7;
    localparam logic [3:0] IO_DSWA = 4'h0, IO_DSWB = 4'h1, IO_JMPR = 4'h2, IO_IN1 = 4'h3, IO_IN2 = 4'h4,
                           IO_SYS = 4'h5, IO_OKI = 4'h8, IO_YMA = 4'hA, IO_YMD = 4'hB, IO_COIN = 4'hF;
    localparam logic [15:0] OPEN = 16'hFFFF;    // a selected but unconnected read

    // board-timed selects: AS and the 1 MB region, A23 low
    logic as_lo, rp_sel;
    assign as_lo   = !as_n && !eab_hi[23];
    assign pal_sel = as_lo && eab_hi == R_PAL;
    assign rp_sel  = as_lo && eab_hi == R_RP;

    // the reply in progress
    typedef enum logic [2:0] { Q_NONE, Q_WORK, Q_PAL, Q_TX, Q_RP, Q_SND, Q_IO } reply_e;
    reply_e      reply, reply_d;
    logic [15:0] io_q, tx_rdata, rp_rdata;
    logic [3:0]  region, io_w;
    logic        sel, accept, is_snd, tx_en;
    assign region = req_addr[23:20];
    assign io_w   = req_addr[4:1];
    assign sel    = !req_addr[23];
    assign accept = req_valid && req_ready;
    assign is_snd = region == R_IO && (io_w == IO_OKI || io_w == IO_YMA || io_w == IO_YMD);
    assign req_ready = !rst && reply == Q_NONE && sel;
    assign rsp_valid = !rst && reply != Q_NONE;
    assign tx_en     = accept && (region == R_TEXT || region == R_CHAR);
    assign work_en   = accept && region == R_WORK;

    always_comb begin
        case (reply)
            Q_WORK:  rsp_data = work_rdata;
            Q_PAL:   rsp_data = pal_rdata;
            Q_TX:    rsp_data = tx_rdata;
            Q_RP:    rsp_data = rp_rdata;
            Q_SND:   rsp_data = {8'hFF, snd_rdata};
            default: rsp_data = io_q;
        endcase
    end

    // next reply: the accepted request's region, none once the response is taken
    always_comb begin
        reply_d = reply;
        if (accept) begin
            case (region)
                R_WORK:         reply_d = Q_WORK;
                R_PAL:          reply_d = Q_PAL;
                R_TEXT, R_CHAR: reply_d = Q_TX;
                R_RP:           reply_d = Q_RP;
                R_IO:           reply_d = is_snd ? Q_SND : Q_IO;
                default:        reply_d = Q_IO;           // ROM writes, the GP9001 region's other addresses
            endcase
        end else if (rsp_valid && rsp_ready) reply_d = Q_NONE;
    end

    // reply state register
    always_ff @(posedge clk) begin
        if (rst) reply <= Q_NONE;
        else reply <= reply_d;
    end

    // the switch or input byte an accepted I/O read returns, open bus otherwise
    always_ff @(posedge clk) begin
        if (rst) io_q <= OPEN;
        else if (accept) begin
            io_q <= OPEN;
            if (region == R_IO && !req_write) begin
                case (io_w)
                    IO_DSWA: io_q <= {8'hFF, dswa};
                    IO_DSWB: io_q <= {8'hFF, dswb};
                    IO_JMPR: io_q <= {8'hFF, jmpr};
                    IO_IN1:  io_q <= {8'hFF, in1};
                    IO_IN2:  io_q <= {8'hFF, in2};
                    IO_SYS:  io_q <= {8'hFF, sys};
                    default: io_q <= OPEN;
                endcase
            end
        end
    end

    // the sound chips' strobe
    always_comb begin
        snd_sel   = accept && is_snd;
        snd_write = req_write;
        snd_addr  = io_w[1:0];
        snd_wdata = req_data[7:0];
    end

    // the coin latch: counters and lockouts, the low byte of 0x70001E
    always_ff @(posedge clk) begin
        if (rst) coin_ctrl <= 4'd0;
        else if (st_load) coin_ctrl <= st_in[3:0];
        else if (accept && req_write && region == R_IO && io_w == IO_COIN && req_lanes[0]) coin_ctrl <= req_data[3:0];
    end
    assign st_out[31:0] = {28'd0, coin_ctrl};

    // the raster port
    t2_rasterport rp (.clk(clk), .rst(rst_plat), .hs_n(hs_n), .vs_n(vs_n), .fblank_n(fblank_n), .sel(rp_sel),
        .rdata(rp_rdata), .hold(hold), .st_load(st_load), .st_in(st_in[63:32]), .st_out(st_out[63:32]));

    // the text layer
    t2_text_tp024 text (.clk(clk), .rst(rst), .cpu_en(tx_en), .cpu_write(req_write), .cpu_addr(req_addr),
        .cpu_data(req_data), .cpu_lanes(req_lanes), .cpu_rdata(tx_rdata), .st_own(tx_st_own), .st_access(tx_st_access),
        .st_write(tx_st_write), .st_addr(tx_st_addr), .st_wdata(tx_st_wdata), .st_rdata(tx_st_rdata), .pix_ce(pix_ce),
        .px(px), .py(py), .pvblank(pvblank), .pixel(tx_index), .fault(tx_fault));
endmodule

`default_nettype wire
