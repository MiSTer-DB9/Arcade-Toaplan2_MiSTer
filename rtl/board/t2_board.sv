// SPDX-License-Identifier: GPL-3.0-or-later
// The shared 68000 side: the 68000, its bus owner, the program fetch unit, the work RAM and the sound chips, with each board's I/O chosen by its registered flag.
`default_nettype none

module t2_board
    import t2_board_pkg::*;
(
    input  logic        clk,
    input  logic        rst_plat,           // platform reset: the raster port's counter
    input  logic        rst_board,          // board reset
    input  board_t      board_id,           // the loader's board id, taken while the board is in reset
    input  logic [7:0]  variant,            // the loader's variant byte, taken with the board id
    input  logic        inval,              // platform reset or a ROM download: the program cache is cleared
    // the loader's sound-region bytes (image 0x380000-0x3FFFFF), one strobe a byte; the Z80's program is 0x380000-0x387FFF
    input  logic        ld_snd_wr,
    input  logic [18:0] ld_snd_addr,
    input  logic [7:0]  ld_snd_data,
    output logic        cpu_run,            // the 68000 runs (not in reset, the cache sweep done)
    output logic        cpu10,              // the board's 68000 runs at 10 MHz: the top selects its phases by it
    input  logic        phi1_en,            // the 68000's phases (t2_clocken, 16 or 10 MHz by cpu10)
    input  logic        phi2_en,
    input  logic        phase_next,         // a phase next clock (t2_clocken)
    input  logic        vint,               // the GP9001's interrupt
    input  logic        hs_n,               // the GP9001 block's syncs and blank, for the raster port and TP-033's counter
    input  logic        vs_n,
    input  logic        fblank_n,
    // the GP9001 block's pixel-rate raster, for the text layer, and its index for the palette's mux
    input  logic        pix_ce,
    input  logic [8:0]  px,
    input  logic [7:0]  py,
    input  logic        pvblank,
    output logic [10:0] tx_index,
    // GP9001 CPU port
    output logic        gp_req_valid,
    output logic        gp_req_write,
    input  logic        gp_req_ready,
    output logic [23:0] gp_req_addr,
    output logic [15:0] gp_req_data,
    output logic [1:0]  gp_req_lanes,
    input  logic        gp_rsp_valid,
    output logic        gp_rsp_ready,
    input  logic [15:0] gp_rsp_data,
    // SDRAM slot 0 (toaplan_sdram with FETCH_DIRECT)
    output logic        s0_rd,
    output logic [17:0] s0_addr,
    input  logic        s0_dst,
    input  logic        s0_busy,
    input  logic [15:0] s0_rdata,
    // palette CPU port (t2_palette)
    output logic        pal_sel,
    output logic        pal_rw,
    output logic        pal_lds,
    output logic [10:0] pal_addr,
    output logic [15:0] pal_wdata,
    input  logic [15:0] pal_rdata,
    // switches, and the players' controls (t2_controls)
    input  logic [7:0]  dswa,
    input  logic [7:0]  dswb,
    input  logic [7:0]  jmpr,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [7:0]  jmpr_hi,            // the DIP word's JMPR bits 15-8 (TP-033's 16-bit port; bits 13-10 read)
    /* verilator lint_on UNUSEDSIGNAL */
    input  player_t     p1,
    input  player_t     p2,
    input  player_t     p3,                 // players 3 and 4 (TP-033)
    input  player_t     p4,
    input  logic [8:0]  spin1,              // players 1 and 2's spinners {toggle per update, signed delta} (TP-021)
    input  logic [8:0]  spin2,
    input  logic        service,
    input  logic        test,
    output logic [3:0]  coin_ctrl,
    // counters and state access: the selected board's I/O
    output logic [15:0] rom_miss,
    output logic [9:0]  repay_owed,         // phases the 68000 is owed, and the most it was owed
    output logic [9:0]  repay_max,
    output logic [15:0] repay_n,            // repay phases given
    input  logic        st_load,
    input  logic [63:0] st_in,
    output logic [63:0] st_out,
    // state access to the text RAMs: whole words while tx_st_own
    input  logic        tx_st_own,
    input  logic        tx_st_access,
    input  logic        tx_st_write,
    input  logic [23:0] tx_st_addr,
    input  logic [15:0] tx_st_wdata,
    output logic [15:0] tx_st_rdata,
    // the sound chips' enables, the SDRAM's M6295 lane, the audio and the recorder's sound taps
    input  logic        fm_ce,
    input  logic        fm_svc,             // fm_ce without the halt's mask: the YM2151's service phiM
    input  logic        oki_ce,
    input  logic        oki33_ce,           // TP-033's M6295 clock (t2_clocken)
    input  logic        mcu_ce,             // TP-020's MCU state enable, 5 MHz (t2_clocken)
    input  logic        snd_freeze,
    input  logic [1:0]  fm_vol,             // the OSD's volumes (t2_audio); 0 the board's level
    input  logic [1:0]  ad_vol,
    output logic [18:0] oki_addr,           // A18: TP-033's bank latch
    input  logic [7:0]  oki_data,
    input  logic        oki_ok,
    output logic signed [15:0] mono,
    output logic        mono_upd,
    output logic        snd_ev,
    output logic [3:0]  snd_ev_chip,
    output logic        snd_ev_a0,
    output logic [7:0]  snd_ev_d,
    output logic        bank_ev,            // TP-033's bank latch written: one clock at its accept, with the written byte
    output logic [7:0]  bank_ev_d,
    output logic [15:0] oki_late,
    // the recorder's taps (debug build; the release leaves them open), t2_probe_pkg::tp024_taps_t's layout:
    // {bus probe (66), {phi1, phi2, dtack_late}, iack, M6295 sample point, YM2151 sample point}
    output logic [71:0] probe,
    // the recorder's Z80 taps (debug build; the release leaves them open), t2_probe_pkg::z80_probe_t's layout
    output logic [39:0] z80_probe,
    // the recorder's MCU taps (debug build; the release leaves them open), t2_probe_pkg::mcu_probe_t's layout
    output logic [8:0]  mcu_probe,
    // save states: the board halt's holds and the 68000's park (t2_halt; B14 in the bus owner)
    input  logic        hold68,             // the 68000's group: the counters, the spinners, the chips on TP-024 / TP-033
    input  logic        hold_isl,           // the sound island on TP-025 / TP-020 / TP-021: its chips and the audio chain
    input  logic        svc_en,             // the 68000 on service phases (B14 switches itself at the decision)
    input  logic        arm_nmi,            // arm the private NMI (state_start)
    input  logic        cpu_resume,         // the private exit (one clock)
    output logic        cpu_decided,        // the level-7 decision with the bus idle (one clock)
    output logic        cpu_parked,         // the engine holds the 68000 parked
    output logic        cpu_aligned,        // after a resume: the restored instruction's start
    input  logic        z_canon,            // the sound CPU's canonical hold
    input  logic        plant_canon,        // debug plant 26: no new canonical arm (0 in the release)
    input  logic        fo_ss,              // debug force-off: no YM2151 load step or state write (0 in the release)
    input  logic        plant_rp_to,        // debug plant 25: the YM2151 replay's done withheld (0 in the release)
    output logic        fm_ss_ready,        // the YM2151's +16 / +17 may be accessed
    output logic        fm_fault,           // the YM2151's load step failed (one clock)
    output logic        z_canon_ready,
    output logic        z_canon_fault,      // the canonical hold timed out, or a restore failed
    input  logic        ym_halt,            // the YM3812's M2 halt
    output logic        ym_frozen,
    output logic        mem_idle,           // no SDRAM fill in flight for the program cache
    // the score module's 68000 hold and its work-RAM port (HS), muxed with the transport's work-RAM adapter
    input  logic        hs_hold_req,
    output logic        hs_held,
    input  logic        svc_ram_req,
    input  logic        svc_ram_write,
    input  logic        svc_ram_owns,
    input  logic [14:0] svc_ram_addr,
    input  logic [15:0] svc_ram_data,
    input  logic [1:0]  svc_ram_lanes,
    output logic        svc_ram_ready,
    output logic        svc_ram_done,
    output logic [15:0] svc_ram_q,
    output logic        svc_cpu_wr,         // the 68000's work-RAM writes, for the score module's per-line test
    output logic [14:0] svc_cpu_addr,
    output logic [1:0]  svc_cpu_lanes,
    // the state transport's adapter bus (t2_state_xport) and this board's answer lanes
    input  logic        ss_go,
    input  logic        ss_rd,
    input  logic        ss_write,
    input  logic [7:0]  ss_dev,
    input  logic [15:0] ss_word,
    input  logic [31:0] ss_wdata,
    output logic [15:0]       ss_ack,
    output logic [15:0][31:0] ss_rdata,
    output logic [15:0]       ss_step
);
    // ---- the board, taken while it is in reset ----
    board_flags_t flags;                     // (a) the one-hot board flags
    board_t       board_q;                   // (a) the board id, for the bus owner's GP9001 select
    logic [7:0]   var_q;                     // (a) the variant byte
    logic         no_io;                     // (a) a board whose I/O is not built: its 68000 stays in reset
    logic         is24, is33, is25, is20, is21;
    always_ff @(posedge clk) begin
        if (rst_board) begin
            flags <= board_flags(board_id);
            board_q <= board_id;
            var_q <= variant;
            no_io <= board_flags(board_id) == '0;
        end
    end
    assign is24 = flags.is24;
    assign is33 = flags.is33;
    assign is25 = flags.is25;
    assign is20 = flags.is20;
    assign is21 = flags.is21;
    assign cpu10 = is25 || is20 || is21;

    logic cpu_rst, fbusy;
    assign cpu_rst = rst_board || fbusy || no_io;
    assign cpu_run = !cpu_rst;

    // the 68000's interrupt lines by board: TP-024 level 2 (/IPL1), TP-033, TP-025, TP-020 and TP-021 level 4 (/IPL2)
    logic [2:0] ipl_n;
    always_comb begin
        ipl_n = 3'b111;
        if (is24) ipl_n = {1'b1, !vint, 1'b1};
        if (is33) ipl_n = {!vint, 1'b1, 1'b1};
        if (is25) ipl_n = {!vint, 1'b1, 1'b1};
        if (is20) ipl_n = {!vint, 1'b1, 1'b1};
        if (is21) ipl_n = {!vint, 1'b1, 1'b1};
    end

    // ---- the 68000 and its bus owner ----
    logic        req_write, mem_req_valid, mem_req_ready, mem_rsp_valid, mem_rsp_ready, mem_rsp_late;
    logic        addr_valid, bus_write, rw_n, as_n, lds_n, rom_ready, rom_hold, iack;
    logic [65:0] bus_probe;
    logic [2:0]  bus_ph;
    logic        oki_smp, fm_smp;
    logic [23:0] req_addr;
    logic [15:0] req_data, mem_rsp_data, wdata, rom_data;
    logic [1:0]  req_lanes;
    logic [23:1] eab;
    logic        prst;                           // the bus owner's peripheral reset: the RESET instruction or cpu_rst
    /* verilator lint_off UNUSEDSIGNAL */
    logic        paused, uds_n;                  // pause and /UDS reach nothing on these boards
    logic        rom_rd;                         // the fetch unit's ROM read strobe: nothing reads it
    /* verilator lint_on UNUSEDSIGNAL */
    logic [31:0] pf_st, rp_st, pf_in, rp_in;     // the fetch unit's and repay's state words
    logic        pf_ld, rp_ld;
    logic [3:0]  cpu_idx;                        // the 68000 image's slot port (t2_ss_cpu)
    logic        cpu_cap, cpu_rv, cpu_cv, cpu_rr;
    logic [63:0] cpu_rw, cpu_cw;
    /* verilator lint_off PINCONNECTEMPTY */
    toaplan_main_bus bus (.clk(clk), .rst(cpu_rst), .pause_request(1'b0), .paused(paused), .board_id(board_q),
        .phi1_en(phi1_en), .phi2_en(phi2_en), .phase_next(phase_next), .ipl_n(ipl_n), .iack(iack),
        .peripheral_reset(prst), .repay_owed(repay_owed), .repay_max(repay_max), .repay_n(repay_n),
        .repay_st_load(rp_ld), .repay_st_in(rp_in), .repay_st_out(rp_st),
        .req_write(req_write), .req_addr(req_addr), .req_data(req_data), .req_lanes(req_lanes),
        .gp_req_valid(gp_req_valid), .gp_req_ready(gp_req_ready), .gp_rsp_valid(gp_rsp_valid),
        .gp_rsp_ready(gp_rsp_ready), .gp_rsp_data(gp_rsp_data), .mem_req_valid(mem_req_valid),
        .mem_req_ready(mem_req_ready), .mem_rsp_valid(mem_rsp_valid), .mem_rsp_ready(mem_rsp_ready),
        .mem_rsp_data(mem_rsp_data), .mem_rsp_late(mem_rsp_late), .cpu_bus_start(), .cpu_addr_valid(addr_valid),
        .cpu_bus_write(bus_write),
        .cpu_rw_n(rw_n), .cpu_as_n(as_n), .cpu_uds_n(uds_n), .cpu_lds_n(lds_n), .cpu_eab(eab), .cpu_wdata(wdata),
        .rom_ready(rom_ready), .rom_hold(rom_hold), .rom_data(rom_data), .state_start(arm_nmi),
        .state_resume(cpu_resume), .state_held(cpu_parked), .state_busy(), .state_fault(), .state_index(cpu_idx),
        .capture_request(cpu_cap), .restore_valid(cpu_rv), .restore_word(cpu_rw), .capture_valid(cpu_cv),
        .restore_ready(cpu_rr), .capture_word(cpu_cw), .svc_en(svc_en), .state_decided(cpu_decided),
        .state_aligned(cpu_aligned), .hs_hold_req(hs_hold_req), .hs_held(hs_held), .probe(bus_probe),
        .probe_ph(bus_ph));
    /* verilator lint_on PINCONNECTEMPTY */
    assign {gp_req_write, gp_req_addr, gp_req_data, gp_req_lanes} = {req_write, req_addr, req_data, req_lanes};

    // ---- the program ROM through the fetch unit, over the board's ROM range; its contents to the state transport ----
    logic        pf_idle, pc_en, pc_we;
    logic [11:0] pc_addr;
    logic [15:0] pc_wd, pc_q;
    t2_prog_fetch fetch (.clk(clk), .rst(rst_board), .inval(inval), .busy(fbusy), .addr_valid(addr_valid), .eab(eab),
        .board(board_q),
        .rw_n(!bus_write), .rom_rd(rom_rd), .rom_ready(rom_ready), .rom_data(rom_data), .rom_hold(rom_hold),
        .s0_rd(s0_rd), .s0_addr(s0_addr), .s0_dst(s0_dst), .s0_busy(s0_busy), .s0_rdata(s0_rdata), .n_miss(rom_miss),
        .st_load(pf_ld), .st_in(pf_in), .st_out(pf_st), .idle(pf_idle), .cs_en(pc_en), .cs_we(pc_we), .cs_addr(pc_addr),
        .cs_wdata(pc_wd), .cs_q(pc_q));
    assign mem_idle = pf_idle && oc_idle;

    // ---- TP-024's I/O: its map, the raster port and the text layer ----
    logic        io24_req_ready, io24_rsp_valid, io24_work_en, io24_pal_sel, io24_snd_sel, io24_snd_write;
    logic [15:0] io24_rsp_data;
    logic [10:0] io24_tx_index;
    logic [1:0]  io24_snd_addr;
    logic [7:0]  io24_snd_wdata;
    logic [63:0] io24_st;
    /* verilator lint_off UNUSEDSIGNAL */
    // read by the board benches (sound CRC, M6295 read check, text fault); the chips decode the 68000's pins
    logic        tx_fault, snd_sel, snd_write;
    logic [7:0]  snd_wdata;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [1:0]  snd_addr;
    logic [7:0]  snd_rdata;
    logic [15:0] work_q;
    logic [7:0]  in1, in2, sys;
    logic        io_ld, b_ld;                    // the board I/O word's load: the adapter's or the port's
    logic [63:0] io_in, b_in;
    assign b_ld = st_load || io_ld;
    assign b_in = st_in | io_in;
    // the text RAMs' state access: the adapter while it runs, else the port
    logic        tx_own, tx_acc, tx_wr, ta_own, ta_en, ta_we;
    logic [23:0] tx_a;
    logic [15:0] tx_wd, ta_wd, tx_q;
    logic [15:0] ta_a;
    assign {tx_own, tx_acc, tx_wr, tx_a, tx_wd} = ta_own ?
        {1'b1, ta_en, ta_we, ta_a < 16'd8192 ? {10'b0100000000, ta_a[12:0], 1'b0} : {8'h50, 15'(ta_a - 16'd8192), 1'b0}, ta_wd} :
        {tx_st_own, tx_st_access, tx_st_write, tx_st_addr, tx_st_wdata};
    assign tx_st_rdata = tx_q;
    assign {sys, in2, in1} = tp024_inputs(p1, p2, service, test);
    t2_tp024_io io24 (.clk(clk), .rst_plat(rst_plat), .rst(cpu_rst), .req_valid(mem_req_valid && is24),
        .req_write(req_write), .req_ready(io24_req_ready), .req_addr(req_addr), .req_data(req_data),
        .req_lanes(req_lanes), .rsp_valid(io24_rsp_valid), .rsp_ready(mem_rsp_ready), .rsp_data(io24_rsp_data),
        .as_n(as_n), .eab_hi(eab[23:20]), .work_en(io24_work_en), .work_rdata(work_q), .pal_sel(io24_pal_sel),
        .pal_rdata(pal_rdata), .snd_sel(io24_snd_sel), .snd_write(io24_snd_write), .snd_addr(io24_snd_addr),
        .snd_wdata(io24_snd_wdata), .snd_rdata(snd_rdata), .dswa(dswa), .dswb(dswb), .jmpr(jmpr), .in1(in1),
        .in2(in2), .sys(sys), .coin_ctrl(coin_ctrl), .hs_n(hs_n), .vs_n(vs_n), .fblank_n(fblank_n), .pix_ce(pix_ce),
        .px(px), .py(py), .pvblank(pvblank), .tx_index(io24_tx_index), .tx_fault(tx_fault), .hold(hold68),
        .st_load(b_ld), .st_in(b_in), .st_out(io24_st), .tx_st_own(tx_own), .tx_st_access(tx_acc),
        .tx_st_write(tx_wr), .tx_st_addr(tx_a), .tx_st_wdata(tx_wd), .tx_st_rdata(tx_q));

    // ---- TP-033's I/O: its map, the I/O words and the bank and coin latches ----
    logic        io33_req_ready, io33_rsp_valid, io33_work_en, io33_pal_sel, io33_snd_sel, io33_snd_write;
    logic [15:0] io33_rsp_data;
    logic [1:0]  io33_snd_addr;
    logic [7:0]  io33_snd_wdata;
    logic        oki_bank;                   // TP-033's M6295 bank latch (A18), to the sound section
    /* verilator lint_off UNUSEDSIGNAL */
    logic [63:0] io33_st;                    // bits 63-32 are t2_tp033_io's room for the counter, filled here
    logic [4:0]  coin33;                     // TP-033's coin latch: counters and lockouts, no pin on MiSTer
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0]  in1_33, in2_33, in3_33, in4_33, sys_33;
    assign {sys_33, in4_33, in3_33, in2_33, in1_33} = tp033_inputs(p1, p2, p3, p4, service, test);

    // the 0x700000 counter: the select from the pins under TP-033's flag; the count runs from the syncs on every board
    logic        vc_sel;
    logic [15:0] sb2_vc_word;                // {bit 15, bit 14, JMPR bits 13-10, count}
    logic [31:0] vc_st;
    assign vc_sel = is33 && !as_n && eab[23:20] == 4'h7 && eab[5:2] == 4'h0;
    t2_sb2_vcount vcount (.clk(clk), .rst(rst_plat), .hs_n(hs_n), .vs_n(vs_n), .sel(vc_sel), .jmpr(jmpr_hi[5:2]),
        .rdata(sb2_vc_word), .hold(hold68), .st_load(b_ld), .st_in(b_in[63:32]), .st_out(vc_st));
    t2_tp033_io io33 (.clk(clk), .rst(cpu_rst), .req_valid(mem_req_valid && is33), .req_write(req_write),
        .req_ready(io33_req_ready), .req_addr(req_addr), .req_data(req_data), .req_lanes(req_lanes),
        .rsp_valid(io33_rsp_valid), .rsp_ready(mem_rsp_ready), .rsp_data(io33_rsp_data), .as_n(as_n),
        .eab_hi(eab[23:20]), .work_en(io33_work_en), .work_rdata(work_q), .pal_sel(io33_pal_sel),
        .pal_rdata(pal_rdata), .snd_sel(io33_snd_sel), .snd_write(io33_snd_write), .snd_addr(io33_snd_addr),
        .snd_wdata(io33_snd_wdata), .snd_rdata(snd_rdata), .dswa(dswa), .dswb(dswb), .in1(in1_33), .in2(in2_33),
        .in3(in3_33), .in4(in4_33), .sys(sys_33), .vc_word(sb2_vc_word), .oki_bank(oki_bank), .coin_ctrl(coin33),
        .bank_ev(bank_ev), .bank_d(bank_ev_d), .st_load(b_ld), .st_in(b_in), .st_out(io33_st));

    // ---- TP-025's I/O: its map, the shared-RAM window, the I/O words and the coin latch ----
    logic        io25_req_ready, io25_rsp_valid, io25_rsp_late, io25_work_en, io25_pal_sel;
    logic [15:0] io25_rsp_data;
    logic [63:0] io25_st;
    logic        io25_sh_req, io25_sh_write, io25_sh_reread;
    logic [10:0] io25_sh_addr;
    logic [7:0]  io25_sh_wdata;
    logic        sh_req, sh_write, sh_reread, sh_done;
    logic [10:0] sh_addr;
    logic [7:0]  sh_wdata, sh_q;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0]  coin25;                     // TP-025's coin latch: counters and lockouts, no pin on MiSTer
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0]  in1_25, in2_25, sys_25;
    assign {sys_25, in2_25, in1_25} = tp025_inputs(p1, p2, service, test);
    t2_tp025_io io25 (.clk(clk), .rst(cpu_rst), .req_valid(mem_req_valid && is25), .req_write(req_write),
        .req_ready(io25_req_ready), .req_addr(req_addr), .req_data(req_data), .req_lanes(req_lanes),
        .rsp_valid(io25_rsp_valid), .rsp_ready(mem_rsp_ready), .rsp_data(io25_rsp_data), .rsp_late(io25_rsp_late),
        .as_n(as_n), .eab_hi(eab[23:12]), .work_en(io25_work_en), .work_rdata(work_q), .pal_sel(io25_pal_sel),
        .pal_rdata(pal_rdata), .sh_req(io25_sh_req), .sh_write(io25_sh_write), .sh_addr(io25_sh_addr),
        .sh_wdata(io25_sh_wdata), .sh_reread(io25_sh_reread), .sh_q(sh_q), .sh_done(sh_done),
        .dswa(dswa), .dswb(dswb), .jmpr(jmpr), .in1(in1_25),
        .in2(in2_25), .sys(sys_25), .coin_ctrl(coin25), .st_load(b_ld), .st_in(b_in), .st_out(io25_st));

    // ---- TP-021's I/O: its map, the shared-RAM window, the spinner counters, the jumpers and the coin latch ----
    logic        io21_req_ready, io21_rsp_valid, io21_rsp_late, io21_work_en, io21_pal_sel;
    logic [15:0] io21_rsp_data;
    logic [63:0] io21_st;
    logic        io21_sh_req, io21_sh_write, io21_sh_reread;
    logic [10:0] io21_sh_addr;
    logic [7:0]  io21_sh_wdata;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0]  coin21;                     // TP-021's coin latch: counters and lockouts, no pin on MiSTer
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0]  in1_21, in2_21, sys_21;     // TP-021's input bytes: the MCU's reads at 80008, 8000A, 8000C/D
    assign {sys_21, in2_21, in1_21} = tp021_inputs(p1, p2, service, test, var_q != V_GHOX_JOY);
    t2_tp021_io io21 (.clk(clk), .rst(cpu_rst), .req_valid(mem_req_valid && is21), .req_write(req_write),
        .req_ready(io21_req_ready), .req_addr(req_addr), .req_data(req_data), .req_lanes(req_lanes),
        .rsp_valid(io21_rsp_valid), .rsp_ready(mem_rsp_ready), .rsp_data(io21_rsp_data), .rsp_late(io21_rsp_late),
        .as_n(as_n), .eab_hi(eab[23:12]), .work_en(io21_work_en), .work_rdata(work_q), .pal_sel(io21_pal_sel),
        .pal_rdata(pal_rdata), .sh_req(io21_sh_req), .sh_write(io21_sh_write), .sh_addr(io21_sh_addr),
        .sh_wdata(io21_sh_wdata), .sh_reread(io21_sh_reread), .sh_q(sh_q), .sh_done(sh_done), .jmpr(jmpr[3:0]),
        .spin1(spin1), .spin2(spin2), .coin_ctrl(coin21), .hold(hold68), .st_load(b_ld), .st_in(b_in),
        .st_out(io21_st));

    // the shared RAM: the 68000 by TP-025's or TP-021's I/O and the Z80 or MCU; the state port idle until save states
    assign sh_req    = is25 && io25_sh_req || is21 && io21_sh_req;
    assign sh_reread = is25 && io25_sh_reread || is21 && io21_sh_reread;
    assign {sh_write, sh_addr, sh_wdata} = is21 ? {io21_sh_write, io21_sh_addr, io21_sh_wdata} :
                                                  {io25_sh_write, io25_sh_addr, io25_sh_wdata};
    logic        zs_req, zs_write, zs_rd;
    logic [10:0] zs_addr;
    logic [7:0]  zs_wdata, zs_q;
    logic        mcu_sh_req, mcu_sh_write, mcu_sh_rd;     // TP-021's MCU on the B port, from its decode below
    logic [10:0] mcu_sh_addr;
    logic [7:0]  mcu_sh_wdata;
    logic        sha_en, sha_we;                         // the shared RAM's state access (t2_ss_ram)
    logic [10:0] sha_a;
    logic [7:0]  sha_wd, sha_q;
    // b_done open: neither sound CPU has a WAIT from the RAM; each latches its read at its own state
    /* verilator lint_off PINCONNECTEMPTY */
    t2_shram shram (.clk(clk), .rst(cpu_rst), .b_mcu(is21), .a_req(sh_req), .a_write(sh_write), .a_addr(sh_addr),
        .a_wdata(sh_wdata), .a_reread(sh_reread), .a_q(sh_q), .a_done(sh_done), .b_ce(fm_ce),
        .b_rd(is21 ? mcu_sh_rd : zs_rd), .b_req(is21 ? mcu_sh_req : zs_req), .b_write(is21 ? mcu_sh_write : zs_write),
        .b_addr(is21 ? mcu_sh_addr : zs_addr), .b_wdata(is21 ? mcu_sh_wdata : zs_wdata), .b_q(zs_q), .b_done(),
        .st_en(sha_en), .st_we(sha_we), .st_addr(sha_a), .st_wdata(sha_wd), .st_q(sha_q), .st_done());
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- TP-020's I/O: its map, the I/O words, the coin latch and the sound command latch ----
    logic        io20_req_ready, io20_rsp_valid, io20_work_en, io20_pal_sel;
    logic [15:0] io20_rsp_data;
    logic [63:0] io20_st;
    logic        mcu_take;                   // the MCU's read of the command latch: one clock at its decode
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0]  coin20;                     // TP-020's coin latch: counters and lockouts, no pin on MiSTer
    /* verilator lint_on UNUSEDSIGNAL */
    logic [7:0]  mcu_cmd, mcu_pa;            // the command latch and port A's input pins, read by the MCU section
    logic [7:0]  in1_20, in2_20, sys_20;
    assign {sys_20, in2_20, in1_20} = tp020_inputs(p1, p2, service, test);
    t2_tp020_io io20 (.clk(clk), .rst(cpu_rst), .req_valid(mem_req_valid && is20), .req_write(req_write),
        .req_ready(io20_req_ready), .req_addr(req_addr), .req_data(req_data), .req_lanes(req_lanes),
        .rsp_valid(io20_rsp_valid), .rsp_ready(mem_rsp_ready), .rsp_data(io20_rsp_data), .as_n(as_n),
        .eab_hi(eab[23:12]), .work_en(io20_work_en), .work_rdata(work_q), .pal_sel(io20_pal_sel),
        .pal_rdata(pal_rdata), .dswa(dswa), .dswb(dswb), .jmpr(jmpr), .in1(in1_20), .in2(in2_20), .sys(sys_20),
        .coin_ctrl(coin20), .mcu_take(mcu_take), .mcu_cmd(mcu_cmd), .mcu_pa(mcu_pa), .st_load(b_ld),
        .st_in(b_in), .st_out(io20_st));

    // ---- the bus owner's reply and the board-timed selects: the selected board's I/O (one-hot) ----
    assign mem_req_ready = is24 && io24_req_ready || is33 && io33_req_ready || is25 && io25_req_ready ||
                           is20 && io20_req_ready || is21 && io21_req_ready;
    assign mem_rsp_valid = is24 && io24_rsp_valid || is33 && io33_rsp_valid || is25 && io25_rsp_valid ||
                           is20 && io20_rsp_valid || is21 && io21_rsp_valid;
    assign mem_rsp_data  = {16{is24}} & io24_rsp_data | {16{is33}} & io33_rsp_data | {16{is25}} & io25_rsp_data |
                           {16{is20}} & io20_rsp_data | {16{is21}} & io21_rsp_data;
    assign mem_rsp_late  = is25 && io25_rsp_late || is21 && io21_rsp_late;
    assign pal_sel       = is24 && io24_pal_sel || is33 && io33_pal_sel || is25 && io25_pal_sel ||
                           is20 && io20_pal_sel || is21 && io21_pal_sel;
    assign tx_index      = {11{is24}} & io24_tx_index;
    assign {pal_rw, pal_lds, pal_addr, pal_wdata} = {rw_n, !lds_n, eab[11:1], wdata};
    assign {snd_sel, snd_write, snd_addr, snd_wdata} =
        is33 ? {io33_snd_sel, io33_snd_write, io33_snd_addr, io33_snd_wdata}
             : {io24_snd_sel, io24_snd_write, io24_snd_addr, io24_snd_wdata};
    assign st_out        = is33 ? {vc_st, io33_st[31:0]} : is20 ? io20_st : is21 ? io21_st : is25 ? io25_st : io24_st;

    // ---- work RAM: 64 KB at 0x100000, mirrored; TP-025's, TP-020's and TP-021's 16 KB at 0x080000 (each I/O's decode) ----
    logic        work_en, work_ram_en;
    logic [14:0] work_a;
    assign work_en = is24 && io24_work_en || is33 && io33_work_en;
    assign work_ram_en = work_en || is25 && io25_work_en || is20 && io20_work_en || is21 && io21_work_en;
    assign work_a = (is25 || is20 || is21) ? {2'b00, req_addr[13:1]} : req_addr[15:1];
    // the service port: the transport's adapter while it runs, else the score module's
    logic        wa_own, wa_en, wa_we, wr_req, wr_we, wr_owns, wr_ready, wr_done;
    logic [14:0] wa_a, wr_a;
    logic [15:0] wa_wd, wr_wd, wr_q;
    logic [1:0]  wr_ln;
    assign {wr_req, wr_we, wr_owns, wr_a, wr_wd, wr_ln} = wa_own ? {wa_en, wa_we, 1'b1, wa_a, wa_wd, wa_en ? 2'b11 : 2'b00} :
        {svc_ram_req, svc_ram_write, svc_ram_owns, svc_ram_addr, svc_ram_data, svc_ram_lanes};
    /* verilator lint_off PINCONNECTEMPTY */
    toaplan_work_ram work_ram (
        .clk(clk), .rst(cpu_rst), .cpu_en(work_ram_en), .cpu_write(req_write),
        .cpu_addr(work_a), .cpu_data(req_data), .cpu_lanes(req_lanes), .cpu_q(work_q),
        .service_req(wr_req), .service_write(wr_we), .service_owns(wr_owns), .service_addr(wr_a), .service_data(wr_wd),
        .service_lanes(wr_ln), .service_ready(wr_ready), .service_done(wr_done), .service_q(wr_q)
    );
    assign {svc_ram_ready, svc_ram_done, svc_ram_q} = wa_own ? {1'b0, 1'b0, 16'd0} : {wr_ready, wr_done, wr_q};
    assign {svc_cpu_wr, svc_cpu_addr, svc_cpu_lanes} = {work_ram_en && req_write, work_a, req_lanes};
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- the RESET instruction's pulse, on a board whose sound chips it resets ----
    logic rz_q;                              // (a) the RESET instruction's pulse to the sound chips
    always_ff @(posedge clk) rz_q <= prst && !cpu_rst && (is24 && RZ24 || is33 && RZ33 || is25 && RZ25 || is20 && RZ20 ||
                                                          is21 && RZ21);

    // ---- the 68000's sound chips, on its pins; their state ports idle until save states ----
    logic signed [15:0] aud_fm_r, aud_fm_l;                             // the chips' samples to the audio chain
    logic signed [13:0] aud_oki;
    logic               aud_fm_ls, aud_oki_smp;
    logic               s68_ev, s68_ev_a0;
    logic [3:0]         s68_ev_chip;
    logic [7:0]         s68_ev_d;
    logic [15:0]        s68_late;
    logic               m21_ym_cs_n, m21_ym_rd_n, m21_ym_wr_n, m21_ym_a0;   // TP-021's YM2151 host strobes (decoded below)
    logic [7:0]         m21_ym_din, m21_ym_q;
    logic               fm_irq_n;                                       // the YM2151's /IRQ: TP-021's recorder tick
    logic               au_rd, au_wr, s68_ack, aud_ack, s68_step;         // the sound group's auto_ss bus (t2_ss_auto)
    logic [31:0]        au_wd, s68_q, aud_q;
    logic               oc_idle, oc_en, oc_we;                            // the M6295 cache's state (t2_ss_ram)
    logic [6:0]         oc_a;
    logic [31:0]        oc_wd, oc_q;
    logic [7:0]         au_dev;
    logic [15:0]        au_idx;
    /* verilator lint_off PINCONNECTEMPTY */
    t2_sound_68k #(.OKI33_SS(OKI33_SS)) sound (.clk(clk), .rst(rst_board), .rz(rz_q), .is24(is24), .is33(is33), .is21(is21),
        .freeze(snd_freeze || (is21 ? hold_isl : hold68)), .fm_ce(fm_ce), .svc_fm_ce(fm_svc), .fo_ss(fo_ss),
        .plant_rp_to(plant_rp_to), .fm_replay_start(1'b0), .fm_replay_done(), .fm_replay_fault(fm_fault),
        .fm_ss_ready(fm_ss_ready), .oki_ce(oki_ce), .oki33_ce(oki33_ce), .as_n(as_n), .rw_n(rw_n), .lds_n(lds_n),
        .eab(eab), .wdata(wdata[7:0]), .snd_addr(snd_addr), .snd_rdata(snd_rdata), .m_cs_n(m21_ym_cs_n),
        .m_rd_n(m21_ym_rd_n), .m_wr_n(m21_ym_wr_n), .m_a0(m21_ym_a0), .m_din(m21_ym_din), .m_q(m21_ym_q), .fm_irq_n(fm_irq_n),
        .oki_bank(oki_bank),
        .oki_addr(oki_addr), .oki_data(oki_data), .oki_ok(oki_ok), .aud_fm_r(aud_fm_r), .aud_fm_l(aud_fm_l),
        .aud_fm_ls(aud_fm_ls), .aud_oki(aud_oki), .aud_oki_smp(aud_oki_smp),
        .snd_ev(s68_ev), .snd_ev_chip(s68_ev_chip), .snd_ev_a0(s68_ev_a0), .snd_ev_d(s68_ev_d),
        .oki_late(s68_late), .oki_smp(oki_smp), .fm_smp(fm_smp), .auto_ss_rd(au_rd), .auto_ss_wr(au_wr),
        .auto_ss_data_in(au_wd), .auto_ss_device_idx(au_dev), .auto_ss_state_idx(au_idx), .auto_ss_base_device_idx(8'd0),
        .auto_ss_data_out(s68_q), .auto_ss_ack(s68_ack), .auto_ss_step(s68_step), .cache_st_load(1'b0), .cache_st_in(32'd0), .cache_st_out(),
        .cache_idle(oc_idle), .cache_cs_en(oc_en), .cache_cs_we(oc_we), .cache_cs_addr(oc_a), .cache_cs_wdata(oc_wd),
        .cache_cs_q(oc_q));
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- TP-025's Z80 sound section: the Z80 and its program ROM and the YM3812 ----
    logic               z80_ev, z80_ev_a0;
    logic [3:0]         z80_ev_chip;
    logic [7:0]         z80_ev_d;
    logic [15:0]        z80_late;
    logic [1:0]         z80_smp;                 // its sample points, in the recorder's two sample-point bits

    // the sound CPU's program ROM, written by every download: the Z80's 32 KB, or the MCU's PROM in its low 16 KB
    logic [14:0] zr_a, z80_rom_a;
    logic [13:0] mcu_rom_a;
    logic [7:0]  zr_q;
    assign zr_a = (is20 || is21) ? {1'b0, mcu_rom_a} : z80_rom_a;
    t2_snd_rom #(.AW(15)) snd_rom (.clk(clk), .we(ld_snd_wr && ld_snd_addr[18:15] == 4'd0), .wa(ld_snd_addr[14:0]),
        .wd(ld_snd_data), .ra(zr_a), .q(zr_q));

    // the sound CPU, one T80: TP-025's Z80, or TP-020's MCU core run by the MCU wrapper; held in reset on other boards
    logic        ym_cs_n, ym_rd_n, ym_wr_n, ym_a0, ym_irq_n;
    logic [7:0]  ym_din, ym_dout;
    logic        z80_ym_cs_n, z80_ym_rd_n, z80_ym_wr_n, z80_ym_a0;
    logic [7:0]  z80_ym_din;
    logic        mcu_cen, mcu_wait_n, mcu_int_n, mcu_mce;
    logic [7:0]  mcu_di, mcu_do;
    logic [15:0] mcu_a;
    logic        mcu_rd_n, mcu_wr_n, mcu_mreq_n, mcu_iorq_n, mcu_m1_n;
    // its state access: the canonical hold, the image capture and restore on service enables (t2_ss_t80)
    logic         z_svc, z_rs, z_rdone, z_fault, z_hold_base;
    logic [255:0] z_rimg, z_cimg;
    assign z_canon_fault = z_fault;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0]  zw_st;                    // t2_snd_z80's word rebuilds within two clocks: not saved
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_off PINCONNECTEMPTY */
    t2_snd_z80 snd_z80 (.clk(clk), .rst(cpu_rst || rz_q || !(is25 || is20 || is21)), .cen(fm_ce),
        .int_n((is20 || is21) ? mcu_int_n : ym_irq_n), .z180(is20 || is21), .mcu_cen(mcu_cen),
        .svc_cen(z_svc), .plant_canon(plant_canon), .z_hold_base(z_hold_base),
        .mcu_wait_n(mcu_wait_n), .mcu_di(mcu_di),
        .z_mce(mcu_mce), .bus_a(mcu_a), .bus_do(mcu_do), .bus_rd_n(mcu_rd_n), .bus_wr_n(mcu_wr_n),
        .bus_mreq_n(mcu_mreq_n), .bus_iorq_n(mcu_iorq_n), .bus_m1_n(mcu_m1_n),
        .rom_a(z80_rom_a), .rom_q(zr_q), .sh_req(zs_req), .sh_write(zs_write), .sh_rd(zs_rd), .sh_addr(zs_addr),
        .sh_wdata(zs_wdata), .sh_q(zs_q), .ym_cs_n(z80_ym_cs_n), .ym_rd_n(z80_ym_rd_n), .ym_wr_n(z80_ym_wr_n),
        .ym_a0(z80_ym_a0), .ym_din(z80_ym_din), .ym_dout(ym_dout),
        .ym_ev(z80_ev), .z_hold(1'b0), .z_canon(z_canon), .z_restore(z_rs), .z_restore_state(z_rimg),
        .z_capture_state(z_cimg), .z_held(), .z_canon_ready(z_canon_ready), .z_restore_done(z_rdone),
        .z_restore_busy(), .z_canon_fault(z_fault), .st_load(1'b0), .st_in(32'd0), .st_out(zw_st), .probe(z80_probe));
    /* verilator lint_on PINCONNECTEMPTY */
    assign {z80_ev_chip, z80_ev_a0, z80_ev_d} = {4'd1, ym_a0, ym_din};    // YM3812 writes as chip 1 (plan 5.9)

    // ---- TP-020's MCU: the HD647180X wrapper around the T80 above (decode, images, RAM, ports, INT0, waits, refresh) ----
    logic [7:0]  mcu_xdo, mcu_xdi, mcu_xdi21;
    logic        mcu_xrd_n, mcu_xwr_n, mcu_xioe_n, mcu_xlir_n;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [19:0] mcu_xa;                     // the physical address: only A7-A0 leave the chip on TP-020
    logic        mcu_xme_n;                  // ME: no memory device on TP-020's MCU bus
    logic        mcu_xref, mcu_xcyc;         // refresh and external-cycle flags: the recorder's MCU fields (P6.7)
    logic [19:0] mcu_xpa;                    // the pins' address in mode 2: TP-021 decodes A19-A16 and A10-A0
    /* verilator lint_on UNUSEDSIGNAL */
    // its state access: the 128 images, 512 RAM bytes and the helper's 4 bytes in one byte index (t2_ss_ram)
    logic        ma_en, ma_we;
    logic [9:0]  ma_a, ma_st;
    logic [7:0]  ma_wd, ma_q;
    assign ma_st = ma_a < 10'd128 ? ma_a : ma_a < 10'd640 ? ma_a + 10'd384 : ma_a - 10'd512;   // images, RAM, the helper
    /* verilator lint_off PINCONNECTEMPTY */
    t2_hd647180 mcu (.clk(clk), .rst(cpu_rst || rz_q || !(is20 || is21)), .en(is20 || is21), .mcu_ce(mcu_ce), .cpu_a(mcu_a),
        .cpu_do(mcu_do), .cpu_rd_n(mcu_rd_n), .cpu_wr_n(mcu_wr_n), .cpu_mreq_n(mcu_mreq_n), .cpu_iorq_n(mcu_iorq_n),
        .cpu_m1_n(mcu_m1_n), .cpu_mce(mcu_mce), .cpu_cen(mcu_cen), .cpu_wait_n(mcu_wait_n), .cpu_di(mcu_di),
        .cpu_int_n(mcu_int_n), .rom_a(mcu_rom_a), .rom_q(zr_q), .int0_n(is21 || ym_irq_n), .pa_in(is21 ? 8'hFF : mcu_pa),
        .ext_a(mcu_xa), .ext_pa(mcu_xpa),
        .ext_do(mcu_xdo), .ext_rd_n(mcu_xrd_n), .ext_wr_n(mcu_xwr_n), .ext_me_n(mcu_xme_n), .ext_ioe_n(mcu_xioe_n),
        .ext_lir_n(mcu_xlir_n), .ext_ref(mcu_xref), .ext_cyc(mcu_xcyc), .ext_di(is21 ? mcu_xdi21 : mcu_xdi),
        .st_en(ma_en), .st_we(ma_we), .st_addr(ma_st), .st_wdata(ma_wd), .st_q(ma_q), .cpu_hold(z_hold_base),
        .st_hd_q());
    /* verilator lint_on PINCONNECTEMPTY */

    // the board's decode of the MCU's I/O cycles on A7-A0: 0x82/0x83 the YM3812, 0x84 the command latch, else 0xFF
    localparam logic [7:0] MCU_YM = 8'h82, MCU_LATCH = 8'h84;
    logic mcu_io, mcu_ym_sel, mcu_latch_sel;
    logic mcu_xrd_l, mcu_xwr_l;               // (a) RD and WR one clock ago
    assign mcu_io        = !mcu_xioe_n && mcu_xlir_n;
    assign mcu_ym_sel    = mcu_io && mcu_xa[7:1] == MCU_YM[7:1];
    assign mcu_latch_sel = mcu_io && mcu_xa[7:0] == MCU_LATCH;
    always_ff @(posedge clk) {mcu_xrd_l, mcu_xwr_l} <= {mcu_xrd_n, mcu_xwr_n};
    always_ff @(posedge clk) mcu_xdi <= mcu_ym_sel ? ym_dout : mcu_latch_sel ? mcu_cmd : 8'hFF;   // (d) the read byte
    assign mcu_take = mcu_latch_sel && !mcu_xrd_n && mcu_xrd_l;

    // TP-021's decode of the MCU's external memory cycles: A19-A16 4 the shared RAM, 8 the I/O; A15-A11 not decoded
    localparam logic [3:0] M21_SHRAM = 4'h4, M21_IO = 4'h8;
    logic m21_mem, m21_sh;
    logic [7:0] mcu21_q;                     // (d) the I/O block's read byte, one stage from the inputs
    assign m21_mem = is21 && !mcu_xme_n && mcu_xioe_n && mcu_xcyc;
    assign m21_sh  = m21_mem && mcu_xpa[19:16] == M21_SHRAM;
    // unmapped reads are FF; E/F the YM2151's status where it drives the bus (its MCU host)
    always_ff @(posedge clk)
        mcu21_q <= mcu_xpa[19:16] != M21_IO ? 8'hFF : mcu_xpa[3:0] == 4'h2 ? dswa : mcu_xpa[3:0] == 4'h4 ? dswb :
                   mcu_xpa[3:0] == 4'h6 ? 8'h00 : mcu_xpa[3:0] == 4'h8 ? in1_21 : mcu_xpa[3:0] == 4'hA ? in2_21 :
                   mcu_xpa[3:1] == 3'b110 ? sys_21 : mcu_xpa[3:1] == 3'b111 ? m21_ym_q : 8'hFF;
    // the read byte: the shared RAM's b_q unregistered, else the I/O byte
    assign mcu_xdi21 = m21_sh ? zs_q : mcu21_q;
    // the shared RAM's B port: the read from RD's fall to the latch, the write on WR's first clock
    assign mcu_sh_rd    = m21_sh && !mcu_xrd_n;
    assign mcu_sh_req   = m21_sh && !mcu_xwr_n && mcu_xwr_l;
    assign mcu_sh_write = !mcu_xwr_n;
    assign mcu_sh_addr  = mcu_xpa[10:0];
    assign mcu_sh_wdata = mcu_xdo;
    // the YM2151's host strobes on the MCU's bus (E/F; A0 the register/data select), to its host mux in t2_sound_68k
    assign m21_ym_cs_n = !(m21_mem && mcu_xpa[19:16] == M21_IO && mcu_xpa[3:1] == 3'b111);
    assign {m21_ym_rd_n, m21_ym_wr_n, m21_ym_a0, m21_ym_din} = {mcu_xrd_n, mcu_xwr_n, mcu_xpa[0], mcu_xdo};

    // the recorder's MCU taps {on, enable, refresh, external, A19-A16, TP-021's /IRQ low}: 0 off TP-020 and TP-021
    assign mcu_probe = (is20 || is21) ? {1'b1, mcu_cen, mcu_xref, mcu_xcyc, mcu_xa[19:16], is21 && !fm_irq_n} : 9'd0;

    // the YM3812's host pins: the Z80's on TP-025, the MCU's external bus on TP-020
    assign {ym_cs_n, ym_rd_n, ym_wr_n, ym_a0, ym_din} = is20 ?
        {!mcu_ym_sel, mcu_xrd_n, mcu_xwr_n, mcu_xa[0], mcu_xdo} :
        {z80_ym_cs_n, z80_ym_rd_n, z80_ym_wr_n, z80_ym_a0, z80_ym_din};

    // the YM3812's registered resets: /IC from the board reset and RESET, the sample divider from the sound CPU's reset
    logic ym_ic_n, ym_boot;                   // (d) the reset stage
    always_ff @(posedge clk) begin
        ym_ic_n <= !(rst_board || rz_q || !(is25 || is20));
        ym_boot <= cpu_rst || rz_q || !(is25 || is20);
    end

    // the YM3812 on the sound CPU's host pins and interrupt; prescaler cleared by the board reset only; M2 (t2_ss_m2)
    logic               ym_smp, m2_we;
    logic [8:0]         m2_a;
    logic [31:0]        m2_d, m2_q;
    logic signed [15:0] ym_sample;
    /* verilator lint_off PINCONNECTEMPTY */
    opl2_fpga ym (.clk(clk), .clk_host(clk), .clk_dac(clk), .ic_n(ym_ic_n), .boot_rst(ym_boot), .prescaler_rst(rst_board),
        .cs_n(ym_cs_n), .rd_n(ym_rd_n), .wr_n(ym_wr_n), .address(ym_a0), .din(ym_din), .dout(ym_dout),
        .sample_valid(ym_smp), .sample(ym_sample), .led(), .irq_n(ym_irq_n), .ss_halt(ym_halt), .ss_frozen(ym_frozen),
        .ss_a(m2_a), .ss_we(m2_we), .ss_d(m2_d), .ss_q(m2_q));

    /* verilator lint_on PINCONNECTEMPTY */
    assign z80_late = 16'd0;                                              // no M6295 on TP-025
    assign z80_smp = {1'b0, ym_smp};                                      // the FM sample points (plan 5.9 word 12)

    // ---- TP-020's MCU sound section: the same YM3812; its writes from the MCU's external bus ----
    logic               mcu_ev, mcu_ev_a0;
    logic [3:0]         mcu_ev_chip;
    logic [7:0]         mcu_ev_d;
    logic [15:0]        mcu_late;
    logic [1:0]         mcu_smp;
    assign mcu_ev      = mcu_ym_sel && !mcu_xwr_n && mcu_xwr_l;              // a YM3812 write: WR's first clock
    assign {mcu_ev_chip, mcu_ev_a0, mcu_ev_d} = {4'd1, mcu_xa[0], mcu_xdo};  // YM3812 writes as chip 1 (plan 5.9)
    assign mcu_late    = 16'd0;                                              // no M6295 on TP-020
    assign mcu_smp     = {1'b0, ym_smp};                                     // the FM sample points (plan 5.9 word 12)

    // ---- TP-021's MCU sound section: the YM2151 on the MCU's external bus ----
    logic               m21_ev, m21_ev_a0;
    logic [3:0]         m21_ev_chip;
    logic [7:0]         m21_ev_d;
    logic [15:0]        m21_late;
    logic [1:0]         m21_smp;
    assign m21_ev      = !m21_ym_cs_n && !m21_ym_wr_n && mcu_xwr_l;          // a YM2151 write: WR's first clock
    assign {m21_ev_chip, m21_ev_a0, m21_ev_d} = {4'd0, m21_ym_a0, m21_ym_din};   // YM2151 writes as chip 0 (plan 5.9)
    assign m21_late    = 16'd0;                                              // no M6295 on TP-021
    assign m21_smp     = {1'b0, fm_smp};                                     // the FM sample points (plan 5.9 word 12)

    // ---- the audio chain: the board's path on the chips' samples; its state port idle until save states ----
    localparam logic [7:0] AUD_DEV = t2_state_pkg::DEV_AUDIO;   // t2_audio's state device index
    /* verilator lint_off PINCONNECTEMPTY */
    t2_audio audio (.clk(clk), .rst(rst_board), .board(board_q),
        .state_freeze(snd_freeze || ((is24 || is33) ? hold68 : hold_isl)), .fm_ce(fm_ce),
        .fm_r_smp(fm_smp), .fm_l_smp(aud_fm_ls), .fm_r(aud_fm_r), .fm_l(aud_fm_l), .oki_smp(aud_oki_smp), .oki(aud_oki),
        .opl_smp(ym_smp), .opl(ym_sample), .fm_vol(fm_vol), .ad_vol(ad_vol), .mono(mono), .mono_upd(mono_upd), .auto_ss_rd(au_rd), .auto_ss_wr(au_wr),
        .auto_ss_data_in(au_wd), .auto_ss_device_idx(au_dev), .auto_ss_state_idx(au_idx),
        .auto_ss_base_device_idx(AUD_DEV), .auto_ss_data_out(aud_q), .auto_ss_ack(aud_ack));
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- the state transport's adapters, one answer lane each (PHASE9_1_SAVESTATE_PRE_RTL 4.2, 4.3) ----
    /* verilator lint_off PINCONNECTEMPTY */
    logic [15:0]       la;                  // each lane's ack
    logic [15:0][31:0] ld;                  // each lane's data, zero unless it acks
    assign ss_ack   = la;
    assign ss_rdata = ld;
    assign ss_step  = {4'd0, t80_step, 10'd0, au_step};
    logic au_step, t80_step;
    // lane 0: the sound group's auto_ss devices (JT6295 +1 to +11, t2_audio +12, t2_sound_68k +13, the YM2151's +16, +17)
    t2_ss_auto #(.LO(t2_state_pkg::DEV_OKI_FIRST), .HI(t2_state_pkg::DEV_OPM_IK2)) ss_auto (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_rd(ss_rd),
        .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[0]), .rdata(ld[0]),
        .step(au_step), .auto_rd(au_rd), .auto_wr(au_wr), .auto_wdata(au_wd), .auto_dev(au_dev), .auto_idx(au_idx),
        .auto_q(s68_q | aud_q), .auto_ack(s68_ack || aud_ack), .auto_step(s68_step));
    assign {la[1], ld[1]} = '0;
    // lane 2: the 68000's register image, while parked
    t2_ss_cpu #(.DEV(t2_state_pkg::DEV_CPU)) ss_cpu (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev),
        .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[2]), .rdata(ld[2]), .state_index(cpu_idx),
        .capture_request(cpu_cap), .restore_valid(cpu_rv), .restore_word(cpu_rw), .capture_valid(cpu_cv),
        .restore_ready(cpu_rr), .capture_word(cpu_cw));
    // lanes 3-5: the owners' state words
    t2_ss_word #(.DEV(t2_state_pkg::DEV_REPAY)) ss_repay (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write),
        .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[3]), .rdata(ld[3]), .st_load(rp_ld),
        .st_in(rp_in), .st_out(rp_st));
    t2_ss_word #(.DEV(t2_state_pkg::DEV_BRDIO), .NW(2)) ss_brdio (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write),
        .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[4]), .rdata(ld[4]), .st_load(io_ld),
        .st_in(io_in), .st_out(st_out));
    t2_ss_word #(.DEV(t2_state_pkg::DEV_FETCH)) ss_fetch (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write),
        .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[5]), .rdata(ld[5]), .st_load(pf_ld),
        .st_in(pf_in), .st_out(pf_st));
    // lanes 12 and 14 unused: t2_snd_z80's word (0x30) rebuilds itself; the helper's word is 0x31's last, on lane 13
    assign {la[12], ld[12]} = '0;
    assign {la[14], ld[14]} = '0;
    // lanes 6-10, 13: RAMs by address (7: the M6295 cache's whole state, 32-bit words)
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_FETCH), .DW(16), .AW(12), .LAT(2), .WBASE(16'd1), .WORDS(16'd1280)) ss_pcache (.clk(clk),
        .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata),
        .ack(la[6]), .rdata(ld[6]), .m_own(), .m_en(pc_en), .m_we(pc_we), .m_addr(pc_addr), .m_wdata(pc_wd),
        .m_q(pc_q));
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_WORK), .DW(16), .AW(15), .LAT(2), .WORDS(16'd16384)) ss_work (.clk(clk), .rst(rst_board),
        .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[8]),
        .rdata(ld[8]), .m_own(wa_own), .m_en(wa_en), .m_we(wa_we), .m_addr(wa_a), .m_wdata(wa_wd), .m_q(wr_q));
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_TEXT), .DW(16), .AW(16), .LAT(2), .WORDS(16'd20480)) ss_text (.clk(clk), .rst(rst_board),
        .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[9]),
        .rdata(ld[9]), .m_own(ta_own), .m_en(ta_en), .m_we(ta_we), .m_addr(ta_a), .m_wdata(ta_wd), .m_q(tx_q));
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_SHRAM), .DW(8), .AW(11), .LAT(2), .WORDS(16'd512)) ss_shram (.clk(clk), .rst(rst_board),
        .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[10]),
        .rdata(ld[10]), .m_own(), .m_en(sha_en), .m_we(sha_we), .m_addr(sha_a), .m_wdata(sha_wd), .m_q(sha_q));
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_MCU), .DW(8), .AW(10), .LAT(2), .WORDS(16'd161)) ss_mcu (.clk(clk), .rst(rst_board),
        .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[13]),
        .rdata(ld[13]), .m_own(), .m_en(ma_en), .m_we(ma_we), .m_addr(ma_a), .m_wdata(ma_wd), .m_q(ma_q));
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_OKICACHE), .DW(32), .AW(7), .LAT(2), .WORDS(16'd73)) ss_okic (.clk(clk),
        .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata),
        .ack(la[7]), .rdata(ld[7]), .m_own(), .m_en(oc_en), .m_we(oc_we), .m_addr(oc_a), .m_wdata(oc_wd), .m_q(oc_q));
    // lane 11: the sound CPU's register image; its restore on service enables
    t2_ss_t80 #(.DEV(t2_state_pkg::DEV_T80)) ss_t80 (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev),
        .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[11]), .rdata(ld[11]), .step(t80_step),
        .z_canon_ready(z_canon_ready), .z_capture_state(z_cimg), .z_restore(z_rs), .z_restore_state(z_rimg),
        .z_restore_done(z_rdone), .z_canon_fault(z_fault), .svc_ce(z_svc));
    // lane 15: the YM3812's M2
    t2_ss_m2 #(.DEV(t2_state_pkg::DEV_OPL)) ss_m2 (.clk(clk), .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev),
        .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(la[15]), .rdata(ld[15]), .ss_a(m2_a), .ss_we(m2_we), .ss_d(m2_d),
        .ss_q(m2_q));
    /* verilator lint_on PINCONNECTEMPTY */

    // ---- the recorder's sound taps: TP-025's Z80, TP-020's and TP-021's MCU sections, else the 68000's chips ----
    assign {snd_ev, snd_ev_chip, snd_ev_a0, snd_ev_d, oki_late} = is25 ?
        {z80_ev, z80_ev_chip, z80_ev_a0, z80_ev_d, z80_late} : is20 ?
        {mcu_ev, mcu_ev_chip, mcu_ev_a0, mcu_ev_d, mcu_late} : is21 ?
        {m21_ev, m21_ev_chip, m21_ev_a0, m21_ev_d, m21_late} :
        {s68_ev, s68_ev_chip, s68_ev_a0, s68_ev_d, s68_late};
    assign probe = {bus_probe, bus_ph, iack, is25 ? z80_smp : is20 ? mcu_smp : is21 ? m21_smp : {oki_smp, fm_smp}};
endmodule

`default_nettype wire
