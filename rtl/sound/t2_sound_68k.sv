// SPDX-License-Identifier: GPL-3.0-or-later
// The 68000's YM2151 and M6295 by board, TP-021's YM2151 on the MCU's bus, the M6295 via its cache; their samples out; the YM2151's save and load.
`default_nettype none
module t2_sound_68k #(
    parameter bit OKI33_SS = 1'b1                   // TP-033's M6295 pin 7 (t2_board passes t2_board_pkg::OKI33.ss)
) (
    input  logic               clk,
    input  logic               rst,                 // the board reset
    input  logic               rz,                  // the 68000's RESET instruction: resets the YM2151 and the M6295
    input  logic               is24,                // the board flags (t2_board)
    input  logic               is33,
    input  logic               is21,                // TP-021: the MCU is the YM2151's host
    input  logic               freeze,              // pause and state access
    input  logic               fm_ce,               // 3.375 MHz, the YM2151's phiM
    input  logic               svc_fm_ce,           // t2_halt: the YM2151's service phiM during a load
    input  logic               fo_ss,               // force-off (debug): no YM2151 load step or state write
    input  logic               plant_rp_to,         // plant 25 (debug): the YM2151 replay's done withheld
    input  logic               fm_replay_start,     // t2_halt: the YM2151's load step
    output logic               fm_replay_done,      // the YM2151 is the slot's, frozen (one clock)
    output logic               fm_replay_fault,     // the YM2151's load step failed (one clock)
    output logic               fm_ss_ready,         // the YM2151's +16 / +17 may be accessed
    input  logic               oki_ce,              // 4 MHz, TP-024's M6295 clock
    input  logic               oki33_ce,            // TP-033's M6295 clock (t2_clocken, t2_board_pkg::OKI33.tap)
    input  logic               as_n,
    input  logic               rw_n,
    input  logic               lds_n,
    input  logic [23:1]        eab,
    input  logic [7:0]         wdata,
    input  logic [1:0]         snd_addr,            // the map's sound register: 0 M6295, 2 YM2151 A0 0, 3 YM2151 A0 1
    output logic [7:0]         snd_rdata,
    input  logic               m_cs_n,              // TP-021: the MCU's YM2151 strobes (t2_board's decode of 8000E/F)
    input  logic               m_rd_n,
    input  logic               m_wr_n,
    input  logic               m_a0,
    input  logic [7:0]         m_din,
    output logic [7:0]         m_q,                 // TP-021: the YM2151's status where it drives the bus, else FF
    output logic               fm_irq_n,            // the YM2151's /IRQ (TP-021: the recorder's tick, debug build)
    input  logic               oki_bank,            // TP-033's bank latch (t2_tp033_io), the M6295 ROM's A18
    output logic [18:0]        oki_addr,            // the SDRAM's M6295 lane
    input  logic [7:0]         oki_data,
    input  logic               oki_ok,
    output logic signed [15:0] aud_fm_r,            // the YM2151's right sample (its strobe is fm_smp)
    output logic signed [15:0] aud_fm_l,            // the YM2151's left sample
    output logic               aud_fm_ls,           // aud_fm_l holds a new sample this clock
    output logic signed [13:0] aud_oki,             // the M6295's sum
    output logic               aud_oki_smp,         // aud_oki holds a new sum this clock
    output logic               snd_ev,              // a chip write this clock
    output logic [3:0]         snd_ev_chip,         // 0 YM2151, 2 M6295
    output logic               snd_ev_a0,
    output logic [7:0]         snd_ev_d,
    output logic [15:0]        oki_late,            // M6295 starts whose phrase was not in when the status rose
    output logic               oki_smp,             // the M6295's sample point (the recorder's word 12)
    output logic               fm_smp,              // the YM2151's right sample point (the recorder's word 12)
    input  logic               auto_ss_rd,
    input  logic               auto_ss_wr,
    input  logic [31:0]        auto_ss_data_in,
    input  logic [7:0]         auto_ss_device_idx,
    input  logic [15:0]        auto_ss_state_idx,
    input  logic [7:0]         auto_ss_base_device_idx,
    output logic [31:0]        auto_ss_data_out,
    output logic               auto_ss_ack,
    output logic               auto_ss_step,        // a write's internal step (the YM2151's ops and load step) runs
    input  logic               cache_st_load,
    input  logic [31:0]        cache_st_in,
    output logic [31:0]        cache_st_out,
    // the M6295 cache's save-state side: held with the chips, its idle, its whole state (t2_oki_cache)
    output logic               cache_idle,
    input  logic               cache_cs_en,
    input  logic               cache_cs_we,
    input  logic [6:0]         cache_cs_addr,
    input  logic [31:0]        cache_cs_wdata,
    output logic [31:0]        cache_cs_q
);
    localparam logic [3:0] R24_IO = 4'h7, R33_YM = 4'h5, R33_OKI = 4'h6;   // the chips' 1 MB regions by board

    // the board's selects and strobes, from the 68000's pins: TP-024's I/O words, TP-033's own regions
    logic io24, oki_sel, ym_sel, oki_wrn, ym_csn, ym_wr;
    assign io24    = is24 && !as_n && eab[23:20] == R24_IO;
    assign oki_sel = io24 && eab[4:1] == 4'h8 || is33 && !as_n && eab[23:20] == R33_OKI;
    assign ym_sel  = io24 && eab[4:2] == 3'b101 || is33 && !as_n && eab[23:20] == R33_YM;
    assign oki_wrn = !(oki_sel && !rw_n && !lds_n);
    assign ym_csn  = !(ym_sel && !lds_n);
    assign ym_wr   = !ym_csn && !rw_n;

    logic oki_wrn_z;                                // (a) the M6295's /WR last clock
    logic ym_wr_z;                                  // (a) the YM2151's write strobe last clock
    logic smp_d;                                    // (a) the M6295's sample point, one clock on
    logic oki_cmd, ym_cmd;
    assign oki_cmd = oki_wrn_z && !oki_wrn;
    assign ym_cmd  = !ym_wr_z && ym_wr;

    // YM2151: its host pins from the 68000 (TP-024, TP-033) or the MCU (TP-021), on the latched board flag
    logic [7:0]         ym_d, h_d;
    logic               ym_oe, fm_rs, fm_ls, h_csn, h_rdn, h_wrn, h_a0;
    logic signed [15:0] fm_r, fm_l;
    assign {h_csn, h_rdn, h_wrn, h_a0, h_d} = is21 ? {m_cs_n, m_rd_n, m_wr_n, m_a0, m_din} : {ym_csn, !rw_n, rw_n, eab[1], wdata};
    assign m_q = ym_oe ? ym_d : 8'hFF;
    // the chip's pins through its save and load (rzopm_t2): the host's while idle
    logic         c_cen_n, c_icn, c_csn, c_rdn, c_wrn, c_a0, ss_hold, ss_we, fm_ss_ack;
    logic [7:0]   c_d;
    logic [221:0] ss_d, ss_q;
    logic [19:0]  ss_tap;
    logic [31:0]  fm_ss_q;
    /* verilator lint_off PINCONNECTEMPTY */
    IKAOPM #(.FULLY_SYNCHRONOUS(1), .FAST_RESET(0), .USE_BRAM(0)) u_opm (
        .i_EMUCLK(clk), .i_phiM_PCEN_n(c_cen_n), .i_IC_n(c_icn), .o_phi1(),
        .i_CS_n(c_csn), .i_RD_n(c_rdn), .i_WR_n(c_wrn), .i_A0(c_a0), .i_D(c_d), .o_D(ym_d), .o_D_OE(ym_oe),
        .o_CT2(), .o_CT1(), .o_IRQ_n(fm_irq_n), .o_SH1(), .o_SH2(), .o_SO(),
        .o_EMU_R_SAMPLE(fm_rs), .o_EMU_L_SAMPLE(fm_ls), .o_EMU_R_EX(), .o_EMU_L_EX(), .o_EMU_R(fm_r), .o_EMU_L(fm_l),
        .i_SS_HOLD(ss_hold), .i_SS_WE(ss_we), .i_SS_D(ss_d), .o_SS_Q(ss_q), .o_SS_TAP(ss_tap));
    rzopm_t2 u_fmss (
        .clk(clk), .rst(rst), .ic_n(!(rst || rz)), .freeze(freeze), .fm_ce(fm_ce), .svc_fm_ce(svc_fm_ce),
        .fo_ss(fo_ss), .plant_rp_to(plant_rp_to), .h_cs_n(h_csn), .h_rd_n(h_rdn), .h_wr_n(h_wrn), .h_a0(h_a0),
        .h_d(h_d), .c_phim_cen_n(c_cen_n), .c_ic_n(c_icn), .c_cs_n(c_csn), .c_rd_n(c_rdn), .c_wr_n(c_wrn),
        .c_a0(c_a0), .c_d(c_d), .c_ss_hold(ss_hold), .c_ss_we(ss_we), .c_ss_d(ss_d), .c_ss_q(ss_q), .c_ss_tap(ss_tap),
        .fm_replay_start(fm_replay_start), .fm_replay_done(fm_replay_done), .fm_replay_fault(fm_replay_fault),
        .fm_ss_ready(fm_ss_ready), .auto_ss_rd(auto_ss_rd), .auto_ss_wr(auto_ss_wr),
        .auto_ss_data_in(auto_ss_data_in), .auto_ss_device_idx(auto_ss_device_idx),
        .auto_ss_state_idx(auto_ss_state_idx), .auto_ss_base_device_idx(auto_ss_base_device_idx),
        .auto_ss_data_out(fm_ss_q), .auto_ss_ack(fm_ss_ack), .auto_ss_step(auto_ss_step));

    // M6295 and its sample cache: the clock and pin 7 by board, A18 from TP-033's bank latch
    logic [17:0]        oki_a;
    logic [7:0]         oki_d, oki_dout;
    logic               oki_rok, oki_cen;
    logic signed [13:0] oki_snd;
    logic [31:0]        oki_ss_q;
    logic               oki_ss_ack;
    assign oki_cen = is33 ? oki33_ce : oki_ce;
    jt6295 #(.INTERPOL(0), .SAMPLE(1)) u_oki (
        .rst(rst || rz), .clk(clk), .cen(oki_cen), .ss(is33 && OKI33_SS), .wrn(oki_wrn), .din(wdata), .dout(oki_dout),
        .rom_addr(oki_a), .rom_data(oki_d), .rom_ok(oki_rok), .sound(oki_snd), .sample(oki_smp), .late_start(oki_late),
        .state_freeze(freeze), .state_frozen(), .rom_request(), .resume_busy(),
        .auto_ss_rd(auto_ss_rd), .auto_ss_wr(auto_ss_wr), .auto_ss_data_in(auto_ss_data_in),
        .auto_ss_device_idx(auto_ss_device_idx), .auto_ss_state_idx(auto_ss_state_idx),
        .auto_ss_base_device_idx(auto_ss_base_device_idx), .auto_ss_data_out(oki_ss_q), .auto_ss_ack(oki_ss_ack));
    t2_oki_cache #(.ENTRIES(32), .AW(19)) u_cache (
        .clk(clk), .rst(rst), .banked(is33), .addr({oki_bank && is33, oki_a}), .data(oki_d), .ok(oki_rok),
        .cmd_wr(oki_cmd), .cmd_d(wdata), .sd_addr(oki_addr), .sd_data(oki_data), .sd_ok(oki_ok), .n_demand(), .n_ahead(),
        .n_live(), .st_load(cache_st_load), .st_in(cache_st_in), .st_out(cache_st_out), .hold(freeze),
        .idle(cache_idle), .cs_en(cache_cs_en), .cs_we(cache_cs_we), .cs_addr(cache_cs_addr), .cs_wdata(cache_cs_wdata),
        .cs_q(cache_cs_q));
    /* verilator lint_on PINCONNECTEMPTY */

    // the chips' samples to the audio chain: the M6295's sum is in its register one clock after the sample point
    assign {aud_fm_r, aud_fm_l, aud_fm_ls} = {fm_r, fm_l, fm_ls};
    assign {aud_oki, aud_oki_smp} = {oki_snd, smp_d && !freeze};

    // reads: the M6295's status, the YM2151's status while it drives the bus, else an undriven bus
    always_comb begin
        snd_rdata = 8'hFF;
        if (snd_addr == 2'd0) snd_rdata = oki_dout;
        else if (snd_addr == 2'd3 && ym_oe) snd_rdata = ym_d;
    end

    // chip-write events for the recorder
    always_comb begin
        snd_ev = oki_cmd || ym_cmd;
        snd_ev_chip = oki_cmd ? 4'd2 : 4'd0;
        snd_ev_a0 = !oki_cmd && eab[1];
        snd_ev_d = wdata;
    end

    logic own_hit;
    assign own_hit = auto_ss_device_idx == auto_ss_base_device_idx + 8'd13;
    always_ff @(posedge clk) begin
        if (rst) begin
            oki_wrn_z <= 1'b1;
            ym_wr_z <= 1'b0;
            smp_d <= 1'b0;
        end else if (auto_ss_wr && own_hit && auto_ss_state_idx == 16'd0) begin
            {smp_d, ym_wr_z, oki_wrn_z} <= auto_ss_data_in[2:0];
        end else begin
            oki_wrn_z <= oki_wrn;
            ym_wr_z <= ym_wr;
            if (!freeze) smp_d <= oki_smp;
        end
    end

    // State read: the M6295's words, this module's three registers at base + 13, the YM2151's at base + 16 / + 17.
    always_comb begin
        auto_ss_data_out = oki_ss_q;
        auto_ss_ack = oki_ss_ack;
        if (auto_ss_rd && own_hit && auto_ss_state_idx == 16'd0) begin
            auto_ss_data_out = {29'd0, smp_d, ym_wr_z, oki_wrn_z};
            auto_ss_ack = 1'b1;
        end
        if (fm_ss_ack) begin
            auto_ss_data_out = fm_ss_q;
            auto_ss_ack = 1'b1;
        end
    end
    assign fm_smp = fm_rs;
    logic unused_snd;
    assign unused_snd = &{1'b0, eab[19:5], auto_ss_data_in[31:3]};      // pins outside the decode, state padding
endmodule
`default_nettype wire
