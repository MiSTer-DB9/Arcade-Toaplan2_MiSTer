// SPDX-License-Identifier: GPL-3.0-or-later
// Debug build only: per-frame records in the JTAG-readable RAM DBG0, format 2 (PHASE3_TRUXTON2_PLAN 5q: 32 words,
// block CRCs in DBG5) by default, format 1 (JTAG_RECORDER_PLAN 8a) when DBG1 word 0 bit 3 is set at the trigger.
`default_nettype none

module t2_rec #(
    parameter logic [31:0] BUILD_ID   = 32'd0,
    parameter logic [31:0] BUILD_TIME = 32'd0,                  // format 2 header word 18: the time of day, 0 if none
    parameter logic [8:0]  NREC       = 9'd508                  // records that fit in DBG0 (benches shorten it)
) (
    input  logic        clk,
    input  logic        reset,          // platform reset
    input  logic        board_reset,    // its release starts a recording
    input  logic        vblank,         // frame boundary on its rise
    input  logic        hs_n,           // board signals, GP-clock resolution
    input  logic        vs_n,
    input  logic        fblank_n,
    input  logic [8:0]  ce,             // {audio, oki33, oki, mcu, c16 either phase, c10 either phase, fm, pix, gp}
    input  logic        pic_ce,         // the core's picture: pixel enable, DE, RGB
    input  logic        pic_de,
    input  logic [23:0] pic_rgb,
    input  logic        rot_we,         // DDRAM_WE
    input  logic        rot_busy,       // DDRAM_BUSY
    input  logic [15:0] applied,        // the input bits the board receives (player or live)
    input  logic [2:0]  board_id,
    input  logic [31:0] loader_crc,
    input  logic [23:0] loader_bytes,
    input  logic        rb_done,        // the read-back finished (one clock)
    input  logic [31:0] rb_crc_a,
    input  logic [31:0] rb_crc_b,
    input  t2_probe_pkg::board_probe_t probe,   // format 2's board taps (t2_probe_<board>)
    input  logic [1:0]  trig_kind,      // format 2 header word 2: 1 reset release (Phase 9: 2 save, 3 restore exit)
    output logic [31:0] settings,       // DBG1 word 0 (JTAG-written), applied when two boundary reads agree
    output logic        rb_start,       // one clock: settings bit 0 rose
    output logic [15:0] player,         // the input player's controller 1 bits for the running frame
    output logic [15:0] player2,        // the input player's controller 2 bits for the running frame
    output logic [15:0] player3,        // controllers 3 and 4: three-word entries only (DBG1 bit 4), else 0
    output logic [15:0] player4,
    output logic [8:0]  spin1,          // the input player's spinners {toggle, signed delta} (TP-021), 0 from the trigger
    output logic [8:0]  spin2,
    output logic        recording,
    output logic        boot_hold,      // from the platform reset until DBG1 bit 31 applies: the board is held
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic        st_load,        // accepted and ignored: the recorder describes the run, never restored
    input  logic [31:0] st_in,
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [5:0]  st_index,       // the run-state word st_out shows
    output logic [31:0] st_out
);
    import t2_crc_pkg::*;
    import t2_probe_pkg::*;
    localparam logic [31:0] MAGIC = 32'h54324435;   // "T2D5"
    localparam logic [31:0] F2_REV = 32'd5;         // format 2 revision: raised whenever a word's definition changes
    typedef enum logic [2:0] {W_IDLE, W_HDR, W_REC, W_RB, W_FR, W_REC2} wsrc_e;

    // Probe stage: every input registered once, then once more for edges.
    logic        hs_q, vs_q, fb_q, vb_q, br_q, hs_qq, vs_qq, fb_qq, vb_qq, br_qq;
    logic [8:0]  ce_q;
    logic        pic_ce_q, pic_de_q, rot_q;
    logic [23:0] pic_rgb_q;
    logic [15:0] applied_q;
    always_ff @(posedge clk) begin
        {hs_q, vs_q, fb_q, vb_q, br_q} <= {hs_n, vs_n, fblank_n, vblank, board_reset};
        {hs_qq, vs_qq, fb_qq, vb_qq, br_qq} <= {hs_q, vs_q, fb_q, vb_q, br_q};
        ce_q <= ce;
        {pic_ce_q, pic_de_q, pic_rgb_q} <= {pic_ce, pic_de, pic_rgb};
        rot_q <= rot_we && rot_busy;
        applied_q <= applied;
    end

    logic trig, vrise, bound, hs_fall, hs_rise, vs_fall, vs_rise, fb_rise, fb_fall;
    assign trig = br_qq && !br_q;
    assign vrise = vb_q && !vb_qq;
    assign bound = recording && vrise;
    assign hs_fall = hs_qq && !hs_q;
    assign hs_rise = !hs_qq && hs_q;
    assign vs_fall = vs_qq && !vs_q;
    assign vs_rise = !vs_qq && vs_q;
    assign fb_rise = !fb_qq && fb_q;
    assign fb_fall = fb_qq && !fb_q;

    // Clocks since the trigger.
    logic [31:0] r;
    always_ff @(posedge clk) begin
        if (reset || trig) r <= 32'd0;
        else r <= r + 32'd1;
    end

    // The frame index being recorded.
    logic [8:0] frame;
    always_ff @(posedge clk) begin
        if (reset || trig) frame <= 9'd0;
        else if (bound) frame <= frame + 9'd1;
    end

    // The running recording's format, latched at the trigger: format 2 unless DBG1 bit 3 is set.
    logic f2;
    always_ff @(posedge clk) begin
        if (reset) f2 <= 1'b0;
        else if (trig) f2 <= !settings[3];
    end

    // Recording from the trigger: format 1 until NREC records are taken, format 2 until the next platform reset.
    always_ff @(posedge clk) begin
        if (reset) recording <= 1'b0;
        else if (trig) recording <= 1'b1;
        else if (bound) begin
            if (!f2 && frame == NREC - 9'd1) recording <= 1'b0;
        end
    end

    // Edge timestamps and the latest completed widths and positions.
    logic [31:0] t_hs, t_fbr, t_fbf, t_vs, line_clk, vs_w;
    logic [15:0] hs_w, hs_act, act_to_vs, act_w;
    logic [7:0]  vs_foff, vs_roff;
    function automatic logic [7:0] sat8(input logic [31:0] v);
        return (v > 32'd255) ? 8'd255 : v[7:0];
    endfunction
    always_ff @(posedge clk) begin
        if (reset || trig) t_hs <= 32'd0;
        else if (hs_fall) t_hs <= r;
    end
    always_ff @(posedge clk) begin
        if (reset || trig) line_clk <= 32'd0;
        else if (hs_fall) line_clk <= r - t_hs;
    end
    always_ff @(posedge clk) begin
        if (reset || trig) hs_w <= 16'd0;
        else if (hs_rise) hs_w <= 16'(r - t_hs);
    end
    always_ff @(posedge clk) begin
        if (reset || trig) t_fbr <= 32'd0;
        else if (fb_rise) t_fbr <= r;
    end
    always_ff @(posedge clk) begin
        if (reset || trig) hs_act <= 16'd0;
        else if (fb_rise) hs_act <= 16'(r - t_hs);
    end
    always_ff @(posedge clk) begin
        if (reset || trig) t_fbf <= 32'd0;
        else if (fb_fall) t_fbf <= r;
    end
    always_ff @(posedge clk) begin
        if (reset || trig) act_w <= 16'd0;
        else if (fb_fall) act_w <= 16'(r - t_fbr);
    end
    always_ff @(posedge clk) begin
        if (reset || trig) t_vs <= 32'd0;
        else if (vs_fall) t_vs <= r;
    end
    always_ff @(posedge clk) begin
        if (reset || trig) act_to_vs <= 16'd0;
        else if (vs_fall) act_to_vs <= 16'(r - t_fbf);
    end
    always_ff @(posedge clk) begin
        if (reset || trig) vs_foff <= 8'd0;
        else if (vs_fall) vs_foff <= hs_fall ? 8'd0 : sat8(r - t_hs);
    end
    always_ff @(posedge clk) begin
        if (reset || trig) vs_w <= 32'd0;
        else if (vs_rise) vs_w <= r - t_vs;
    end
    always_ff @(posedge clk) begin
        if (reset || trig) vs_roff <= 8'd0;
        else if (vs_rise) vs_roff <= hs_fall ? 8'd0 : sat8(r - t_hs);
    end

    // Per-frame counts and the picture CRC over [previous boundary, this boundary).
    logic [31:0] fc, n_gp, n_pix, n_c10, n_c16, n_mcu, n_oki, n_oki33, hv;
    logic [15:0] n_fm, n_audio, n_lines, n_rot;
    logic [31:0] hv_next;
    assign hv_next = crc32_msb96(bound ? 32'd0 : hv, {72'd0, pic_rgb_q});
    always_ff @(posedge clk) begin
        if (reset || trig || bound) fc <= 32'd1;
        else fc <= fc + 32'd1;
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_gp <= {31'd0, ce_q[0]};
        else n_gp <= n_gp + {31'd0, ce_q[0]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_pix <= {31'd0, ce_q[1]};
        else n_pix <= n_pix + {31'd0, ce_q[1]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_fm <= {15'd0, ce_q[2]};
        else n_fm <= n_fm + {15'd0, ce_q[2]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_c10 <= {31'd0, ce_q[3]};
        else n_c10 <= n_c10 + {31'd0, ce_q[3]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_c16 <= {31'd0, ce_q[4]};
        else n_c16 <= n_c16 + {31'd0, ce_q[4]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_mcu <= {31'd0, ce_q[5]};
        else n_mcu <= n_mcu + {31'd0, ce_q[5]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_oki <= {31'd0, ce_q[6]};
        else n_oki <= n_oki + {31'd0, ce_q[6]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_oki33 <= {31'd0, ce_q[7]};
        else n_oki33 <= n_oki33 + {31'd0, ce_q[7]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_audio <= {15'd0, ce_q[8]};
        else n_audio <= n_audio + {15'd0, ce_q[8]};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_lines <= {15'd0, fb_rise};
        else n_lines <= n_lines + {15'd0, fb_rise};
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) n_rot <= {15'd0, rot_q};
        else if (n_rot != 16'hFFFF) n_rot <= n_rot + {15'd0, rot_q};   // saturates
    end
    always_ff @(posedge clk) begin
        if (reset || trig || bound) hv <= (pic_ce_q && pic_de_q) ? hv_next : 32'd0;
        else if (pic_ce_q && pic_de_q) hv <= hv_next;
    end

    // Snapshots for the writer: the record at a boundary, the header at the trigger, the read-back at its end.
    logic [31:0] rec_w [16];
    logic [31:0] hdr_w [19];
    logic [31:0] rb_a, rb_b, rb_runs;
    logic [8:0]  rec_frame;
    always_ff @(posedge clk) begin
        if (bound) begin
            rec_w[0] <= fc;
            rec_w[1] <= line_clk;
            rec_w[2] <= {hs_w, hs_act};
            rec_w[3] <= vs_w;
            rec_w[4] <= {act_to_vs, vs_foff, vs_roff};
            rec_w[5] <= n_gp;
            rec_w[6] <= n_pix;
            rec_w[7] <= {n_fm, n_audio};
            rec_w[8] <= n_c10;
            rec_w[9] <= n_c16;
            rec_w[10] <= n_mcu;
            rec_w[11] <= n_oki;
            rec_w[12] <= n_oki33;
            rec_w[13] <= {act_w, n_lines};
            rec_w[14] <= hv;
            rec_w[15] <= {n_rot, applied_q};
            rec_frame <= frame;
        end
    end

    // DBG1 read port: words 0 (settings) and 1 (start frame) on alternate clocks, each into its holding register.
    logic        d1_sel, d1_sel_q;
    logic [31:0] d1_q, set_ram, start_ram;
    always_ff @(posedge clk) begin
        if (reset) begin
            d1_sel <= 1'b0;
            d1_sel_q <= 1'b0;
        end else begin
            d1_sel <= !d1_sel;
            d1_sel_q <= d1_sel;
        end
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            set_ram <= 32'd0;
            start_ram <= 32'd0;
        end else if (d1_sel_q) start_ram <= d1_q;
        else set_ram <= d1_q;
    end

    // The start frame S (DBG1 word 1): applied when two boundary reads agree, as the settings.
    logic [31:0] start_prev, start_set;
    always_ff @(posedge clk) begin
        if (reset) begin
            start_prev <= 32'd0;
            start_set <= 32'd0;
        end else if (vrise) begin
            start_prev <= start_ram;
            if (start_ram == start_prev) start_set <= start_ram;
        end
    end

    // The board held from the platform reset until settings bit 31 (release enable) applies.
    always_ff @(posedge clk) begin
        if (reset) boot_hold <= 1'b1;
        else if (settings[31]) boot_hold <= 1'b0;
    end

    // TP-021 (board id 4), latched at the trigger: its overrides of words 13, 19, 20 and 30 below apply.
    logic b21;
    always_ff @(posedge clk) begin
        if (reset) b21 <= 1'b0;
        else if (trig) b21 <= board_id == 3'd4;
    end

    // The start frame in force for the running recording, latched at the trigger.
    logic [31:0] start_f;
    always_ff @(posedge clk) begin
        if (reset) start_f <= 32'd0;
        else if (trig) start_f <= start_set;
    end

    // The header at the trigger: format 1 words 0-10, format 2 words 0-18.
    always_ff @(posedge clk) begin
        if (trig) begin
            hdr_w[0] <= MAGIC;
            hdr_w[1] <= settings[3] ? 32'd1 : 32'd2;
            hdr_w[2] <= settings[3] ? 32'd1 : {30'd0, trig_kind};
            hdr_w[3] <= {29'd0, board_id};
            hdr_w[4] <= BUILD_ID;
            hdr_w[5] <= 32'd0;
            hdr_w[6] <= loader_crc;
            hdr_w[7] <= rb_a;
            hdr_w[8] <= rb_b;
            hdr_w[9] <= {8'd0, loader_bytes};
            hdr_w[10] <= rb_runs;
            hdr_w[11] <= 32'd32;
            hdr_w[12] <= start_set;
            hdr_w[13] <= settings;
            hdr_w[14] <= 32'd0;
            hdr_w[15] <= 32'd0;
            hdr_w[16] <= 32'd64;
            hdr_w[17] <= F2_REV;
            hdr_w[18] <= BUILD_TIME;
        end
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            rb_a <= 32'd0;
            rb_b <= 32'd0;
            rb_runs <= 32'd0;
        end else if (rb_done) begin
            rb_a <= rb_crc_a;
            rb_b <= rb_crc_b;
            rb_runs <= rb_runs + 32'd1;
        end
    end

    // ---- format 2: the probe stage and the event words (stage 1) ----
    board_probe_t p;
    always_ff @(posedge clk) p <= probe;

    // The 68000 pin event below the time field: the data is the write data, the read data while DTACK is low, else 0.
    function automatic logic [63:0] m68k_event(input m68k_probe_t c);
        logic [15:0] d;
        d = (!c.as_n && !c.rw_n) ? c.dout : (!c.as_n && c.rw_n && !c.dtack_n) ? c.din : 16'd0;
        return {14'd0, c.as_n, c.uds_n, c.lds_n, c.rw_n, c.fc, c.dtack_n, c.ipl_n, c.addr, d};
    endfunction

    // The Z80 pin event with TP-020's MCU flags above the pins; the data is D out on WR low, D in on RD low, else 0.
    function automatic logic [63:0] z80_event(input z80_probe_t z, input logic [5:0] mf);
        logic [7:0] d;
        d = !z.wr_n ? z.dout : !z.rd_n ? z.din : 8'd0;
        return {26'd0, mf, z.mreq_n, z.iorq_n, z.rd_n, z.wr_n, z.m1_n, z.wait_n, z.int_n, z.halt_n, z.addr, d};
    endfunction

    // The bus cycle in progress (AS low): its first clock, and AS on the clock before.
    logic cy_as_q, cy_first, cy_end;
    always_ff @(posedge clk) begin
        if (reset) cy_as_q <= 1'b1;
        else cy_as_q <= p.cpu.as_n;
    end
    assign cy_first = !p.cpu.as_n && cy_as_q;
    assign cy_end = p.cpu.as_n && !cy_as_q;

    // The cycle's fields: address, R/W and FC of its last clock; strobes, iack and a withheld phi2 seen at any clock;
    // the read data at its last phi2 (0 if none), the write data at its last clock; its CPU phases (saturating).
    logic [2:0]  cy_fc;
    logic [23:1] cy_addr;
    logic        cy_rw, cy_uds, cy_lds, cy_iack, cy_held;
    logic [15:0] cy_din, cy_dout;
    logic [7:0]  cy_ph, cy_ph_base;
    assign cy_ph_base = cy_first ? 8'd0 : cy_ph;
    always_ff @(posedge clk) begin
        if (!p.cpu.as_n) begin
            cy_fc <= p.cpu.fc;
            cy_addr <= p.cpu.addr;
            cy_rw <= p.cpu.rw_n;
            cy_dout <= p.cpu.dout;
            cy_uds <= !p.cpu.uds_n || (cy_uds && !cy_first);
            cy_lds <= !p.cpu.lds_n || (cy_lds && !cy_first);
            cy_iack <= p.iack || (cy_iack && !cy_first);
            cy_held <= p.ph.held2 || (cy_held && !cy_first);
            if (p.ph.phi2) cy_din <= p.cpu.din;
            else if (cy_first) cy_din <= 16'd0;
            if ((p.ph.phi1 || p.ph.phi2) && cy_ph_base != 8'hFF) cy_ph <= cy_ph_base + 8'd1;
            else cy_ph <= cy_ph_base;
        end
    end

    // GP9001 port: an accepted request, and a returned read (the outstanding request was a read).
    logic g_req, g_rsp, g_rd_pend, g_rsp_rd;
    assign g_req = p.gp_req && p.gp_ready;
    assign g_rsp = p.gp_rsp && p.gp_pop;
    always_ff @(posedge clk) begin
        if (reset) g_rd_pend <= 1'b0;
        else if (g_req) g_rd_pend <= !p.gp_write;
    end
    assign g_rsp_rd = g_rsp && g_rd_pend;

    // Previous-clock copies for the edge and change events.
    logic        v_q, oki_q, fm_q;
    logic        zi_q;
    logic [31:0] j_q;
    logic [15:0] rm_q, ol_q;
    always_ff @(posedge clk) begin
        v_q <= p.vint;
        oki_q <= p.oki_smp;
        fm_q <= p.fm_smp;
        zi_q <= p.z80.int_n;
        j_q <= {p.joy2, p.joy1};
        rm_q <= p.rom_miss;
        ol_q <= p.oki_late;
    end

    // TP-021's YM2151 /IRQ tap on the last clock, for the tick (its fall).
    logic        kq;
    always_ff @(posedge clk) kq <= p.mcu.irq;

    // The MCU's IORQ on the last clock, for the acknowledge's start (IORQ's fall with M1 low).
    logic        zq_q;
    always_ff @(posedge clk) zq_q <= p.z80.iorq_n;

    // The MCU's I/O cycle (IORQ low, M1 high): the enables in it so far (to 13) and whether it is external (A15-A7).
    logic        io_on, io_q, io_x;
    logic [3:0]  io_n;
    assign io_on = p.mcu.on && !p.z80.iorq_n && p.z80.m1_n;
    always_ff @(posedge clk) begin
        if (reset) io_q <= 1'b0;
        else io_q <= io_on;
    end
    always_ff @(posedge clk) begin
        if (reset || !io_on) io_n <= 4'd0;
        else if (ce_q[5] && io_n != 4'd13) io_n <= io_n + 4'd1;
    end
    always_ff @(posedge clk) begin
        if (io_on) io_x <= p.z80.addr[15:7] != 9'd0;
    end

    // ---- stage 2: every stream's event, its change flag, the time and the frame flags, registered together ----
    logic [63:0] m_e_s, m_e_now, cy_e_s, z_e_s, z_e_now;
    logic        m_ev_s, trig_s, b_s, s_ev_s, g_ev_s, g_drop_s, pix_s, aud_s, cy_ev_s, cy_held_s, z_ev_s;
    logic        vr_s, ir_s, jc_s, oki_s, fm_s, zf_s;
    logic [31:0] t_s, g_e_s, joy_s, set_s, joy34_s;
    logic [15:0] s_e_s, mono_s, dm_s, dl_s;
    logic [23:0] rgb_s;
    logic [7:0]  cy_ph_s;
    logic [18:0] vlg_s, ilg_s;
    logic [9:0]  owed_s;
    assign m_e_now = m68k_event(p.cpu);
    always_ff @(posedge clk) begin
        if (reset) begin
            trig_s <= 1'b0;
            b_s <= 1'b0;
        end else begin
            trig_s <= trig;
            b_s <= bound && !trig;
        end
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            m_e_s <= 64'd0;
            m_ev_s <= 1'b0;
        end else begin
            m_e_s <= m_e_now;
            m_ev_s <= m_e_now != m_e_s;
        end
    end
    assign z_e_now = z80_event(p.z80, {p.mcu.ext, p.mcu.rfsh, p.mcu.a_hi});
    always_ff @(posedge clk) begin
        if (reset) begin
            z_e_s <= 64'd0;
            z_ev_s <= 1'b0;
        end else begin
            z_e_s <= z_e_now;
            z_ev_s <= z_e_now != z_e_s;
        end
    end
    always_ff @(posedge clk) begin
        t_s <= r;
        s_ev_s <= p.snd_ev;
        s_e_s <= {p.snd_chip, p.snd_chip[3:1] == 3'd0 && p.snd_a0, 3'd0, p.snd_d};
        g_ev_s <= g_req || g_rsp_rd;
        g_drop_s <= g_req && g_rsp_rd;
        g_e_s <= g_req ? {5'd0, 1'b0, p.gp_write, p.gp_lanes, p.gp_off, 4'd0, p.gp_write ? p.gp_wdata : 16'd0}
                       : {5'd0, 1'b1, 1'b0, 2'b11, 3'd0, 4'd0, p.gp_rdata};
        pix_s <= pic_ce_q && pic_de_q;
        rgb_s <= pic_rgb_q;
        aud_s <= p.mono_upd;
        mono_s <= p.mono;
        cy_ev_s <= cy_end;
        cy_e_s <= {5'd0, cy_fc, cy_addr, cy_rw, 13'd0, cy_uds, cy_lds, cy_iack, cy_rw ? cy_din : cy_dout};
        cy_ph_s <= cy_ph;
        cy_held_s <= cy_held;
        vr_s <= p.vint && !v_q;
        vlg_s <= {p.line, p.g};
        ir_s <= cy_first && p.iack;
        ilg_s <= {p.line, p.g};
        jc_s <= {p.joy2, p.joy1} != j_q;
        joy_s <= {p.joy2, p.joy1};
        joy34_s <= {p.joy4, p.joy3};
        owed_s <= p.owed;
        oki_s <= p.oki_smp && !oki_q;
        fm_s <= p.fm_smp && !fm_q;
        zf_s <= zi_q && !p.z80.int_n;
        dm_s <= p.rom_miss - rm_q;
        dl_s <= p.oki_late - ol_q;
        set_s <= settings;
    end

    // Stage 2, TP-020's MCU: the taps live, an enable, a withheld enable, an acknowledge, an external I/O cycle's end.
    logic        on_s, mc_s, wh_s, ak_s, xl_ev_s;
    logic [3:0]  xl_s;
    always_ff @(posedge clk) begin
        on_s <= p.mcu.on;
        mc_s <= ce_q[5];
        wh_s <= p.mcu.on && ce_q[5] && !p.mcu.cen;
        ak_s <= p.mcu.on && zq_q && !p.z80.iorq_n && !p.z80.m1_n;
        xl_ev_s <= io_q && !io_on && io_x;
        xl_s <= io_n + 4'd2;
    end

    // Stage 2, TP-021: the YM2151's /IRQ fall (the tick) and an fm_ce enable.
    logic        kf_s, fe_s;
    always_ff @(posedge clk) begin
        kf_s <= p.mcu.irq && !kq;
        fe_s <= ce_q[2];
    end

    // ---- stage 3: per-frame CRCs and counts (wrapping, word 17's iack count saturating); a boundary opens a frame ----
    function automatic logic [31:0] step(input logic [31:0] h, input logic b, input logic ev, input logic [95:0] e);
        return ev ? crc32_msb96(b ? 32'd0 : h, e) : (b ? 32'd0 : h);
    endfunction
    function automatic logic [31:0] count(input logic [31:0] n, input logic b, input logic ev, input logic [31:0] top);
        return b ? {31'd0, ev} : ((n == top) ? n : n + {31'd0, ev});
    endfunction
    function automatic logic [31:0] add16(input logic [15:0] n, input logic b, input logic [15:0] d);
        return {16'd0, b ? d : n + d};
    endfunction

    logic        cy_iack_s, cy_ok_s, cy_prog_s;
    assign cy_iack_s = cy_e_s[16];
    assign cy_ok_s = cy_ev_s && !cy_iack_s && !cy_held_s;
    assign cy_prog_s = cy_ev_s && cy_e_s[57:56] == 2'b10;

    logic [31:0] h_m_t, h_m, h_s_t, h_s, h_g, h_pic, h_aud, h_cyc, n_m, fc2, h_z_t, h_z, n_z;
    logic [23:0] n_cyc;
    logic [19:0] tk_cnt, tk_sp;
    logic [15:0] n_g, n_okis, n_fms, n_len, n_fmw, n_adw, n_drop, n_jc, d_miss, d_late;
    logic [11:0] n_held;
    logic [9:0]  owed_mx;
    logic [7:0]  n_iack, len_max, n_tk;
    logic [18:0] irq_lg, iak_lg;
    logic        irq_seen, iak_seen;
    logic [23:1] pc_a;

    // Each stream's frame CRC.
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_m_t <= 32'd0;
        else h_m_t <= step(h_m_t, b_s, m_ev_s, {t_s, m_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_m <= 32'd0;
        else h_m <= step(h_m, b_s, m_ev_s, {32'd0, m_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_s_t <= 32'd0;
        else h_s_t <= step(h_s_t, b_s, s_ev_s, {t_s, 48'd0, s_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_s <= 32'd0;
        else h_s <= step(h_s, b_s, s_ev_s, {80'd0, s_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_g <= 32'd0;
        else h_g <= step(h_g, b_s, g_ev_s, {64'd0, g_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_pic <= 32'd0;
        else h_pic <= step(h_pic, b_s, pix_s, {72'd0, rgb_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_aud <= 32'd0;
        else h_aud <= step(h_aud, b_s, aud_s, {80'd0, mono_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_cyc <= 32'd0;
        else h_cyc <= step(h_cyc, b_s, cy_ev_s, {32'd0, cy_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_z_t <= 32'd0;
        else h_z_t <= step(h_z_t, b_s, z_ev_s, {t_s, z_e_s});
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) h_z <= 32'd0;
        else h_z <= step(h_z, b_s, z_ev_s, {32'd0, z_e_s});
    end

    // The frame's clock count, event counts and summed deltas.
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_m <= 32'd0;
        else n_m <= count(n_m, b_s, m_ev_s, 32'hFFFFFFFF);
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_z <= 32'd0;
        else n_z <= count(n_z, b_s, z_ev_s, 32'hFFFFFFFF);
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_tk <= 8'd0;
        else n_tk <= 8'(count({24'd0, n_tk}, b_s, zf_s, 32'h000000FF));
    end

    // Clocks since the last YM3812 interrupt assertion (saturating; all ones from the trigger, none seen yet).
    always_ff @(posedge clk) begin
        if (reset || trig_s) tk_cnt <= 20'hFFFFF;
        else if (zf_s) tk_cnt <= 20'd1;
        else if (tk_cnt != 20'hFFFFF) tk_cnt <= tk_cnt + 20'd1;
    end

    // The spacing taken at the frame's last assertion so far, 0 until the frame has one.
    always_ff @(posedge clk) begin
        if (reset || trig_s) tk_sp <= 20'd0;
        else if (zf_s) tk_sp <= tk_cnt;
        else if (b_s) tk_sp <= 20'd0;
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) fc2 <= 32'd0;
        else fc2 <= b_s ? 32'd1 : fc2 + 32'd1;
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_cyc <= 24'd0;
        else n_cyc <= 24'(count({8'd0, n_cyc}, b_s, cy_ev_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_iack <= 8'd0;
        else n_iack <= 8'(count({24'd0, n_iack}, b_s, cy_ev_s && cy_iack_s, 32'h000000FF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_len <= 16'd0;
        else n_len <= 16'(count({16'd0, n_len}, b_s, cy_ok_s && cy_ph_s != 8'd5, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_held <= 12'd0;
        else n_held <= 12'(count({20'd0, n_held}, b_s, cy_ev_s && cy_held_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_g <= 16'd0;
        else n_g <= 16'(count({16'd0, n_g}, b_s, g_ev_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_drop <= 16'd0;
        else n_drop <= 16'(count({16'd0, n_drop}, b_s, g_drop_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_fmw <= 16'd0;
        else n_fmw <= 16'(count({16'd0, n_fmw}, b_s, s_ev_s && s_e_s[15:13] == 3'd0, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_adw <= 16'd0;
        else n_adw <= 16'(count({16'd0, n_adw}, b_s, s_ev_s && s_e_s[15:13] == 3'd1, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_okis <= 16'd0;
        else n_okis <= 16'(count({16'd0, n_okis}, b_s, oki_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_fms <= 16'd0;
        else n_fms <= 16'(count({16'd0, n_fms}, b_s, fm_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_jc <= 16'd0;
        else n_jc <= 16'(count({16'd0, n_jc}, b_s, jc_s, 32'hFFFFFFFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) d_miss <= 16'd0;
        else d_miss <= 16'(add16(d_miss, b_s, dm_s));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) d_late <= 16'd0;
        else d_late <= 16'(add16(d_late, b_s, dl_s));
    end

    // The frame's longest clean cycle in phases and most phases owed.
    always_ff @(posedge clk) begin
        if (reset || trig_s) begin
            {owed_mx, len_max} <= '0;
        end else begin
            len_max <= (b_s || (cy_ok_s && cy_ph_s > len_max)) ? (cy_ok_s ? cy_ph_s : 8'd0) : len_max;
            owed_mx <= (b_s || owed_s > owed_mx) ? owed_s : owed_mx;
        end
    end

    // The address of the frame's last program-space cycle.
    always_ff @(posedge clk) begin
        if (reset || trig_s) pc_a <= 23'd0;
        else pc_a <= cy_prog_s ? cy_e_s[55:33] : (b_s ? 23'd0 : pc_a);
    end

    // The frame's first vint rise and first interrupt-acknowledge AS fall: {L, g}, all ones if none.
    always_ff @(posedge clk) begin
        if (reset || trig_s) begin
            {irq_seen, iak_seen} <= 2'b00;
            {irq_lg, iak_lg} <= '1;
        end else begin
            if (b_s) begin
                irq_seen <= vr_s;
                irq_lg <= vr_s ? vlg_s : '1;
            end else if (vr_s && !irq_seen) begin
                irq_seen <= 1'b1;
                irq_lg <= vlg_s;
            end
            if (b_s) begin
                iak_seen <= ir_s;
                iak_lg <= ir_s ? ilg_s : '1;
            end else if (ir_s && !iak_seen) begin
                iak_seen <= 1'b1;
                iak_lg <= ilg_s;
            end
        end
    end

    // ---- stage 3, TP-020's MCU (all 0 off board 3): words 19-21, 27 and 30's upper fields ----
    logic [12:0] n_wh;
    logic [7:0]  n_ak, gp_n, gp_g, da_min, ad_min;
    logic [3:0]  xl_min, xl_max;
    logic        ym_s, da_ev, ad_ev, gp_open, gp_a0, lt_open, lat_ev;
    logic [11:0] lt_n, lt_g, lat_max;

    // (a) The frame's withheld enables (refresh) and (d) its INT0 acknowledges, saturating.
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_wh <= 13'd0;
        else n_wh <= 13'(count({19'd0, n_wh}, b_s, wh_s, 32'h00001FFF));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_ak <= 8'd0;
        else n_ak <= 8'(count({24'd0, n_ak}, b_s, ak_s, 32'h000000FF));
    end

    // (b) The frame's shortest and longest external I/O cycle in states, 0 if none.
    always_ff @(posedge clk) begin
        if (reset || trig_s) xl_min <= 4'd0;
        else if (b_s) xl_min <= xl_ev_s ? xl_s : 4'd0;
        else if (xl_ev_s && (xl_min == 4'd0 || xl_s < xl_min)) xl_min <= xl_s;
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) xl_max <= 4'd0;
        else if (b_s) xl_max <= xl_ev_s ? xl_s : 4'd0;
        else if (xl_ev_s && xl_s > xl_max) xl_max <= xl_s;
    end

    // (c) A YM3812 write, the enables since the last one (to 255), and the pair it closes with that write's A0.
    assign ym_s = on_s && s_ev_s && s_e_s[15:12] == 4'd1;
    assign gp_g = (gp_n == 8'hFF) ? 8'hFF : gp_n + {7'd0, mc_s};
    assign da_ev = ym_s && gp_open && gp_a0 && !s_e_s[11];
    assign ad_ev = ym_s && gp_open && !gp_a0 && s_e_s[11];
    always_ff @(posedge clk) begin
        if (reset || trig_s || ym_s) gp_n <= 8'd0;
        else if (mc_s && gp_n != 8'hFF) gp_n <= gp_n + 8'd1;
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) {gp_open, gp_a0} <= 2'b00;
        else if (ym_s) {gp_open, gp_a0} <= {1'b1, s_e_s[11]};
    end

    // (c) The frame's least data-to-next-address and address-to-data gaps in states, all ones if none (0 off board 3).
    always_ff @(posedge clk) begin
        if (reset) da_min <= 8'd0;
        else if (trig_s) da_min <= {8{on_s}};
        else if (b_s) da_min <= da_ev ? gp_g : {8{on_s}};
        else if (da_ev && gp_g < da_min) da_min <= gp_g;
    end
    always_ff @(posedge clk) begin
        if (reset) ad_min <= 8'd0;
        else if (trig_s) ad_min <= {8{on_s}};
        else if (b_s) ad_min <= ad_ev ? gp_g : {8{on_s}};
        else if (ad_ev && gp_g < ad_min) ad_min <= gp_g;
    end

    // (d) The enables since the latest /INT fall not yet acknowledged (to 4,095), and whether one is open.
    assign lt_g = (lt_n == 12'hFFF) ? 12'hFFF : lt_n + {11'd0, mc_s};
    assign lat_ev = ak_s && lt_open;
    always_ff @(posedge clk) begin
        if (reset || trig_s || (on_s && zf_s)) lt_n <= 12'd0;
        else if (mc_s && lt_n != 12'hFFF) lt_n <= lt_n + 12'd1;
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) lt_open <= 1'b0;
        else if (on_s && zf_s) lt_open <= 1'b1;
        else if (ak_s) lt_open <= 1'b0;
    end

    // (d) The frame's longest /INT-to-acknowledge latency in states, 0 if none.
    always_ff @(posedge clk) begin
        if (reset || trig_s) lat_max <= 12'd0;
        else if (b_s) lat_max <= lat_ev ? lt_g : 12'd0;
        else if (lat_ev && lt_g > lat_max) lat_max <= lt_g;
    end

    // ---- stage 3, TP-021 (read only through b21's overrides): the YM2151 tick, its service, the spinner cycles ----
    logic [7:0]  n_k, ka, d_sp1, d_sp2;
    logic [19:0] k_cnt, k_ce, k_sp;
    logic [11:0] k_ln, k_lg, k_lat;
    logic        k_open, k15, kl_ev, sp1_ev, sp2_ev, c1c_ev;
    logic [1:0]  n_sp1, n_sp2;
    logic [3:0]  n_1c;

    // The frame's ticks (/IRQ falls), saturating.
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_k <= 8'd0;
        else n_k <= 8'(count({24'd0, n_k}, b_s, kf_s, 32'h000000FF));
    end

    // fm_ce enables since the last tick, this clock's included (saturating; all ones from the trigger, none seen yet).
    assign k_ce = (k_cnt == 20'hFFFFF) ? 20'hFFFFF : k_cnt + {19'd0, fe_s};
    always_ff @(posedge clk) begin
        if (reset || trig_s) k_cnt <= 20'hFFFFF;
        else k_cnt <= kf_s ? 20'd0 : k_ce;
    end

    // The spacing in fm_ce taken at the frame's last tick so far, 0 until the frame has one.
    always_ff @(posedge clk) begin
        if (reset || trig_s) k_sp <= 20'd0;
        else if (kf_s) k_sp <= k_ce;
        else if (b_s) k_sp <= 20'd0;
    end

    // The YM2151's last address byte (a chip-0 write with A0 = 0), and the service write: 0x15 to register 0x14.
    always_ff @(posedge clk) begin
        if (reset || trig_s) ka <= 8'd0;
        else if (s_ev_s && s_e_s[15:11] == 5'd0) ka <= s_e_s[7:0];
    end
    assign k15 = s_ev_s && s_e_s[15:11] == 5'b00001 && s_e_s[7:0] == 8'h15 && ka == 8'h14;

    // The MCU enables since the latest tick not yet serviced (to 4,095), and whether one is open.
    assign k_lg = (k_ln == 12'hFFF) ? 12'hFFF : k_ln + {11'd0, mc_s};
    assign kl_ev = k15 && k_open;
    always_ff @(posedge clk) begin
        if (reset || trig_s || kf_s) k_ln <= 12'd0;
        else if (mc_s && k_ln != 12'hFFF) k_ln <= k_ln + 12'd1;
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) k_open <= 1'b0;
        else if (kf_s) k_open <= 1'b1;
        else if (k15) k_open <= 1'b0;
    end

    // The frame's longest tick-to-service latency in MCU states, 0 if none.
    always_ff @(posedge clk) begin
        if (reset || trig_s) k_lat <= 12'd0;
        else if (b_s) k_lat <= kl_ev ? k_lg : 12'd0;
        else if (kl_ev && k_lg > k_lat) k_lat <= k_lg;
    end

    // The 68000's completed cycles: spinner reads at 0x100000/1 (P1) and 0x040000/1 (P2), LDS writes at 0x1C0001.
    assign sp1_ev = cy_ev_s && !cy_iack_s && cy_e_s[55:33] == 23'h08_0000 && cy_e_s[32];
    assign sp2_ev = cy_ev_s && !cy_iack_s && cy_e_s[55:33] == 23'h02_0000 && cy_e_s[32];
    assign c1c_ev = cy_ev_s && !cy_iack_s && cy_e_s[55:33] == 23'h0E_0000 && !cy_e_s[32] && cy_e_s[17];

    // The frame's spinner reads and 0x1C0001 writes, saturating.
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_sp1 <= 2'd0;
        else n_sp1 <= 2'(count({30'd0, n_sp1}, b_s, sp1_ev, 32'd3));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_sp2 <= 2'd0;
        else n_sp2 <= 2'(count({30'd0, n_sp2}, b_s, sp2_ev, 32'd3));
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) n_1c <= 4'd0;
        else n_1c <= 4'(count({28'd0, n_1c}, b_s, c1c_ev, 32'd15));
    end

    // The delta (read data D7-D0) of the frame's last read of each spinner, 0 if none.
    always_ff @(posedge clk) begin
        if (reset || trig_s) d_sp1 <= 8'd0;
        else if (b_s) d_sp1 <= sp1_ev ? cy_e_s[7:0] : 8'd0;
        else if (sp1_ev) d_sp1 <= cy_e_s[7:0];
    end
    always_ff @(posedge clk) begin
        if (reset || trig_s) d_sp2 <= 8'd0;
        else if (b_s) d_sp2 <= sp2_ev ? cy_e_s[7:0] : 8'd0;
        else if (sp2_ev) d_sp2 <= cy_e_s[7:0];
    end

    // The record the next boundary closes (words 10 and 11: the rwmon latches one probe clock after the boundary).
    logic [31:0] rv [32];
    always_comb begin
        rv[0] = h_m_t;
        rv[1] = h_m;
        rv[2] = h_z_t;
        rv[3] = h_z;
        rv[4] = h_s_t;
        rv[5] = h_g;
        rv[6] = n_m;
        rv[7] = n_z;
        rv[8] = h_pic;
        rv[9] = fc2;
        rv[10] = p.rw_w10;
        rv[11] = p.rw_w11;
        rv[12] = {n_okis, n_fms};
        rv[13] = {n_tk, 5'd0, irq_lg};
        rv[14] = h_aud;
        rv[15] = t_s;
        rv[16] = h_cyc;
        rv[17] = {n_iack, n_cyc};
        rv[18] = h_s;
        rv[19] = {da_min, ad_min, n_g};
        rv[20] = {n_len, len_max, xl_max, xl_min};
        rv[21] = {n_wh, iak_lg};
        rv[22] = {owed_s, owed_mx, n_held};
        rv[23] = {n_fmw, n_adw};
        rv[24] = joy_s;
        rv[25] = {n_drop, n_jc};
        rv[26] = {d_miss, d_late};
        rv[27] = {n_ak, pc_a, 1'b0};
        rv[28] = set_s;
        rv[29] = joy34_s;
        rv[30] = {lat_max, tk_sp};
        rv[31] = 32'd0;
        // TP-021: the YM2151 tick, its fm_ce spacing and service latency; the spinners in 19-20's MCU halves (L-A)
        if (b21) begin
            rv[13][31:24] = n_k;
            rv[19][31:16] = {d_sp1, d_sp2};
            rv[20][7:0] = {n_sp1, n_sp2, n_1c};
            rv[30] = {k_lat, k_sp};
        end
    end

    // Frames since the trigger (the index of the record the next boundary closes).
    logic [31:0] frame2;
    always_ff @(posedge clk) begin
        if (reset || trig_s) frame2 <= 32'd0;
        else if (b_s) frame2 <= frame2 + 32'd1;
    end

    // The format 2 snapshot at a boundary: the record, its frame, whether it falls in the DBG0 window and its slot.
    logic [31:0] rec2 [32];
    logic [31:0] rec2_k, rel2;
    logic        win2;
    logic [8:0]  slot2;
    assign rel2 = frame2 - start_f;
    always_ff @(posedge clk) begin
        if (b_s && f2) begin
            for (int k = 0; k < 32; k++) rec2[k] <= rv[k];
            rec2_k <= frame2;
            win2 <= frame2 >= start_f && rel2 < {23'd0, NREC};
            slot2 <= rel2[8:0];
        end
    end

    // The block summary over a block's records, folded at each snapshot (the first record of a block starts it).
    // Flags {fault, late or skipped line, phases owed at the boundary, M6295 late start, dropped event}, least margins.
    function automatic logic [31:0] blk_fold(input logic [4:0] acc_fl, input logic [12:0] acc_spr,
                                             input logic [12:0] acc_tile, input logic first, input logic [4:0] fl,
                                             input logic [12:0] spr, input logic [12:0] tile);
        if (first) return {fl, 1'b0, spr, tile};
        return {acc_fl | fl, 1'b0, (spr < acc_spr) ? spr : acc_spr, (tile < acc_tile) ? tile : acc_tile};
    endfunction
    logic [31:0] blk_sum;
    logic [4:0]  blk_fl;
    assign blk_fl = {|rv[11][31:29], rv[10] != 32'd0, rv[22][31:22] != 10'd0, rv[26][15:0] != 16'd0,
                     rv[25][31:16] != 16'd0};
    always_ff @(posedge clk) begin
        if (reset) blk_sum <= 32'd0;
        else if (b_s && f2) blk_sum <= blk_fold(blk_sum[31:27], blk_sum[25:13], blk_sum[12:0], frame2[5:0] == 6'd0,
                                                blk_fl, rv[11][28:16], rv[11][12:0]);
    end

    // DBG0 writer: one word per clock from the pending source, the header first.
    wsrc_e       wsrc, wsrc_d;
    logic [4:0]  wi;
    logic        hdr_pend, rec_pend, rec2_pend, rb_pend, fr_pend;
    logic        take_hdr, take_rec, take_rec2, take_rb, take_fr, rec_end, rec_end2;
    logic        we;
    logic [13:0] wa;
    logic [31:0] wd, chk;

    // Which pending source the idle writer takes, in priority order, and the end of a record.
    assign take_hdr = wsrc == W_IDLE && hdr_pend;
    assign take_rec = wsrc == W_IDLE && !hdr_pend && rec_pend;
    assign take_rec2 = wsrc == W_IDLE && !hdr_pend && !rec_pend && rec2_pend;
    assign take_rb = wsrc == W_IDLE && !hdr_pend && !rec_pend && !rec2_pend && rb_pend;
    assign take_fr = wsrc == W_IDLE && !hdr_pend && !rec_pend && !rec2_pend && !rb_pend && fr_pend;
    assign rec_end = wsrc == W_REC && wi == 5'd15;
    assign rec_end2 = wsrc == W_REC2 && wi == 5'd31;

    // Next writer state: the taken source, then back to idle after its last word.
    always_comb begin
        wsrc_d = wsrc;
        case (wsrc)
            W_IDLE: begin
                if (take_hdr) wsrc_d = W_HDR;
                else if (take_rec) wsrc_d = W_REC;
                else if (take_rec2) wsrc_d = W_REC2;
                else if (take_rb) wsrc_d = W_RB;
                else if (take_fr) wsrc_d = W_FR;
            end
            W_HDR:   if (wi == (f2 ? 5'd18 : 5'd10)) wsrc_d = W_IDLE;
            W_REC:   if (rec_end) wsrc_d = W_IDLE;
            W_REC2:  if (rec_end2) wsrc_d = W_IDLE;
            W_RB:    if (wi == 5'd2) wsrc_d = W_IDLE;
            W_FR:    if (wi == (f2 ? 5'd2 : 5'd0)) wsrc_d = W_IDLE;
            default: wsrc_d = W_IDLE;
        endcase
    end

    // Writer state register.
    always_ff @(posedge clk) begin
        if (reset) wsrc <= W_IDLE;
        else wsrc <= wsrc_d;
    end

    // Word index within the source being written.
    always_ff @(posedge clk) begin
        if (reset || wsrc == W_IDLE) wi <= 5'd0;
        else wi <= wi + 5'd1;
    end

    // Pending sources: set by their event, cleared when the writer takes them (a take wins).
    always_ff @(posedge clk) begin
        if (reset || take_hdr) hdr_pend <= 1'b0;
        else if (trig) hdr_pend <= 1'b1;
    end
    always_ff @(posedge clk) begin
        if (reset || take_rec) rec_pend <= 1'b0;
        else if (bound && !f2) rec_pend <= 1'b1;
    end
    always_ff @(posedge clk) begin
        if (reset || take_rec2) rec2_pend <= 1'b0;
        else if (b_s && f2) rec2_pend <= 1'b1;
    end
    always_ff @(posedge clk) begin
        if (reset || take_rb) rb_pend <= 1'b0;
        else if (rb_done) rb_pend <= 1'b1;
    end
    always_ff @(posedge clk) begin
        if (reset || take_fr) fr_pend <= 1'b0;
        else if (rec_end || rec_end2) fr_pend <= 1'b1;
    end

    // The record check: crc32_msb96 from 0 over {64'd0, word k} for words 0-30, as they are written.
    always_ff @(posedge clk) begin
        if (wsrc != W_REC2) chk <= 32'd0;
        else if (wi != 5'd31) chk <= crc32_msb96(chk, {64'd0, rec2[wi]});
    end

    // Records written to DBG0, and blocks written to DBG5, since the trigger.
    logic [31:0] wr_n, blk_n;
    logic        blk_done;
    assign blk_done = rec_end2 && rec2_k[5:0] == 6'd63 && rec2_k[31:17] == 15'd0;
    always_ff @(posedge clk) begin
        if (reset || trig_s) begin
            wr_n <= 32'd0;
            blk_n <= 32'd0;
        end else begin
            if (rec_end2 && win2) wr_n <= wr_n + 32'd1;
            if (blk_done) blk_n <= blk_n + 32'd1;
        end
    end

    // DBG0 write port: the word and its address for the source being written.
    always_ff @(posedge clk) begin
        if (reset) we <= 1'b0;
        else we <= wsrc == W_HDR || wsrc == W_REC || wsrc == W_RB || wsrc == W_FR || (wsrc == W_REC2 && win2);
    end
    always_ff @(posedge clk) begin
        case (wsrc)
            W_HDR: begin
                wa <= {9'd0, wi};
                wd <= hdr_w[wi];
            end
            W_REC: begin
                wa <= 14'd64 + {1'b0, rec_frame, wi[3:0]};
                wd <= rec_w[wi[3:0]];
            end
            W_REC2: begin
                wa <= 14'd64 + {slot2, wi};
                wd <= (wi == 5'd31) ? chk : rec2[wi];
            end
            W_RB: begin
                wa <= (wi == 5'd0) ? 14'd7 : (wi == 5'd1) ? 14'd8 : 14'd10;
                wd <= (wi == 5'd0) ? rb_a : (wi == 5'd1) ? rb_b : rb_runs;
            end
            W_FR: begin
                if (!f2) begin
                    wa <= 14'd5;
                    wd <= {23'd0, rec_frame + 9'd1};
                end else begin
                    wa <= (wi == 5'd0) ? 14'd5 : (wi == 5'd1) ? 14'd14 : 14'd15;
                    wd <= (wi == 5'd0) ? wr_n : (wi == 5'd1) ? frame2 : blk_n;
                end
            end
            default: ;
        endcase
    end

    // DBG5: each block's chain CRC over its 64 record checks, then its summary, written when its last record is done.
    typedef enum logic [1:0] {B5_IDLE = 2'd0, B5_CRC = 2'd1, B5_SUM = 2'd2} b5_e;
    logic [31:0] blk_crc, wd5;
    b5_e         b5_st, b5_d;
    logic [10:0] b5_idx;
    logic        we5;
    logic [11:0] wa5;
    always_ff @(posedge clk) begin
        if (reset || trig_s) blk_crc <= 32'd0;
        else if (rec_end2) blk_crc <= crc32_msb96(rec2_k[5:0] == 6'd0 ? 32'd0 : blk_crc, {64'd0, chk});
    end

    // Next DBG5 writer state: the chain CRC at a block's end, its summary on the next clock, then idle.
    always_comb begin
        b5_d = B5_IDLE;
        if (blk_done) b5_d = B5_CRC;
        else begin
            case (b5_st)
                B5_CRC:  b5_d = B5_SUM;
                default: b5_d = B5_IDLE;
            endcase
        end
    end

    // DBG5 writer state register.
    always_ff @(posedge clk) begin
        if (reset) b5_st <= B5_IDLE;
        else b5_st <= b5_d;
    end
    always_ff @(posedge clk) begin
        if (blk_done) b5_idx <= rec2_k[16:6];
    end
    always_ff @(posedge clk) begin
        if (reset) we5 <= 1'b0;
        else we5 <= b5_st != 2'd0;
    end
    always_ff @(posedge clk) begin
        wa5 <= {b5_idx, b5_st == 2'd2};
        wd5 <= (b5_st == 2'd2) ? blk_sum : blk_crc;
    end

    // The run state for the bench: the live record words, then the counters and flags.
    always_comb begin
        case (st_index)
            6'd32:   st_out = r;
            6'd33:   st_out = frame2;
            6'd34:   st_out = blk_n;
            6'd35:   st_out = wr_n;
            6'd36:   st_out = start_f;
            6'd37:   st_out = {28'd0, pl3, f2, recording, boot_hold};
            6'd38:   st_out = blk_crc;
            6'd39:   st_out = blk_sum;
            6'd40:   st_out = settings;
            default: st_out = st_index[5] ? 32'd0 : rv[st_index[4:0]];
        endcase
    end

    // Input player: DBG2 entries of two words, {frame, controller 1} then {controller 3, controller 2}, in frame order;
    // with DBG1 bit 4 at the trigger, three words, {frame, controller 1}, {controller 3, controller 2}, {0, controller 4}.
    typedef enum logic [2:0] {P_RD0, P_W0, P_RD1, P_W1, P_RD2, P_W2} pstate_e;
    pstate_e     pst, pst_d;
    logic [11:0] pl_base, pl_addr;
    logic [31:0] pl_q, pl_w1;
    logic [15:0] pl_frame, pl_c1, cur_frame;
    logic        pl_due, pl_last, pl3;
    logic        set0_q;
    // Frames from the trigger, recorded or not.
    always_ff @(posedge clk) begin
        if (reset || trig) cur_frame <= 16'd0;
        else if (vrise) cur_frame <= cur_frame + 16'd1;
    end

    // The entry size for the running recording, latched at the trigger: three words when DBG1 bit 4 is set.
    always_ff @(posedge clk) begin
        if (reset) pl3 <= 1'b0;
        else if (trig) pl3 <= settings[4];
    end

    // The entry limit: 2,047 two-word entries (words 4,094-4,095 never apply), or 1,365 three-word entries.
    assign pl_last = pl3 ? pl_base == 12'd4095 : pl_base == 12'd4094;

    // The held entry is due: its last word on the RAM output, not the end marker, its frame reached, below the limit.
    assign pl_due = (pl3 ? pst == P_W2 : pst == P_W1) && pl_frame != 16'hFFFF && pl_frame <= cur_frame && !pl_last;

    // DBG2 word address: the entry's first word, then its second, then (three-word entries) its third.
    assign pl_addr = pl_base + ((pst == P_RD2 || pst == P_W2) ? 12'd2 : (pst == P_RD1 || pst == P_W1) ? 12'd1 : 12'd0);

    // Next player state: each word's address waits one clock of RAM read, then the word is taken.
    always_comb begin
        pst_d = pst;
        case (pst)
            P_RD0:   pst_d = P_W0;
            P_W0:    pst_d = P_RD1;
            P_RD1:   pst_d = P_W1;
            P_W1:    if (pl3) pst_d = P_RD2;
                     else if (pl_due) pst_d = P_RD0;
            P_RD2:   pst_d = P_W2;
            P_W2:    if (pl_due) pst_d = P_RD0;
            default: pst_d = P_RD0;
        endcase
    end

    // Player state register.
    always_ff @(posedge clk) begin
        if (reset || trig) pst <= P_RD0;
        else pst <= pst_d;
    end

    // Word 0 held while word 1 is read.
    always_ff @(posedge clk) begin
        if (pst == P_W0) {pl_frame, pl_c1} <= pl_q;
    end

    // Word 1 of a three-word entry held while word 2 is read.
    always_ff @(posedge clk) begin
        if (pst == P_W1) pl_w1 <= pl_q;
    end

    // Player step: a due entry gives its controller words, then the next entry is read.
    always_ff @(posedge clk) begin
        if (reset || trig) begin
            pl_base <= 12'd0;
            player <= 16'd0;
            player2 <= 16'd0;
            player3 <= 16'd0;
            player4 <= 16'd0;
        end else if (pl_due) begin
            pl_base <= pl_base + (pl3 ? 12'd3 : 12'd2);
            player <= pl_c1;
            player2 <= pl3 ? pl_w1[15:0] : pl_q[15:0];
            if (pl3) begin
                player3 <= pl_w1[31:16];
                player4 <= pl_q[15:0];
            end
        end
    end

    // TP-021's spinners: two-word entries' controller 3 field holds {P2, P1} signed deltas, held to the next entry.
    logic [7:0]  s1_h, s2_h, ds_q, ds_d, d1;
    logic [31:0] ds_w;
    logic [15:0] ds_f;
    logic        pl_ds, pl_hold, sp_arm, sp_go;
    always_ff @(posedge clk) begin
        if (reset || trig) {s2_h, s1_h} <= 16'd0;
        else if (pl_due && !pl3) {s2_h, s1_h} <= pl_q[31:16];
    end

    // DBG1 bit 5 at the trigger: P1's delta from the dense stream in DBG7 instead.
    always_ff @(posedge clk) begin
        if (reset) pl_ds <= 1'b0;
        else if (trig) pl_ds <= settings[5];
    end

    // DBG7: one byte a frame, four a word; the next frame's byte is read during this one and held at the boundary.
    assign ds_f = cur_frame + 16'd1;
    assign ds_q = ds_w[{ds_f[1:0], 3'd0} +: 8];
    always_ff @(posedge clk) begin
        if (reset || trig) ds_d <= 8'd0;
        else if (vrise) ds_d <= ds_f[15] ? 8'd0 : ds_q;
    end

    // The update, armed at each boundary, made once no entry due there is left.
    assign pl_hold = pl3 ? pst == P_W2 : pst == P_W1;
    assign sp_go = sp_arm && pl_hold && !pl_due;
    assign d1 = pl_ds ? ds_d : s1_h;
    always_ff @(posedge clk) begin
        if (reset || trig) sp_arm <= 1'b0;
        else if (vrise) sp_arm <= 1'b1;
        else if (sp_go) sp_arm <= 1'b0;
    end

    // A non-zero delta flips the player's toggle and is presented with it.
    always_ff @(posedge clk) begin
        if (reset || trig) spin1 <= 9'd0;
        else if (sp_go && d1 != 8'd0) spin1 <= {!spin1[8], d1};
    end
    always_ff @(posedge clk) begin
        if (reset || trig) spin2 <= 9'd0;
        else if (sp_go && s2_h != 8'd0) spin2 <= {!spin2[8], s2_h};
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            set0_q <= 1'b0;
            rb_start <= 1'b0;
        end else begin
            set0_q <= settings[0];
            rb_start <= settings[0] && !set0_q;
        end
    end

    // Settings: DBG1 word 0 read at every VBLANK rise; a value applies once two consecutive reads agree (H24).
    logic [31:0] set_prev;
    always_ff @(posedge clk) begin
        if (reset) begin
            set_prev <= 32'd0;
            settings <= 32'd0;
        end else if (vrise) begin
            set_prev <= set_ram;
            if (set_ram == set_prev) settings <= set_ram;
        end
    end

    // The JTAG-visible RAMs (In-System Memory Content Editor): records, settings, input table, block CRCs, P1's stream.
    /* verilator lint_off PINCONNECTEMPTY */
    altsyncram #(
        .operation_mode("SINGLE_PORT"), .width_a(32), .widthad_a(14), .numwords_a(16384), .outdata_reg_a("UNREGISTERED"),
        .ram_block_type("M10K"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
        .lpm_hint("ENABLE_RUNTIME_MOD=YES,INSTANCE_NAME=DBG0"), .power_up_uninitialized("FALSE")
    ) dbg0 (.clock0(clk), .address_a(wa), .data_a(wd), .wren_a(we), .q_a());
    altsyncram #(
        .operation_mode("SINGLE_PORT"), .width_a(32), .widthad_a(4), .numwords_a(16), .outdata_reg_a("UNREGISTERED"),
        .ram_block_type("M10K"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
        .lpm_hint("ENABLE_RUNTIME_MOD=YES,INSTANCE_NAME=DBG1"), .power_up_uninitialized("FALSE")
    ) dbg1 (.clock0(clk), .address_a({3'd0, d1_sel}), .data_a(32'd0), .wren_a(1'b0), .q_a(d1_q));
    altsyncram #(
        .operation_mode("SINGLE_PORT"), .width_a(32), .widthad_a(12), .numwords_a(4096), .outdata_reg_a("UNREGISTERED"),
        .ram_block_type("M10K"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
        .lpm_hint("ENABLE_RUNTIME_MOD=YES,INSTANCE_NAME=DBG2"), .power_up_uninitialized("FALSE")
    ) dbg2 (.clock0(clk), .address_a(pl_addr), .data_a(32'd0), .wren_a(1'b0), .q_a(pl_q));
    altsyncram #(
        .operation_mode("SINGLE_PORT"), .width_a(32), .widthad_a(12), .numwords_a(4096), .outdata_reg_a("UNREGISTERED"),
        .ram_block_type("M10K"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
        .lpm_hint("ENABLE_RUNTIME_MOD=YES,INSTANCE_NAME=DBG5"), .power_up_uninitialized("FALSE")
    ) dbg5 (.clock0(clk), .address_a(wa5), .data_a(wd5), .wren_a(we5), .q_a());
    altsyncram #(
        .operation_mode("SINGLE_PORT"), .width_a(32), .widthad_a(13), .numwords_a(8192), .outdata_reg_a("UNREGISTERED"),
        .ram_block_type("M10K"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
        .lpm_hint("ENABLE_RUNTIME_MOD=YES,INSTANCE_NAME=DBG7"), .power_up_uninitialized("FALSE")
    ) dbg7 (.clock0(clk), .address_a(ds_f[14:2]), .data_a(32'd0), .wren_a(1'b0), .q_a(ds_w));
    /* verilator lint_on PINCONNECTEMPTY */
endmodule

`default_nettype wire
