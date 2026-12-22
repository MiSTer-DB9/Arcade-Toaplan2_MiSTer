// SPDX-License-Identifier: GPL-3.0-or-later
// Debug build only: the board's probe for the recorder's format 2, combinational only (no state, so no state port).
// The top and the board bench both instantiate it, so the taps are wired one way in both (PHASE3_TRUXTON2_PLAN 5q).
`default_nettype none

module t2_probe
    import t2_probe_pkg::*;
(
    input  tp024_taps_t  taps,          // t2_board `probe`: the 68000's pins and phases, iack, sample points
    input  logic [9:0]   repay_owed,    // t2_board
    input  logic         snd_ev,
    input  logic [3:0]   snd_ev_chip,
    input  logic         snd_ev_a0,
    input  logic [7:0]   snd_ev_d,
    input  logic         bank_ev,       // t2_board: TP-033's bank latch written, one clock, never with snd_ev
    input  logic [7:0]   bank_ev_d,
    input  logic         gp_req_valid,  // the GP9001 CPU port between the board and t2_gp9001
    input  logic         gp_req_ready,
    input  logic         gp_req_write,
    input  logic [3:1]   gp_req_off,
    input  logic [1:0]   gp_req_lanes,
    input  logic [15:0]  gp_req_data,
    input  logic         gp_rsp_valid,
    input  logic         gp_rsp_ready,
    input  logic [15:0]  gp_rsp_data,
    input  logic         vint,          // t2_gp9001
    input  logic [8:0]   line,
    input  logic [9:0]   g,
    input  logic [31:0]  rw_w10,
    input  logic [31:0]  rw_w11,
    input  logic [15:0]  mono,          // t2_board's audio
    input  logic         mono_upd,
    input  logic [15:0]  ctl_joy1,      // the controller words t2_controls receives
    input  logic [15:0]  ctl_joy2,
    input  logic [15:0]  ctl_joy3,
    input  logic [15:0]  ctl_joy4,
    input  logic [15:0]  rom_miss,      // t2_board counters
    input  logic [15:0]  oki_late,
    input  z80_probe_t   z80_taps,      // t2_board `z80_probe`: TP-025's Z80 pins
    input  mcu_probe_t   mcu_taps,      // t2_board `mcu_probe`: TP-020's MCU taps
    output board_probe_t probe
);
    // the struct, field by field; a bank latch write is a sound event of chip 3
    always_comb begin
        probe.cpu      = taps.cpu;
        probe.ph       = taps.ph;
        probe.iack     = taps.iack;
        probe.owed     = repay_owed;
        probe.snd_ev   = snd_ev || bank_ev;
        probe.snd_chip = bank_ev ? 4'd3 : snd_ev_chip;
        probe.snd_a0   = !bank_ev && snd_ev_a0;
        probe.snd_d    = bank_ev ? bank_ev_d : snd_ev_d;
        probe.gp_req   = gp_req_valid;
        probe.gp_ready = gp_req_ready;
        probe.gp_write = gp_req_write;
        probe.gp_off   = gp_req_off;
        probe.gp_lanes = gp_req_lanes;
        probe.gp_wdata = gp_req_data;
        probe.gp_rsp   = gp_rsp_valid;
        probe.gp_pop   = gp_rsp_ready;
        probe.gp_rdata = gp_rsp_data;
        probe.vint     = vint;
        probe.line     = line;
        probe.g        = g;
        probe.rw_w10   = rw_w10;
        probe.rw_w11   = rw_w11;
        probe.oki_smp  = taps.oki_smp;
        probe.fm_smp   = taps.fm_smp;
        probe.mono_upd = mono_upd;
        probe.mono     = mono;
        probe.joy1     = ctl_joy1;
        probe.joy2     = ctl_joy2;
        probe.joy3     = ctl_joy3;
        probe.joy4     = ctl_joy4;
        probe.rom_miss = rom_miss;
        probe.oki_late = oki_late;
        probe.z80      = z80_taps;
        probe.mcu      = mcu_taps;
    end
endmodule

`default_nettype wire
