// SPDX-License-Identifier: GPL-3.0-or-later
// Board ids (PLAN 2.3), the GP9001 block's board-boundary constants (PHASE2 plan 5.2), audio and the players' controls.
`default_nettype none
package t2_board_pkg;
    typedef logic [2:0] board_t;

    localparam board_t TP024 = 3'd0;   // truxton2
    localparam board_t TP033 = 3'd1;   // snowbro2, snowbro2ny
    localparam board_t TP025 = 3'd2;   // pipibibs, pipibibsa, pipibibsp
    localparam board_t TP020 = 3'd3;   // tekipaki, tekipakit, whoopee
    localparam board_t TP021 = 3'd4;   // ghox, ghoxj, ghoxjo

    localparam logic [7:0] V_WHOOPEE = 8'd1;   // TP-020 variant with 1 MB graphics halves
    localparam logic [7:0] V_GHOX_JOY = 8'd1;  // TP-021 variant with the joystick wiring (0: the spinner set)

    // a board this core knows; any other id has no GP9001
    function automatic logic known(input board_t b);
        return b <= TP021;
    endfunction

    // t2_board's one-hot board flags, one per board with its own I/O
    typedef struct packed {
        logic is21;
        logic is20;
        logic is25;
        logic is33;
        logic is24;
    } board_flags_t;

    // the boards whose I/O the core builds
    localparam board_flags_t BUILT = 5'b11111;

    // the flags for a board id; none for a board whose I/O is not built
    function automatic board_flags_t board_flags(input board_t b);
        board_flags_t f;
        f.is21 = b == TP021 && BUILT.is21;
        f.is20 = b == TP020 && BUILT.is20;
        f.is25 = b == TP025 && BUILT.is25;
        f.is33 = b == TP033 && BUILT.is33;
        f.is24 = b == TP024 && BUILT.is24;
        return f;
    endfunction

    // CPU byte address of the GP9001's first register (MAP-20 to MAP-33)
    function automatic logic [23:0] gp_base(input board_t b);
        case (b)
            TP024:               return 24'h200000;
            TP033:               return 24'h300000;
            TP020, TP021, TP025: return 24'h140000;
            default:             return 24'h140000;   // an id that is not known() selects nothing (known() gates it)
        endcase
    endfunction

    // the 68000's program ROM range by board (A23-A18): TP-021 0x000000-0x03FFFF, the others 0x000000-0x07FFFF
    function automatic logic prog_rom(input board_t b, input logic [23:18] a);
        return (b == TP021) ? a == 6'd0 : a[23:19] == 5'd0;
    endfunction

    // TP-033's M6295 rate, the one named parameter (CLK-11, O; D33): tap divides 16 MHz (4, 8 or 16), ss is pin 7
    typedef struct packed {
        logic [4:0] tap;
        logic       ss;
    } oki_rate_t;
    localparam logic [4:0] OKI33_TAP = 5'd4;          // 16 MHz / 4 = 4 MHz
    localparam logic       OKI33_SS  = 1'b0;          // pin 7 low: 24,242 Hz
    /* verilator lint_off UNUSEDPARAM */
    localparam oki_rate_t  OKI33     = {OKI33_TAP, OKI33_SS};   // {tap, ss}, as the benches read it
    /* verilator lint_on UNUSEDPARAM */

    // the board's audio path (t2_audio); every path saturates to 16 bits
    typedef enum logic [1:0] {
        AU_STAGE = 2'd0,   // TP-023's stage on the YM3014 and the M6295 DAC, every 16th fm_ce
        AU_MIX   = 2'd1,   // the YM3014's outputs and the M6295 DAC at fixed gains, every 16th fm_ce
        AU_FM    = 2'd2    // the YM3014 on the YM3812 at a gain, at each chip sample
    } au_path_e;

    // each board's audio constants (D23, D27, D34, D58): gains in Q1.15 for AU_MIX, whole steps for AU_FM
    localparam au_path_e           AU24_PATH    = AU_STAGE;
    localparam au_path_e           AU33_PATH    = AU_MIX;
    localparam logic signed [16:0] AU33_MIX_FM  = 17'sd16384;   // each YM2151 output: 0.5
    localparam logic signed [16:0] AU33_MIX_OKI = 17'sd16384;   // the M6295: 0.5
    localparam au_path_e           AU25_PATH    = AU_FM;
    localparam logic signed [3:0]  AU25_FM_GAIN = 4'sd2;        // 2x
    localparam au_path_e           AU20_PATH    = AU_FM;
    localparam logic signed [3:0]  AU20_FM_GAIN = 4'sd2;        // 2x
    localparam au_path_e           AU21_PATH    = AU_MIX;
    localparam logic signed [16:0] AU21_MIX_FM  = 17'sd16384;   // (L + R) / 2 at unity
    localparam logic signed [16:0] AU21_MIX_OKI = 17'sd0;       // no M6295 on TP-021

    // the board's audio path; an id that is not known() takes the stage
    function automatic au_path_e au_path(input board_t b);
        case (b)
            TP033:   return AU33_PATH;
            TP025:   return AU25_PATH;
            TP020:   return AU20_PATH;
            TP021:   return AU21_PATH;
            default: return AU24_PATH;
        endcase
    endfunction

    // AU_MIX's gain on each YM3014 output
    function automatic logic signed [16:0] au_mix_fm(input board_t b);
        case (b)
            TP033:   return AU33_MIX_FM;
            TP021:   return AU21_MIX_FM;
            default: return 17'sd0;
        endcase
    endfunction

    // AU_MIX's gain on the M6295 DAC
    function automatic logic signed [16:0] au_mix_oki(input board_t b);
        case (b)
            TP033:   return AU33_MIX_OKI;
            TP021:   return AU21_MIX_OKI;
            default: return 17'sd0;
        endcase
    endfunction

    // AU_FM's gain on the YM3014 output
    function automatic logic signed [3:0] au_fm_gain(input board_t b);
        case (b)
            TP025:   return AU25_FM_GAIN;
            TP020:   return AU20_FM_GAIN;
            default: return 4'sd0;
        endcase
    endfunction

    // a board whose picture is vertical
    function automatic logic vertical(input board_t b);
        return b == TP024 || b == TP021;
    endfunction

    // the spinner set: TP-021 without the joystick wiring
    function automatic logic spinner_set(input board_t b, input logic [7:0] v);
        return b == TP021 && v != V_GHOX_JOY;
    endfunction

    // Ghox's joystick option: dial quarter counts per held frame (MAME 0.288's key delta 15 at 25 %)
    localparam int GHOX_JOY_QSTEP = 15;

    // the OSD's menu mask by board and variant (hps_io status_menumask; CONF_STR's H and h prefixes)
    localparam int OSD_HORIZ  = 0;  // a board that is not vertical: Rotate hidden
    localparam int OSD_NOSPIN = 1;  // not the spinner set: Ghox control hidden
    localparam int OSD_NOSS   = 3;  // save states unavailable (set by the top while busy)
    localparam int OSD_NOHS   = 4;  // no high-score layout (set by the top from the score module)
    localparam int OSD_NOCRT  = 5;  // the framebuffer in use: the CRT settings disabled (set by the top)
    localparam int OSD_NOOKI  = 6;  // no M6295: ADPCM volume hidden
    function automatic logic [15:0] osd_mask(input board_t b, input logic [7:0] v);
        logic [15:0] m;
        m = 16'h0000;
        m[OSD_HORIZ]  = !vertical(b);
        m[OSD_NOSPIN] = !spinner_set(b, v);
        m[OSD_NOOKI]  = !(b == TP024 || b == TP033);
        return m;
    endfunction

    // the sound chips the 68000's RESET instruction resets, by board
    /* verilator lint_off UNUSEDPARAM */
    localparam logic RZ24 = 1'b1;   // TP-024: the YM2151 and the M6295
    localparam logic RZ33 = 1'b0;   // TP-033: none
    localparam logic RZ25 = 1'b1;   // TP-025: the Z80, the YM3812 and the boot reset
    localparam logic RZ20 = 1'b1;   // TP-020: the MCU, the YM3812 and the boot reset
    localparam logic RZ21 = 1'b1;   // TP-021: the MCU and the YM2151
    /* verilator lint_on UNUSEDPARAM */

    // whole 68000 clocks of wait on a GP9001 access (BUS-02; grade O, the lower bound)
    function automatic logic [1:0] gp_ack_wait(input board_t b);
        case (b)
            TP024, TP033, TP025, TP020, TP021: return 2'd0;
            default:                           return 2'd0;
        endcase
    endfunction

    // graphics half byte address after the board's ROM decode: size mask, and Snow Bros. 2's upper-window mirror
    function automatic logic [21:0] gfx_rom_map(input board_t b, input logic [7:0] variant, input logic [21:0] a);
        logic [21:0] m;
        case (b)
            TP020:        m = a & ((variant == V_WHOOPEE) ? 22'h0FFFFE : 22'h07FFFE);
            TP024, TP025: m = a & 22'h0FFFFE;
            TP033:        m = a & (a[20] ? 22'h17FFFE : 22'h1FFFFE);
            default:      m = a & 22'h07FFFE;   // TP-021, and an id that is not known()
        endcase
        return m;
    endfunction

    // one player's controls from the platform (t2_controls), 1 = pressed
    typedef struct packed {
        logic coin;
        logic start;
        logic b3;
        logic b2;
        logic b1;
        logic right;
        logic left;
        logic down;
        logic up;
    } player_t;

    // TP-024's input bytes {SYS, IN2, IN1}; bits with no control read the board's idle 0
    function automatic logic [23:0] tp024_inputs(input player_t p1, input player_t p2, input logic service,
                                                 input logic test);
        return {1'b0, p2.start, p1.start, p2.coin, p1.coin, test, 1'b0, service,
                1'b0, p2.b3, p2.b2, p2.b1, p2.right, p2.left, p2.down, p2.up,
                1'b0, p1.b3, p1.b2, p1.b1, p1.right, p1.left, p1.down, p1.up};
    endfunction

    // TP-025's input bytes {SYS, IN2, IN1}: TP-024's with no Button 3, so IN1 and IN2 bit 6 read the board's idle 0
    function automatic logic [23:0] tp025_inputs(input player_t p1, input player_t p2, input logic service,
                                                 input logic test);
        return tp024_inputs(p1, p2, service, test) & 24'hFF_BF_BF;
    endfunction

    // TP-020's input bytes {SYS, IN2, IN1}: TP-024's with no Button 3, so IN1 and IN2 bit 6 read the board's idle 0
    localparam logic [23:0] TP020_WIRED = 24'hFF_BF_BF;   // the {SYS, IN2, IN1} bits TP-020 wires
    function automatic logic [23:0] tp020_inputs(input player_t p1, input player_t p2, input logic service,
                                                 input logic test);
        return tp024_inputs(p1, p2, service, test) & TP020_WIRED;
    endfunction

    // TP-021's input bytes {SYS, IN2, IN1}, read by the MCU: no Button 3; on the spinner set Left and Right are not wired
    localparam logic [23:0] TP021_JOY  = 24'hFF_BF_BF;   // the {SYS, IN2, IN1} bits the joystick sets wire
    localparam logic [23:0] TP021_SPIN = 24'hFF_B3_B3;   // the bits the spinner set wires
    function automatic logic [23:0] tp021_inputs(input player_t p1, input player_t p2, input logic service,
                                                 input logic test, input logic spin);
        return tp024_inputs(p1, p2, service, test) & (spin ? TP021_SPIN : TP021_JOY);
    endfunction

    // TP-033's input bytes {SYS, IN4, IN3, IN2, IN1}; Button 3 is not wired, and players 3 and 4 share coins 1 and 2
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [39:0] tp033_inputs(input player_t p1, input player_t p2, input player_t p3,
                                                 input player_t p4, input logic service, input logic test);
        return {1'b0, p2.start, p1.start, p2.coin | p4.coin, p1.coin | p3.coin, test, 1'b0, service,
                1'b0, p4.start, p4.b2, p4.b1, p4.right, p4.left, p4.down, p4.up,
                1'b0, p3.start, p3.b2, p3.b1, p3.right, p3.left, p3.down, p3.up,
                1'b0, 1'b0, p2.b2, p2.b1, p2.right, p2.left, p2.down, p2.up,
                1'b0, 1'b0, p1.b2, p1.b1, p1.right, p1.left, p1.down, p1.up};
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
endpackage
`default_nettype wire
