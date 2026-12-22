// SPDX-License-Identifier: GPL-3.0-or-later
// Debug build only: the board taps the recorder's format 2 reads (PHASE3_TRUXTON2_PLAN 5q, F2.1), one definition.
`default_nettype none

package t2_probe_pkg;
    // 68000 pins as fx68k drives and receives them (the layout of ToaplanV25's toaplan_probe_pkg::m68k_probe_t).
    typedef struct packed {
        logic        as_n, uds_n, lds_n, rw_n;
        logic [2:0]  fc;
        logic        dtack_n;            // as the CPU receives it
        logic [2:0]  ipl_n;              // as the CPU receives them
        logic [23:1] addr;
        logic [15:0] dout, din;          // oEdb, and iEdb as the CPU receives it
    } m68k_probe_t;

    // The CPU's phases as t2_cpu_repay gives them, and the DTACK-sampling phi2 withheld (B10's dtack_late).
    typedef struct packed {
        logic phi1, phi2, held2;
    } m68k_phase_t;

    // TP-024's taps that were not board outputs before: the board's `probe` port carries this layout (72 bits).
    typedef struct packed {
        m68k_probe_t cpu;                // toaplan_main_bus `probe` (B11)
        m68k_phase_t ph;                 // toaplan_main_bus `probe_ph` (B11)
        logic        iack;               // the bus's interrupt acknowledge
        logic        oki_smp, fm_smp;    // the M6295's and the YM2151's (right) sample points
    } tp024_taps_t;

    // TP-025's Z80 pins as raizing_z80 drives and receives them (t2_snd_z80 `probe`, 40 bits).
    typedef struct packed {
        logic        mreq_n, iorq_n, rd_n, wr_n, m1_n, wait_n, int_n, halt_n;
        logic [15:0] addr;
        logic [7:0]  dout, din;          // D out, and D in as the Z80 receives it (the read mux)
    } z80_probe_t;

    // TP-020's and TP-021's MCU taps beside the CPU's pins (t2_board `mcu_probe`, 9 bits): all 0 on every other board.
    typedef struct packed {
        logic        on;                 // board 3: the taps are live
        logic        cen;                // the T80's enable: mcu_ce, withheld in refresh states
        logic        rfsh;               // a refresh state (the wrapper's ext_ref)
        logic        ext;                // the cycle reaches the external bus (the wrapper's ext_cyc)
        logic [3:0]  a_hi;               // the physical address's A19-A16
        logic        irq;                // board 4: the YM2151's /IRQ is low (the recorder's tick); 0 elsewhere
    } mcu_probe_t;

    // Everything format 2 reads from one board; t2_probe_<board> assembles it from wires only.
    typedef struct packed {
        m68k_probe_t cpu;
        m68k_phase_t ph;
        logic        iack;
        logic [9:0]  owed;               // repay_owed: phases the 68000 is owed (D21)
        logic        snd_ev;             // a sound-chip write this clock (one clock per write)
        logic [3:0]  snd_chip;           // 0 YM2151, 1 YM3812, 2 M6295, 3 OKI bank (TP-033's bank latch written)
        logic        snd_a0;
        logic [7:0]  snd_d;
        logic        gp_req, gp_ready, gp_write;   // GP9001 port request (valid, ready) and its kind
        logic [3:1]  gp_off;
        logic [1:0]  gp_lanes;
        logic [15:0] gp_wdata;
        logic        gp_rsp, gp_pop;     // GP9001 port response (valid, ready)
        logic [15:0] gp_rdata;
        logic        vint;               // the GP9001's interrupt
        logic [8:0]  line;               // the GP raster's line L and clock g
        logic [9:0]  g;
        logic [31:0] rw_w10, rw_w11;     // t2_gp_rwmon's frame-edge latches
        logic        oki_smp, fm_smp;
        logic        mono_upd;
        logic [15:0] mono;
        logic [15:0] joy1, joy2;         // the controller words the board receives (ctl_joy1, ctl_joy2)
        logic [15:0] joy3, joy4;         // controllers 3 and 4 (ctl_joy3, ctl_joy4)
        logic [15:0] rom_miss, oki_late; // free-running counters (program-fetch misses, M6295 late starts)
        z80_probe_t  z80;                // the sound CPU's pins (TP-025; held in reset on the other boards)
        mcu_probe_t  mcu;                // TP-020's MCU taps (0 on the other boards)
    } board_probe_t;
endpackage

`default_nettype wire
