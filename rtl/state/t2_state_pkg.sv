// SPDX-License-Identifier: GPL-3.0-or-later
// Save states: the slot header's words and fields, the device numbers, each board's owner list and the info codes.
`default_nettype none

package t2_state_pkg;
    import t2_board_pkg::*;

    // ---- slot header, 64-bit file words (PHASE9_1_SAVESTATE_PRE_RTL 10) ----
    localparam int          H_CONTROL   = 0;                // {size32, marker}: written last
    localparam int          H_SIGNATURE = 1;                // {SCHEMA, MAGIC}
    localparam int          H_CHECK     = 2;                // {GAME, ~CRC}
    localparam int          H_PAYLOAD   = 3;                // the first payload word
    localparam logic [31:0] MAGIC       = 32'h53533254;     // "T2SS" in the file's byte order
    localparam logic [31:0] SCHEMA      = 32'd1;
    localparam logic [15:0] MAP_REV     = 16'd2;            // raised with any change to the owner list

    // the game tag in word 2's high half: board, variant and the map's revision
    function automatic logic [31:0] game_tag(input board_t b, input logic [7:0] variant);
        return {5'd0, b, variant, MAP_REV};
    endfunction

    // ---- a raster position, one clock's resolution: {line, GP clock g, phase within the GP clock} ----
    localparam int POS_W = 22;
    function automatic logic [POS_W-1:0] pos(input logic [8:0] line, input logic [9:0] g, input logic [2:0] ph);
        return {line, g, ph};
    endfunction
    localparam logic [8:0] POS_LINE_MIN = 9'd250;           // the quiesce boundary's line
    localparam logic [8:0] POS_LINE_MAX = 9'd262;
    localparam logic [9:0] POS_G_MAX    = 10'd863;
    localparam logic [2:0] POS_PH_MAX   = 3'd5;
    // a recorded position the release can reach in either frame class (S2)
    function automatic logic pos_ok(input logic [POS_W-1:0] p);
        return p[21:13] >= POS_LINE_MIN && p[21:13] <= POS_LINE_MAX && p[12:3] <= POS_G_MAX && p[2:0] <= POS_PH_MAX;
    endfunction

    // ---- device numbers on the state bus ----
    localparam logic [7:0] DEV_OKI_FIRST  = 8'h01;          // JT6295 +1 to +11
    localparam logic [7:0] DEV_OKI_LAST   = 8'h0B;
    localparam logic [7:0] DEV_AUDIO      = 8'h0C;          // t2_audio
    localparam logic [7:0] DEV_SND68      = 8'h0D;          // t2_sound_68k's own word
    localparam logic [7:0] DEV_OPM_SHADOW = 8'h10;          // the YM2151 register shadow (FM)
    localparam logic [7:0] DEV_OPM_IK2    = 8'h11;          // IKAOPM's timer words (FM, IK2)
    localparam logic [7:0] DEV_CPU        = 8'h20;          // the 68000's image
    localparam logic [7:0] DEV_CLOCKEN    = 8'h21;
    localparam logic [7:0] DEV_REPAY      = 8'h22;
    localparam logic [7:0] DEV_BRDIO      = 8'h23;          // the board I/O word
    localparam logic [7:0] DEV_FETCH      = 8'h24;          // t2_prog_fetch
    localparam logic [7:0] DEV_OKICACHE   = 8'h25;          // t2_oki_cache
    localparam logic [7:0] DEV_WORK       = 8'h26;          // work RAM
    localparam logic [7:0] DEV_PAL        = 8'h27;          // palette RAM
    localparam logic [7:0] DEV_GP_FE      = 8'h28;          // GP9001 region 0
    localparam logic [7:0] DEV_GP_EPOCH   = 8'h29;          // GP9001 region 1
    localparam logic [7:0] DEV_GP_BOOK    = 8'h2A;          // GP9001 region 2
    localparam logic [7:0] DEV_GP_RASTER  = 8'h2B;          // GP9001 region 3 (vint written)
    localparam logic [7:0] DEV_TEXT       = 8'h2C;          // TP-024's text RAMs
    localparam logic [7:0] DEV_SHRAM      = 8'h2E;          // shared RAM
    localparam logic [7:0] DEV_T80        = 8'h2F;          // the sound CPU's register image
    localparam logic [7:0] DEV_Z80W       = 8'h30;          // t2_snd_z80's word
    localparam logic [7:0] DEV_MCU        = 8'h31;          // HD647180 images, RAM and bus helper
    localparam logic [7:0] DEV_OPL        = 8'h32;          // YM3812 M2
    localparam logic [7:0] DEV_HALT       = 8'h33;          // t2_halt's own words
    localparam logic [7:0] DEV_GHOX       = 8'h34;          // t2_ghox_joy (CT)
    localparam logic [7:0] DEV_SCORE      = 8'h35;          // the score module's word (HS)

    // ---- word counts (32-bit words) owned by other helpers, fixed with them ----
    localparam logic [15:0] W_OPM_SHADOW = 16'd62;          // 31 x 64-bit words of RaizingMD's image
    localparam logic [15:0] W_OPM_IK2    = 16'd8;           // FM sets the final count
    localparam logic [15:0] W_GHOX       = 16'd2;           // CT sets the final count
    localparam logic [15:0] W_SCORE      = 16'd1;           // HS sets the final count
    localparam logic [15:0] W_MCU        = 16'd161;         // MC may extend it
    // Q71 (a): the caches' contents are saved (else only their control words)
    localparam logic        CACHE_SAVE   = 1'b1;

    // ---- the owner list: one global order, which is the save order, the file order and the load's write order ----
    localparam int N_SLOT = 40;
    localparam int K_W    = 6;

    // the device of slot k
    function automatic logic [7:0] slot_dev(input logic [K_W-1:0] k);
        case (k)
            6'd0:  return DEV_HALT;
            6'd1:  return DEV_CLOCKEN;
            6'd2:  return DEV_REPAY;
            6'd3:  return DEV_BRDIO;
            6'd4:  return DEV_FETCH;
            6'd5:  return DEV_OKICACHE;
            6'd6:  return DEV_WORK;
            6'd7:  return DEV_PAL;
            6'd8:  return DEV_GP_FE;
            6'd9:  return DEV_GP_EPOCH;
            6'd10: return DEV_GP_BOOK;
            6'd11: return DEV_GP_RASTER;
            6'd12: return DEV_TEXT;
            6'd13: return DEV_SHRAM;
            6'd14: return DEV_Z80W;
            6'd15: return DEV_MCU;
            6'd16: return DEV_OPL;
            6'd17, 6'd18, 6'd19, 6'd20, 6'd21, 6'd22, 6'd23, 6'd24, 6'd25, 6'd26, 6'd27:
                   return DEV_OKI_FIRST + {2'd0, k} - 8'd17;
            6'd28: return DEV_AUDIO;
            6'd29: return DEV_SND68;
            6'd30: return DEV_GHOX;
            6'd31: return DEV_SCORE;
            6'd32: return DEV_OPM_SHADOW;              // internal step after its last word: the replay
            6'd33: return DEV_OPM_IK2;
            6'd34: return DEV_T80;                     // internal step after its last word: the restore
            6'd35: return DEV_CPU;                     // internal step after its last word: the private exit
            default: return 8'h00;
        endcase
    endfunction

    // the JT6295 device words, +1 to +11 (each sub-module's decode)
    function automatic logic [15:0] oki_words(input logic [3:0] i);
        case (i)
            4'd1:  return 16'd1;                       // timing
            4'd2:  return 16'd2;                       // rom
            4'd3:  return 16'd5;                       // ctrl
            4'd4:  return 16'd1;                       // serial
            4'd5:  return 16'd44;                      // serial voice lanes (CSRW)
            4'd6:  return 16'd6;                       // adpcm
            4'd7:  return 16'd2;                       // adpcm enable lanes
            4'd8:  return 16'd4;                       // adpcm attenuation lanes
            4'd9:  return 16'd12;                      // adpcm sound lanes
            4'd10: return 16'd2;                       // acc
            4'd11: return 16'd3;                       // t2_oki_status
            default: return 16'd0;
        endcase
    endfunction

    // the words slot k holds on board b; 0 means the board has no such owner
    function automatic logic [15:0] slot_words(input board_t b, input logic [K_W-1:0] k);
        logic s68, isl, ym2151, ym3812, oki, mcu, shram;
        s68    = b == TP024 || b == TP033;
        isl    = b == TP025 || b == TP020 || b == TP021;
        ym2151 = b == TP024 || b == TP033 || b == TP021;
        ym3812 = b == TP025 || b == TP020;
        oki    = s68;
        mcu    = b == TP020 || b == TP021;
        shram  = b == TP025 || b == TP021;
        if (!known(b)) return 16'd0;
        case (k)
            6'd0:  return 16'd4;
            6'd1:  return 16'd1;
            6'd2:  return 16'd1;
            6'd3:  return 16'd2;
            6'd4:  return CACHE_SAVE ? 16'd1281 : 16'd1;    // the word, then 2,048 data and 512 tag words as 16-bit pairs
            6'd5:  return oki ? 16'd73 : 16'd0;                     // the M6295 cache's whole state
            6'd6:  return s68 ? 16'd16384 : 16'd4096;
            6'd7:  return 16'd1024;
            6'd8:  return 16'd3594;
            6'd9:  return 16'd1536;
            6'd10: return 16'd10;
            6'd11: return 16'd2;
            6'd12: return b == TP024 ? 16'd20480 : 16'd0;
            6'd13: return shram ? 16'd512 : 16'd0;
            6'd14: return 16'd0;                                    // t2_snd_z80's word rebuilds itself: not saved
            6'd15: return mcu ? W_MCU : 16'd0;
            6'd16: return ym3812 ? 16'd366 : 16'd0;
            6'd17, 6'd18, 6'd19, 6'd20, 6'd21, 6'd22, 6'd23, 6'd24, 6'd25, 6'd26, 6'd27:
                   return oki ? oki_words(4'(k - 6'd16)) : 16'd0;
            6'd28: return 16'd10;
            6'd29: return ym2151 ? 16'd1 : 16'd0;
            6'd30: return b == TP021 ? W_GHOX : 16'd0;
            6'd31: return W_SCORE;
            6'd32: return ym2151 ? W_OPM_SHADOW : 16'd0;
            6'd33: return ym2151 ? W_OPM_IK2 : 16'd0;
            6'd34: return isl ? 16'd8 : 16'd0;
            6'd35: return 16'd20;
            default: return 16'd0;
        endcase
    endfunction

    // the board's total in 32-bit words, and in 64-bit file words (an odd total ends in one padding half)
    function automatic logic [19:0] total_words(input board_t b);
        logic [19:0] t;
        t = 20'd0;
        for (int i = 0; i < N_SLOT; i++) t = t + {4'd0, slot_words(b, K_W'(i))};
        return t;
    endfunction
    function automatic logic [18:0] file_words(input board_t b);
        return 19'((total_words(b) + 20'd1) >> 1);
    endfunction

    // ---- info codes (the I line of the top's CONF_STR) ----
    localparam logic [7:0] INFO_HELP       = 8'd1;
    localparam logic [7:0] INFO_SLOT       = 8'd2;          // + slot
    localparam logic [7:0] INFO_DONE       = 8'd6;          // + 2 x slot + load
    localparam logic [7:0] INFO_EMPTY      = 8'd14;
    localparam logic [7:0] INFO_OTHER_GAME = 8'd15;
    localparam logic [7:0] INFO_BAD_DATA   = 8'd16;
    localparam logic [7:0] INFO_OTHER_VER  = 8'd17;
    localparam logic [7:0] INFO_POSITION   = 8'd18;
    localparam logic [7:0] INFO_BUSY       = 8'd19;
    localparam logic [7:0] INFO_CANCELLED  = 8'd20;
    localparam logic [7:0] INFO_TIMEOUT    = 8'd21;
    localparam logic [7:0] INFO_CPU_BUSY   = 8'd22;
    localparam logic [7:0] INFO_FAILED     = 8'd23;
    localparam logic [7:0] INFO_LOAD_BUSY  = 8'd24;          // a load given up before any write: released untouched
    localparam logic [7:0] INFO_LOAD_TIMEOUT = 8'd25;        // a load's wait past its bound before any write

    // ---- bounds (S3) ----
    localparam int unsigned DDR_BOUND      = 4096;          // clocks for one DDR reply
    localparam int unsigned ADAPTER_BOUND  = 64;            // clocks for one transport answer
    localparam int unsigned PARK_FRAMES    = 8;             // frames a park may be retried
    localparam int unsigned EXIT_CLOCKS    = 8192;          // the 68000's private entry or exit: 4,096 service phases
    localparam int unsigned CANON_CLOCKS   = 8388608;       // the sound CPU's canonical hold (beyond raizing_z80's own)
    localparam int unsigned YM_CLOCKS      = 2048;          // the YM3812's halt (its divider is 1,728)
    localparam int unsigned MEM_CLOCKS     = 4096;          // the SDRAM paths' last fill
    localparam int unsigned QUIESCE_CLOCKS = 4194304;       // the GP9001's quiescence: about three frames
endpackage

`default_nettype wire
