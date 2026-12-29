// SPDX-License-Identifier: GPL-3.0-or-later
// Arcade-Toaplan2 top level: PLL, reset chain, clock enables, hps_io, ROM loader, SDRAM, the GP9001 block and the
// palette, the framework video path (video_mixer, screen_rotate) and save states (the board halt, the slot file and the
// state transport, DDR shared with the rotation). T2_DEBUG (the _dbg revision only) adds the JTAG recorder, its input
// player and the SDRAM read-back engine.
module emu (
	//Master input clock
	input         CLK_50M,

	//Async reset from top-level module.
	//Can be used as initial reset.
	input         RESET,

	//Must be passed to hps_io module
	inout  [45:0] HPS_BUS,

	//Base video clock. Usually equals to CLK_SYS.
	output        CLK_VIDEO,

	//Multiple resolutions are supported using different CE_PIXEL rates.
	//Must be based on CLK_VIDEO
	output        CE_PIXEL,

	//Video aspect ratio for HDMI. Most retro systems have ratio 4:3.
	//if VIDEO_ARX[12] or VIDEO_ARY[12] is set then [11:0] contains scaled size instead of aspect ratio.
	output [12:0] VIDEO_ARX,
	output [12:0] VIDEO_ARY,

	output  [7:0] VGA_R,
	output  [7:0] VGA_G,
	output  [7:0] VGA_B,
	output        VGA_HS,
	output        VGA_VS,
	output        VGA_DE,    // = ~(VBlank | HBlank)
	output        VGA_F1,
	output [1:0]  VGA_SL,
	output        VGA_SCALER, // Force VGA scaler
	output        VGA_DISABLE, // analog out is off

	input  [11:0] HDMI_WIDTH,
	input  [11:0] HDMI_HEIGHT,
	output        HDMI_FREEZE,
	output        HDMI_BLACKOUT,
	output        HDMI_BOB_DEINT,

	input   [5:0] LFB_FMT,
	input  [31:0] LFB_BASE,
	input  [11:0] LFB_WIDTH,
	input  [11:0] LFB_HEIGHT,
	input  [13:0] LFB_STRIDE,

`ifdef MISTER_FB
	// Use framebuffer in DDRAM
	// FB_FORMAT:
	//    [2:0] : 011=8bpp(palette) 100=16bpp 101=24bpp 110=32bpp
	//    [3]   : 0=16bits 565 1=16bits 1555
	//    [4]   : 0=RGB  1=BGR (for 16/24/32 modes)
	//
	// FB_STRIDE either 0 (rounded to 256 bytes) or multiple of pixel size (in bytes)
	output        FB_EN,
	output  [4:0] FB_FORMAT,
	output [11:0] FB_WIDTH,
	output [11:0] FB_HEIGHT,
	output [31:0] FB_BASE,
	output [13:0] FB_STRIDE,
	input         FB_VBL,
	input         FB_LL,
	output        FB_FORCE_BLANK,

`ifdef MISTER_FB_PALETTE
	// Palette control for 8bit modes.
	// Ignored for other video modes.
	output        FB_PAL_CLK,
	output  [7:0] FB_PAL_ADDR,
	output [23:0] FB_PAL_DOUT,
	input  [23:0] FB_PAL_DIN,
	output        FB_PAL_WR,
`endif
`endif

	output        LED_USER,  // 1 - ON, 0 - OFF.

	// b[1]: 0 - LED status is system status OR'd with b[0]
	//       1 - LED status is controled solely by b[0]
	// hint: supply 2'b00 to let the system control the LED.
	output  [1:0] LED_POWER,
	output  [1:0] LED_DISK,

	// I/O board button press simulation (active high)
	// b[1]: user button
	// b[0]: osd button
	output  [1:0] BUTTONS,

	input         CLK_AUDIO, // 24.576 MHz
	output [15:0] AUDIO_L,
	output [15:0] AUDIO_R,
	output        AUDIO_S,   // 1 - signed audio samples, 0 - unsigned
	output  [1:0] AUDIO_MIX, // 0 - no mix, 1 - 25%, 2 - 50%, 3 - 100% (mono)

	//ADC
	inout   [3:0] ADC_BUS,

	//SD-SPI
	output        SD_SCK,
	output        SD_MOSI,
	input         SD_MISO,
	output        SD_CS,
	input         SD_CD,

	//High latency DDR3 RAM interface
	//Use for non-critical time purposes
	output        DDRAM_CLK,
	input         DDRAM_BUSY,
	output  [7:0] DDRAM_BURSTCNT,
	output [28:0] DDRAM_ADDR,
	input  [63:0] DDRAM_DOUT,
	input         DDRAM_DOUT_READY,
	output        DDRAM_RD,
	output [63:0] DDRAM_DIN,
	output  [7:0] DDRAM_BE,
	output        DDRAM_WE,

	//SDRAM interface with lower latency
	output        SDRAM_CLK,
	output        SDRAM_CKE,
	output [12:0] SDRAM_A,
	output  [1:0] SDRAM_BA,
	inout  [15:0] SDRAM_DQ,
	output        SDRAM_DQML,
	output        SDRAM_DQMH,
	output        SDRAM_nCS,
	output        SDRAM_nCAS,
	output        SDRAM_nRAS,
	output        SDRAM_nWE,

`ifdef MISTER_DUAL_SDRAM
	//Secondary SDRAM
	//Set all output SDRAM_* signals to Z ASAP if SDRAM2_EN is 0
	input         SDRAM2_EN,
	output        SDRAM2_CLK,
	output [12:0] SDRAM2_A,
	output  [1:0] SDRAM2_BA,
	inout  [15:0] SDRAM2_DQ,
	output        SDRAM2_nCS,
	output        SDRAM2_nCAS,
	output        SDRAM2_nRAS,
	output        SDRAM2_nWE,
`endif

	input         UART_CTS,
	output        UART_RTS,
	input         UART_RXD,
	output        UART_TXD,
	output        UART_DTR,
	input         UART_DSR,

	// Open-drain User port.
	// 0 - D+/RX
	// 1 - D-/TX
	// 2..6 - USR2..USR6
	// Set USER_OUT to 1 to read from USER_IN.
	// [MiSTer-DB9 BEGIN] - DB9/SNAC8 support: USER_OSD + per-pin push-pull mask, USER_IO widened to 8 bits
	output        USER_OSD,
	output  [7:0] USER_PP,
	input   [7:0] USER_IN,
	output  [7:0] USER_OUT,
	// [MiSTer-DB9 END]

	input         OSD_STATUS
);
`default_nettype none   // after the port list: the framework's port declarations carry no net type

    // Framework ports this core does not use.
    assign ADC_BUS = 'Z;
    // [MiSTer-DB9 BEGIN] - DB9/SNAC8 support: USER_PP driven by wrapper; USER_OUT driven by joydb (USER_OUT_DRIVE) below
    assign USER_PP = USER_PP_DRIVE;
    // [MiSTer-DB9 END]
    assign {UART_RTS, UART_TXD, UART_DTR} = '0;
    assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
    assign {VGA_F1, VGA_SCALER, VGA_DISABLE} = '0;
    assign {HDMI_FREEZE, HDMI_BOB_DEINT} = '0;
    assign HDMI_BLACKOUT = 1'b1;                // the scaler's three black frames on a resolution switch (T-BLACK9)
    assign {BUTTONS, LED_POWER} = '0;

    // Status bits: 0 reset, 1 unused (was Rotate), 3:2 save-state slot, 4 auto-increment, 5 save, 6 restore, 7 autosave
    // NVRAM, 8 save NVRAM, 9 Ghox control, 11:10 rotate (0 rotated, 2 flipped), 13:12 aspect, 16:14 scandoubler Fx,
    // 17 force scandoubler, 22:18 CRT H, 27:23 CRT V, 28 and 35:32 unused (were CRT scale), 37:36 FM, 39:38 ADPCM volume.
    // Menu mask bits: 0 not vertical, 1 not the spinner set, 3 save states unavailable, 4 no high-score layout,
    // 5 framebuffer in use, 6 no M6295.
    `include "build_id.v"
    localparam CONF_STR = {
        "Toaplan2;",
        "SS3E000000:400000;",                   // item 1: Main reads SS only there (user_io.cpp parse_config)
        "P1,Video Settings;",
        "P1-;",
        "H0P1O[11:10],Rotate screen,Yes,No,No (Flip);",
        "P1O[13:12],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
        "P1-;",
        "P1O[16:14],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
        "P1O[17],Force scandoubler,Off,On;",
        "P1-;",
        "D5P1O[22:18],CRT H offset,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,-14,-13,-12,-11,-10,-9,-8,-7,-6,",
        "-5,-4,-3,-2,-1;",
        "D5P1O[27:23],CRT V offset,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,-2,-1;",
        "P2,Audio Settings;",
        "P2-;",
        "P2O[37:36],FM volume,Default,75%,50%,0%;",
        "H6P2O[39:38],ADPCM volume,Default,75%,50%,0%;",
        "H1O[9],Ghox control,Spinner,Joystick;",
        "-;",
        // [MiSTer-DB9-Pro BEGIN] - Saturn-first joy_type (canonical bit notation)
        "O[127:126],UserIO Joystick,Off,Saturn,DB9MD,DB15;",
        "O[125],UserIO Players, 1 Player,2 Players;",
        // [MiSTer-DB9-Pro END]
        "DIP;",
        "-;",
        "D3O[3:2],Save state slot,1,2,3,4;",
        "D3O[4],Autoincrement slot,Off,On;",
        "D3R[5],Save state (Alt-F1);",
        "D3R[6],Restore state (F1);",
        "-;",
        "H4O[7],Autosave NVRAM,Off,On;",
        "H4T[8],Save NVRAM;",
        "-;",
        "R[0],Reset;",
        "I,Load=Up|Save=Down|Slot=Left/Right,Active slot 1,Active slot 2,Active slot 3,Active slot 4,",
        "Saved state 1,Restored state 1,Saved state 2,Restored state 2,Saved state 3,Restored state 3,",
        "Saved state 4,Restored state 4,Restore refused: empty slot,Restore refused: other game or image,",
        "Restore refused: bad data,Restore refused: other version,Restore refused: frame position,Save state busy,",
        "Save state cancelled,Save failed: timeout,Save failed: CPU busy,Restore failed: board reset,",
        "Restore failed: CPU busy,Restore failed: timeout;",
        "J1,Button 1,Button 2,Button 3,Start,Coin,Pause,-,-,-,Savestates,Service,Test;",
        "v,1;",
        "V,v",`BUILD_DATE
    };

    // Force-off bits and test plants (debug build: DBG1 word 0 bits 16-21 and 24-27; 0 in the release).
    logic       fo_ss, fo_halt, fo_ct, fo_gj, fo_vd;
    /* verilator lint_off UNUSEDSIGNAL */
    logic       fo_hs;                          // the score module's
    logic [3:0] plant;                          // 24 DDR stall, 25 YM2151 replay timeout (FM's), 26 canonical timeout, 27 corrupt
    /* verilator lint_on UNUSEDSIGNAL */

    // Clocks: 81 MHz system clock, and the same with a 2469 ps shift for the SDRAM clock pin.
    logic clk_sys, clk_sdram, pll_locked;
    pll pll (.refclk(CLK_50M), .rst(1'b0), .locked(pll_locked), .outclk_0(clk_sys), .outclk_1(clk_sdram));

    // SDRAM clock pin: the shifted clock, inverted, through a DDR output cell.
    altddio_out #(.width(1), .intended_device_family("Cyclone V"), .power_up_high("OFF")) sdram_clock (
        .outclock(clk_sdram), .datain_h(1'b0), .datain_l(1'b1), .dataout(SDRAM_CLK),
        .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
    );

    // HPS link.
    logic [127:0] status;
    logic [15:0]  menumask;                     // (a) the OSD's mask for the loaded board
    logic [1:0]   buttons;
    logic [31:0]  joystick_0, joystick_1, joystick_2, joystick_3;
    logic [8:0]   spinner_0, spinner_1;
    logic [10:0]  ps2_key;
    logic [127:0] status_fb;                    // status with the save-state slot written back
    logic         ss_slot_update, ss_info_req;
    logic [7:0]   ss_info;
    logic [1:0]   ss_slot;
    logic         forced_scandoubler, direct_video, video_rotated;
    logic         frame_long;                   // GP register 0x0E bit 9: the long frame
    logic         crt_vm;                       // toggles on a new frame timing or DV, or a new DV position: Main measures again
    wire  [21:0]  gamma_bus;
    logic         ioctl_download, ioctl_wr, ioctl_wait;
    logic         ioctl_upload, hs_upload_req;   // the score file's upload (index 2)
    logic [7:0]   hs_din;
    logic [15:0]  ioctl_index;
    logic [26:0]  ioctl_addr;
    logic [7:0]   ioctl_dout;
// [MiSTer-DB9 BEGIN] - DB9/SNAC8 support: joydb wrapper
wire         CLK_JOY = CLK_50M;                 // Assign clock between 40-50Mhz
wire   [1:0] joy_type_raw    = status[127:126]; // 0=Off, 1=Saturn, 2=DB9MD, 3=DB15
wire         joy_2p          = status[125];
// SNAC cores: replace 1'b0 with the core's SNAC enable expression so SNAC
// preempts the joydb wrapper on shared USER_IO pins. Default 1'b0 is no-op.
wire         snac_active     = 1'b0;
// MT32-pi cores on primary USER_IO: replace 1'b0 with the core's MT32-active
// expression (e.g. `mt32_use` under `ifndef SECOND_MT32`, `~mt32_disable` for
// TRS-80's inverted polarity). Suppresses the OSD-open autodetect probe so it
// doesn't read the RPi's I2C master traffic as a ghost Saturn signature.
wire         mt32_primary_active = 1'b0;
wire   [1:0] joy_type        = snac_active ? 2'd0 : joy_type_raw;
wire         joy_db9md_en    = (joy_type == 2'd2);
wire         joy_db15_en     = (joy_type == 2'd3);
wire         joy_any_en      = |joy_type;
// [MiSTer-DB9 END]

// [MiSTer-DB9-Pro BEGIN] - Saturn key gate
wire         saturn_unlocked;                   // driven by hps_io UIO_DB9_KEY (0xFE)
// [MiSTer-DB9-Pro END]

// [MiSTer-DB9 BEGIN] - DB9/SNAC8 support: joydb wrapper wires + instance
wire   [7:0] USER_OUT_DRIVE;
wire   [7:0] USER_PP_DRIVE;
wire  [15:0] joydb_1, joydb_2;
wire         joydb_1ena, joydb_2ena;
wire  [15:0] joy_raw_payload;
// Programmable-remap matrix (joydb_remap inside joydb): clk_sys carries the
// 0xFD selector load (HPS-bus domain). joydb_*_mapped are the MiSTer-standard
// joystick words the core consumes at its joy0_USB merge point. db9_remap_*
// are driven by the hps_io instance (see the .db9_remap_* bindings there).
// Until a core consumes joydb_*_mapped (Layer B), the matrix stays at identity
// and synthesis prunes it -- binding these is dormant + fleet-safe.
wire  [15:0] joydb_1_mapped, joydb_2_mapped;
wire         db9_remap_cmd;
wire   [5:0] db9_remap_byte_cnt;
wire  [15:0] db9_remap_din;

// [MiSTer-DB9 BEGIN] - DB9 remap factory default (used until Main_MiSTer streams UIO 0xFD)
// Derived from CONF_STR J1, same rule as db9_map.cpp; lets the core work on a stock MiSTer binary.
// DB15:  Button 1=A, Button 2=B, Button 3=C, Start=START, Coin=SELECT, Pause=D
// DB9MD: Button 1=A, Button 2=B, Button 3=C, Start=START, Coin=MODE, Pause=X
wire  [35:0] db9_remap_default_db15  = 36'hFFF7BA654;
wire  [35:0] db9_remap_default_db9md = 36'hFFF7BA654;
// [MiSTer-DB9 END]
joydb joydb (
  .clk             ( CLK_JOY         ),
  .clk_sys         ( clk_sys            ),
  .USER_IN         ( USER_IN         ),
  .OSD_STATUS          ( OSD_STATUS          ),
  .snac_active         ( snac_active         ),
  .mt32_primary_active ( mt32_primary_active ),
  .joy_type        ( joy_type        ),
  .joy_2p          ( joy_2p          ),
  .saturn_unlocked ( saturn_unlocked ),
  .USER_OUT_DRIVE  ( USER_OUT_DRIVE  ),
  .USER_PP_DRIVE   ( USER_PP_DRIVE   ),
  .USER_OSD        ( USER_OSD        ),
  .joydb_1         ( joydb_1         ),
  .joydb_2         ( joydb_2         ),
  .joydb_1ena      ( joydb_1ena      ),
  .joydb_2ena      ( joydb_2ena      ),
  .remap_cmd       ( db9_remap_cmd      ),
  .remap_byte_cnt  ( db9_remap_byte_cnt ),
  .remap_din       ( db9_remap_din      ),
  .remap_default_db15  ( db9_remap_default_db15  ),
  .remap_default_db9md ( db9_remap_default_db9md ),
  .joydb_1_mapped  ( joydb_1_mapped     ),
  .joydb_2_mapped  ( joydb_2_mapped     ),
  .joy_raw         ( joy_raw_payload )
);

assign USER_OUT = USER_OUT_DRIVE;
// [MiSTer-DB9 END]

// [MiSTer-DB9 BEGIN] - DB9/SNAC8 support: rename USB joystick wires
wire [31:0] joystick_0_USB, joystick_1_USB, joystick_2_USB, joystick_3_USB;
// [MiSTer-DB9 END]

    hps_io #(.CONF_STR(CONF_STR), .CONF_STR_BRAM(1), .WIDE(0)) hps_io (
        .clk_sys(clk_sys), .HPS_BUS(HPS_BUS), .EXT_BUS(), .gamma_bus(gamma_bus),
        .forced_scandoubler(forced_scandoubler), .direct_video(direct_video), .video_rotated(video_rotated),
        .new_vmode(crt_vm), .buttons(buttons), .status(status), .status_in(status_fb), .status_set(ss_slot_update),
        .status_menumask(menumask), .joystick_0(joystick_0_USB), .joystick_1(joystick_1_USB), .joystick_2(joystick_2_USB),
        .joystick_3(joystick_3_USB), .spinner_0(spinner_0), .spinner_1(spinner_1), .ps2_key(ps2_key),
        .ioctl_download(ioctl_download), .ioctl_index(ioctl_index), .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr),
        .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait), .ioctl_upload(ioctl_upload), .ioctl_upload_req(hs_upload_req),
        .ioctl_upload_index(8'd2), .ioctl_din(hs_din), .info_req(ss_info_req && !fo_ss), .info(ss_info),
        // [MiSTer-DB9 BEGIN] - DB9/SNAC8 support: joy_raw
        .joy_raw(joy_raw_payload),
        // programmable remap matrix selector load (UIO_DB9_MAP 0xFD)
        .db9_remap_cmd(db9_remap_cmd),
        .db9_remap_byte_cnt(db9_remap_byte_cnt),
        .db9_remap_din(db9_remap_din),
        // [MiSTer-DB9 END]
        // [MiSTer-DB9-Pro BEGIN] - Saturn key gate
        .saturn_unlocked(saturn_unlocked)
        // [MiSTer-DB9-Pro END]
    );

// [MiSTer-DB9-Pro BEGIN] - DB controllers muted while OSD is open
// joydb_*_mapped is already in MiSTer-standard J1 order, identical to the USB
// joystick word, so it replaces the USB input as-is.
assign joystick_0 = joydb_1ena ? (OSD_STATUS ? 16'b0 : joydb_1_mapped) : joystick_0_USB;
assign joystick_1 = joydb_2ena ? (OSD_STATUS ? 16'b0 : joydb_2_mapped) : joydb_1ena ? joystick_0_USB : joystick_1_USB;
// USB pads fill the player slots the DB9 ports leave free
assign joystick_2 = joydb_2ena ? joystick_0_USB : joydb_1ena ? joystick_1_USB : joystick_2_USB;
assign joystick_3 = joydb_2ena ? joystick_1_USB : joydb_1ena ? joystick_2_USB : joystick_3_USB;
// [MiSTer-DB9-Pro END]
    // the slot written back; the momentary actions (reset, save, restore, save NVRAM) not reasserted
    always_comb begin
        status_fb = status;
        status_fb[3:2] = ss_slot;
        {status_fb[8], status_fb[6], status_fb[5], status_fb[0]} = 4'd0;
    end

    // Resets: platform (PLL lock, RESET) and board (plus OSD reset, the user button and the loader's hold), the board
    // released only at a raster frame start.
    logic rst_plat, rst_board, board_hold, frame_start;
    t2_reset resets (
        .clk(clk_sys), .reset_in(RESET), .pll_locked(pll_locked), .osd_reset(status[0]), .user_button(buttons[1]),
        .board_hold(board_hold), .frame_start(frame_start), .rst_plat(rst_plat), .rst_board(rst_board), .st_out()
    );

    // ROM transport: index 1 board id, index 0 image into SDRAM (both mirror copies), with CRC-32. Index 0 carries
    // the MRA image (no boot.rom here); its sound-region bytes also go to the board's sound program ROM.
    logic        mem_initialized, mem_busy, mem_preload, mem_write, mem_read, rom_fault;
    logic        ld_preload, ld_hold, ld_wait;
    logic [25:0] mem_address, ld_address;
    logic [15:0] mem_data, mem_q;
    logic [2:0]  board_id;
    logic [7:0]  variant;
    logic [31:0] ld_crc;
    logic [23:0] ld_bytes;
    logic        ld_snd_wr;
    logic [18:0] ld_snd_addr;
    logic [7:0]  ld_snd_data;
    t2_rom_loader loader (
        .clk(clk_sys), .reset(rst_plat), .download(ioctl_download), .wr(ioctl_wr), .index(ioctl_index),
        .address(ioctl_addr), .data(ioctl_dout), .wait_hps(ld_wait), .board_id(board_id), .variant(variant),
        .board_hold(ld_hold), .fault(rom_fault), .crc(ld_crc), .bytes(ld_bytes), .st_out(),
        .mem_initialized(mem_initialized), .mem_busy(mem_busy), .mem_preload(ld_preload), .mem_write(mem_write),
        .mem_address(ld_address), .mem_data(mem_data), .snd_wr(ld_snd_wr), .snd_addr(ld_snd_addr),
        .snd_data(ld_snd_data)
    );

    // The OSD's mask from the loader's board id and variant, and the save states', score layout's and video's dynamic
    // bits; Rotate applies only on a vertical board: 0 rotated, 2 unrotated through the framebuffer flipped, 3 as 0.
    logic       rotate, flip, fbuf, ss_unavail, hs_layout_valid, hs_busy;
    logic [1:0] rot_mode;
    always_ff @(posedge clk_sys) begin
        menumask <= t2_board_pkg::osd_mask(board_id, variant);
        menumask[t2_board_pkg::OSD_NOSS] <= ss_unavail || hs_busy;
        menumask[t2_board_pkg::OSD_NOHS] <= !hs_layout_valid;
        menumask[t2_board_pkg::OSD_NOCRT] <= fbuf;
    end
    assign rot_mode = (status[11:10] == 2'd3) ? 2'd0 : status[11:10];
    assign rotate = rot_mode == 2'd0 && !menumask[t2_board_pkg::OSD_HORIZ];
    assign flip = rot_mode == 2'd2 && !menumask[t2_board_pkg::OSD_HORIZ];
    assign fbuf = rotate || flip;

    // DIP switches: index 254, no reset.
    logic [31:0] dsw;
    t2_dips dips (
        .clk(clk_sys), .reset(rst_plat), .download(ioctl_download), .wr(ioctl_wr), .index(ioctl_index),
        .address(ioctl_addr), .data(ioctl_dout), .st_load(1'b0), .st_in(32'd0), .st_out(), .dsw(dsw)
    );

    // Controls: controllers 1-4 (or the input player's words) as the players' words, registered once.
    logic [15:0]           ctl_joy1, ctl_joy2, ctl_joy3, ctl_joy4;
    t2_board_pkg::player_t ctl_p1, ctl_p2, ctl_p3, ctl_p4;
    logic                  ctl_service, ctl_test;
    logic [31:0]           ui_word;             // controller 1's L-held directions, for the save-state controls
    logic                  pause_key;
    t2_controls controls (
        .clk(clk_sys), .rst(rst_plat), .joy1(ctl_joy1), .joy2(ctl_joy2), .joy3(ctl_joy3), .joy4(ctl_joy4),
        .p1(ctl_p1), .p2(ctl_p2), .p3(ctl_p3), .p4(ctl_p4), .service(ctl_service), .test(ctl_test), .fo_ct(fo_ct),
        .ui_word(ui_word), .pause_key(pause_key), .st_load(1'b0), .st_in(64'd0), .st_out()
    );

    // SDRAM: ToaplanV25's wrapper on ikautil_SDRAM, with the GP9001 block's three graphics lanes and the 68000's
    // program fetch on slot 0.
    logic [2:0]       gfx_req, gfx_rdy, gfx_rsp, gfx_con;
    logic             s0_rd, s0_dst, s0_busy;
    logic [17:0]      s0_addr;
    logic [15:0]      s0_rdata;
    logic [2:0][21:0] gfx_addr;
    logic [2:0][7:0]  gfx_tag, gfx_rtag;
    logic [2:0][63:0] gfx_data;
    logic [18:0]      oki_addr;                 // A18: TP-033's M6295 bank
    logic [7:0]       oki_data;
    logic             oki_ok;
    toaplan_sdram #(.CAP_DELAY(1), .FETCH_DIRECT(1), .OKI_AW(19)) sdram (
        .clk(clk_sys), .rst(rst_plat), .run(1'b1), .has_oki(1'b1), .frame_sync(frame_start),
        .preload(mem_preload), .preload_write(mem_write), .preload_addr(mem_address), .preload_data(mem_data),
        .preload_read(mem_read), .preload_q(mem_q), .initialized(mem_initialized), .preload_busy(mem_busy),
        .cpu_request(1'b0), .cpu_ready(), .cpu_addr(18'd0), .cpu_response(), .cpu_consume(1'b0), .cpu_data(),
        .s0_rd(s0_rd), .s0_addr(s0_addr), .s0_dst(s0_dst), .s0_busy(s0_busy), .s0_rdata(s0_rdata),
        .gfx_request(gfx_req), .gfx_ready(gfx_rdy), .gfx_addr(gfx_addr), .gfx_tag(gfx_tag), .gfx_response(gfx_rsp),
        .gfx_consume(gfx_con), .gfx_data(gfx_data), .gfx_response_tag(gfx_rtag),
        .oki_addr(oki_addr), .oki_data(oki_data), .oki_ok(oki_ok),
        .sdram_a(SDRAM_A), .sdram_ba(SDRAM_BA), .sdram_cs(SDRAM_nCS), .sdram_ras(SDRAM_nRAS),
        .sdram_cas(SDRAM_nCAS), .sdram_we(SDRAM_nWE), .sdram_dqml(SDRAM_DQML), .sdram_dqmh(SDRAM_DQMH),
        .sdram_cke(SDRAM_CKE), .sdram_dq(SDRAM_DQ)
    );
    assign LED_DISK = {1'b0, rom_fault};

    // Clock enables and the GP9001 raster run from the platform reset, so the picture stays up through a board reset.
    logic gp_ce, pix_ce, fm_ce, fm_svc, c10_phi1, c10_phi2, c16_phi1, c16_phi2, c10_next, c16_next, mcu_ce, oki_ce, oki33_ce;
    logic        acc_freeze, ck_ld;
    logic [2:0]  ce_mask;
    logic [31:0] ck_in;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] ck_st;                         // the halt reads the GP clock's phase (bits 2-0) and the dividers
    /* verilator lint_on UNUSEDSIGNAL */
    t2_clocken #(.OKI33_TAP(int'(t2_board_pkg::OKI33_TAP))) clocken (
        .clk(clk_sys), .reset(rst_plat), .hold(1'b0), .acc_freeze(acc_freeze), .ce_mask(ce_mask), .st_load(ck_ld),
        .st_in(ck_in), .st_out(ck_st),
        .gp_ce(gp_ce), .pix_ce(pix_ce), .fm_ce(fm_ce), .fm_svc(fm_svc), .c10_phi1(c10_phi1), .c10_phi2(c10_phi2),
        .c16_phi1(c16_phi1), .c16_phi2(c16_phi2), .c10_next(c10_next), .c16_next(c16_next), .mcu_ce(mcu_ce),
        .oki_ce(oki_ce), .oki33_ce(oki33_ce)
    );

    // GP9001 block, its CPU port on the 68000's bus owner; the state port is tied off until save states.
    logic        gp_req_valid, gp_req_write, gp_req_ready, gp_rsp_valid, gp_rsp_ready, vint;
    logic [23:0] gp_req_addr;
    logic [15:0] gp_req_data, gp_rsp_data;
    logic [1:0]  gp_req_lanes;
    logic [10:0] pix_index, tx_index;
    logic [8:0]  px;
    logic [7:0]  py;
    logic        pde, phs, pvs, phblank, pvblank, hs_n, vs_n, fblank_n;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] rw_w10, rw_w11;                // t2_gp9001's render-window record words (the recorder's 10, 11)
    logic [8:0]  gp_line;                       // t2_gp9001's raster position (the recorder's 13, 21)
    logic [9:0]  gp_g;
    /* verilator lint_on UNUSEDSIGNAL */
    logic        gp_stub;                       // the raster inside the long frame's stub (the CRT sync position)
    logic [6:0]  stub_cnt;                      // the GP block's save-state side: the raster's stub count, the boundary,
    logic        gp_boundary;                   // the long-frame bit (above), the holds, the interrupt load and the state port
    logic        gp_freeze, gp_quiesced, gp_vint_load, gp_vint_in, gs_valid, gs_ready, gs_write, gs_done;
    logic [3:0]  gs_region;
    logic [15:0] gs_index;
    logic [63:0] gs_wdata, gs_rdata;
    logic [1:0]  gs_err;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [71:0] board_taps;                    // t2_board's recorder taps (t2_probe_pkg::tp024_taps_t's layout)
    logic [39:0] z80_taps;                      // t2_board's Z80 taps for the recorder (t2_probe_pkg::z80_probe_t's layout)
    logic [8:0]  mcu_taps;                      // t2_board's MCU taps for the recorder (t2_probe_pkg::mcu_probe_t's layout)
    /* verilator lint_on UNUSEDSIGNAL */
    t2_gp9001 gp9001 (
        .clk(clk_sys), .rst_plat(rst_plat), .rst(rst_board), .gp_ce(gp_ce), .pix_ce(pix_ce), .board_id(board_id),
        .variant(variant), .req_valid(gp_req_valid), .req_write(gp_req_write), .req_ready(gp_req_ready),
        .req_addr(gp_req_addr), .req_data(gp_req_data), .req_lanes(gp_req_lanes), .req_tag(8'd0),
        .rsp_valid(gp_rsp_valid), .rsp_fault(), .rsp_ready(gp_rsp_ready), .rsp_data(gp_rsp_data), .rsp_tag(),
        .vint(vint), .stub_cnt(stub_cnt), .stub(gp_stub), .boundary(gp_boundary), .frame_long(frame_long), .state_hold(hold68),
        .vint_hold(hold68), .vint_load(gp_vint_load), .vint_in(gp_vint_in), .pix_index(pix_index), .hs_n(hs_n), .vs_n(vs_n), .fblank_n(fblank_n), .frame_start(frame_start),
        .px(px), .py(py), .pde(pde), .phs(phs), .pvs(pvs), .phblank(phblank), .pvblank(pvblank),
        .gfx_rst(rst_plat || !mem_initialized || mem_preload), .gfx_request(gfx_req), .gfx_ready(gfx_rdy),
        .gfx_addr(gfx_addr), .gfx_tag(gfx_tag), .gfx_response(gfx_rsp), .gfx_consume(gfx_con), .gfx_data(gfx_data),
        .gfx_response_tag(gfx_rtag), .freeze(gp_freeze), .quiesced(gp_quiesced), .st_valid(gs_valid),
        .st_ready(gs_ready), .st_write(gs_write), .st_region(gs_region), .st_index(gs_index), .st_wdata(gs_wdata),
        .st_done(gs_done), .st_rdata(gs_rdata), .st_err(gs_err), .rw_w10(rw_w10),
        .rw_w11(rw_w11), .gp_fault(), .line(gp_line), .g(gp_g)
    );

    // Palette: the block's index through the board's RAM and DAC ladders, its CPU port on the 68000's pins.
    logic        pal_sel, pal_rw, pal_lds;
    logic [10:0] pal_addr;
    logic [15:0] pal_wdata, pal_rdata;
    logic [23:0] rgb;
    logic        v_de, v_hs, v_vs, v_hblank, v_vblank;
    logic        pa_en, pa_we;                  // the palette RAM's state access (t2_ss_ram)
    logic [10:0] pa_a;
    logic [15:0] pa_wd, pa_q;
    // At zero offsets, undoubled Direct Video starts VSYNC on line 244 to leave room below row 239.
    logic        crt_hs, crt_vs, dbl_on;
    assign dbl_on = forced_scandoubler || status[17] || status[16:14] != 3'd0;   // any line doubling
    t2_crt_sync crt_sync (
        .clk(clk_sys), .rst(rst_plat), .pix_ce(pix_ce), .g(gp_g), .line(gp_line), .stub(gp_stub), .phs(phs), .pvs(pvs),
        .dv(direct_video), .long_frame(frame_long), .en(!fbuf), .dbl(dbl_on), .h_code(status[22:18]),
        .v_code(status[27:23]), .hs(crt_hs), .vs(crt_vs), .vmode(crt_vm)
    );
    t2_palette palette (
        .clk(clk_sys), .rst_plat(rst_plat), .reset(rst_board), .pix_ce(pix_ce), .pix_index(pix_index), .tx_index(tx_index), .pde(pde),
        .phs(crt_hs), .pvs(crt_vs), .phblank(phblank), .pvblank(pvblank), .cpu_sel(pal_sel), .cpu_rw(pal_rw), .cpu_lds(pal_lds),
        .cpu_addr(pal_addr), .cpu_wdata(pal_wdata), .cpu_rdata(pal_rdata), .st_en(pa_en), .st_we(pa_we), .st_addr(pa_a),
        .st_wdata(pa_wd), .st_rdata(pa_q), .r(rgb[23:16]), .g(rgb[15:8]), .b(rgb[7:0]), .de(v_de), .hs(v_hs), .vs(v_vs),
        .hblank(v_hblank), .vblank(v_vblank)
    );

    // The 68000 side: the 68000, its bus owner, the program fetch unit, the work RAM, the sound and the board's own I/O.
    /* verilator lint_off UNUSEDSIGNAL */
    // unread here: the coin latch and repay counts; the miss, late, owed and sound-event taps feed the debug recorder
    logic [3:0]  coin_ctrl;
    logic [15:0] rom_miss, repay_n, oki_late;
    logic [9:0]  repay_owed, repay_max;
    logic        snd_ev, snd_ev_a0, bank_ev;
    logic [3:0]  snd_ev_chip;
    logic [7:0]  snd_ev_d, bank_ev_d;
    /* verilator lint_on UNUSEDSIGNAL */
    logic signed [15:0] mono;
    logic               mono_upd;
    logic [8:0]         pad_spin1, pad_spin2;   // the pads' spinners, or the input player's (debug)
    logic [8:0]         brd_spin1, brd_spin2;   // the spinners t2_board takes: the pads', or Ghox's joystick option's
    // the 68000's phases: 10 MHz on a board whose 68000 runs at 10 MHz (t2_board's cpu10), else 16 MHz
    logic        cpu10, cpu_phi1, cpu_phi2, cpu_next;
    assign {cpu_phi1, cpu_phi2, cpu_next} = cpu10 ? {c10_phi1, c10_phi2, c10_next} : {c16_phi1, c16_phi2, c16_next};
    t2_board board (
        .clk(clk_sys), .rst_plat(rst_plat), .rst_board(rst_board), .board_id(board_id), .variant(variant),
        .inval(rst_plat || mem_preload), .spin1(brd_spin1), .spin2(brd_spin2),
        .ld_snd_wr(ld_snd_wr), .ld_snd_addr(ld_snd_addr), .ld_snd_data(ld_snd_data), .cpu_run(), .cpu10(cpu10),
        .phi1_en(cpu_phi1), .phi2_en(cpu_phi2), .phase_next(cpu_next), .vint(vint), .hs_n(hs_n), .vs_n(vs_n),
        .fblank_n(fblank_n), .repay_owed(repay_owed), .repay_max(repay_max), .repay_n(repay_n),
        .pix_ce(pix_ce), .px(px), .py(py), .pvblank(pvblank), .tx_index(tx_index),
        .gp_req_valid(gp_req_valid), .gp_req_write(gp_req_write), .gp_req_ready(gp_req_ready),
        .gp_req_addr(gp_req_addr), .gp_req_data(gp_req_data), .gp_req_lanes(gp_req_lanes),
        .gp_rsp_valid(gp_rsp_valid), .gp_rsp_ready(gp_rsp_ready), .gp_rsp_data(gp_rsp_data),
        .s0_rd(s0_rd), .s0_addr(s0_addr), .s0_dst(s0_dst), .s0_busy(s0_busy), .s0_rdata(s0_rdata),
        .pal_sel(pal_sel), .pal_rw(pal_rw), .pal_lds(pal_lds), .pal_addr(pal_addr), .pal_wdata(pal_wdata),
        .pal_rdata(pal_rdata), .dswa(dsw[7:0]), .dswb(dsw[15:8]), .jmpr(dsw[23:16]), .jmpr_hi(dsw[31:24]),
        .p1(ctl_p1), .p2(ctl_p2), .p3(ctl_p3), .p4(ctl_p4), .service(ctl_service), .test(ctl_test), .coin_ctrl(coin_ctrl),
        .rom_miss(rom_miss),
        .st_load(1'b0), .st_in(64'd0), .st_out(), .tx_st_own(1'b0), .tx_st_access(1'b0), .tx_st_write(1'b0),
        .tx_st_addr(24'd0), .tx_st_wdata(16'd0), .tx_st_rdata(),
        .fm_ce(fm_ce), .fm_svc(fm_svc), .oki_ce(oki_ce), .oki33_ce(oki33_ce), .snd_freeze(1'b0), .fm_vol(status[37:36]),
        .ad_vol(status[39:38]), .oki_addr(oki_addr), .oki_data(oki_data),
        .mcu_ce(mcu_ce),
        .oki_ok(oki_ok),
        .mono(mono), .mono_upd(mono_upd), .snd_ev(snd_ev), .snd_ev_chip(snd_ev_chip), .snd_ev_a0(snd_ev_a0),
        .snd_ev_d(snd_ev_d), .bank_ev(bank_ev), .bank_ev_d(bank_ev_d), .oki_late(oki_late), .probe(board_taps),
        .z80_probe(z80_taps), .mcu_probe(mcu_taps), .hold68(hold68), .hold_isl(hold_isl), .svc_en(svc_en),
        .arm_nmi(arm_nmi), .cpu_resume(cpu_resume), .cpu_decided(cpu_decided), .cpu_parked(cpu_parked),
        .cpu_aligned(cpu_aligned), .z_canon(z_canon), .plant_canon(plant[2]), .fo_ss(fo_ss), .plant_rp_to(plant[1]),
        .fm_ss_ready(fm_ss_ready), .fm_fault(fm_fault), .z_canon_ready(z_canon_ready),
        .z_canon_fault(z_canon_fault), .ym_halt(ym_halt),
        .ym_frozen(ym_frozen), .mem_idle(mem_idle), .hs_hold_req(hs_hold_req), .hs_held(hs_held), .svc_ram_req(hs_svc_req),
        .svc_ram_write(hs_svc_write), .svc_ram_owns(hs_svc_owns), .svc_ram_addr(hs_svc_addr), .svc_ram_data(hs_svc_data),
        .svc_ram_lanes(hs_svc_lanes), .svc_ram_ready(hs_svc_ready), .svc_ram_done(hs_svc_done), .svc_ram_q(hs_svc_q),
        .svc_cpu_wr(hs_cpu_wr), .svc_cpu_addr(hs_cpu_addr), .svc_cpu_lanes(hs_cpu_lanes), .ss_go(ss_go), .ss_rd(ss_rd), .ss_write(ss_write),
        .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ss_ack(ss_ack[15:0]), .ss_rdata(ss_rdata[15:0]),
        .ss_step(ss_step[15:0])
    );

`ifdef T2_DEBUG
    // Debug build: JTAG recorder (DBG0-DBG2) and the read-back engine on the loader's SDRAM port.
    logic [31:0] dbg_settings, rb_crc_a, rb_crc_b;
    logic [15:0] player, applied;               // player 1: live, or the input player when DBG1 bit 1 is set
    logic [15:0] player2, player3, player4;     // the input player's controller 2-4 words
    logic [8:0]  rec_spin1, rec_spin2;          // the input player's spinners (TP-021)
    logic        rb_start, rb_busy, rb_read, rb_done;
    logic [25:0] rb_address;
    localparam logic [47:0] BUILD_STR = `BUILD_DATE;    // "yymmdd": the low nibble of each digit gives its BCD
    localparam logic [31:0] BUILD_ID = {8'h00, BUILD_STR[43:40], BUILD_STR[35:32], BUILD_STR[27:24],
                                        BUILD_STR[19:16], BUILD_STR[11:8], BUILD_STR[3:0]};
    t2_readback readback (
        .clk(clk_sys), .reset(rst_plat), .start(rb_start), .allowed(dbg_settings[2] && !ioctl_download && !ld_preload),
        .busy(rb_busy), .mem_read(rb_read), .mem_address(rb_address), .mem_busy(mem_busy), .mem_q(mem_q),
        .done(rb_done), .crc_a(rb_crc_a), .crc_b(rb_crc_b)
    );
    logic        rec_boot_hold;                 // DBG1 bit 31 not yet applied since the platform reset
    t2_probe_pkg::board_probe_t rec_probe;
    t2_probe rec_taps (
        .taps(board_taps), .repay_owed(repay_owed), .snd_ev(snd_ev), .snd_ev_chip(snd_ev_chip), .snd_ev_a0(snd_ev_a0),
        .snd_ev_d(snd_ev_d), .bank_ev(bank_ev), .bank_ev_d(bank_ev_d), .gp_req_valid(gp_req_valid),
        .gp_req_ready(gp_req_ready), .gp_req_write(gp_req_write),
        .gp_req_off(gp_req_addr[3:1]), .gp_req_lanes(gp_req_lanes), .gp_req_data(gp_req_data),
        .gp_rsp_valid(gp_rsp_valid), .gp_rsp_ready(gp_rsp_ready), .gp_rsp_data(gp_rsp_data), .vint(vint),
        .line(gp_line), .g(gp_g), .rw_w10(rw_w10), .rw_w11(rw_w11), .mono(mono), .mono_upd(mono_upd),
        .ctl_joy1(ctl_joy1), .ctl_joy2(ctl_joy2), .ctl_joy3(ctl_joy3), .ctl_joy4(ctl_joy4), .rom_miss(rom_miss),
        .oki_late(oki_late), .z80_taps(z80_taps), .mcu_taps(mcu_taps), .probe(rec_probe)
    );
    t2_rec #(.BUILD_ID(BUILD_ID)) recorder (
        .clk(clk_sys), .reset(rst_plat), .board_reset(rst_board), .vblank(pvblank), .hs_n(hs_n), .vs_n(vs_n),
        .fblank_n(fblank_n),
        .ce({mono_upd, oki33_ce, oki_ce, mcu_ce, c16_phi1 || c16_phi2, c10_phi1 || c10_phi2, fm_ce, pix_ce, gp_ce}),
        .pic_ce(pix_ce), .pic_de(v_de), .pic_rgb(rgb), .rot_we(DDRAM_WE), .rot_busy(DDRAM_BUSY), .applied(applied),
        .board_id(board_id), .loader_crc(ld_crc), .loader_bytes(ld_bytes), .rb_done(rb_done), .rb_crc_a(rb_crc_a),
        .rb_crc_b(rb_crc_b), .probe(rec_probe), .trig_kind(2'd1), .settings(dbg_settings), .rb_start(rb_start),
        .player(player), .player2(player2), .player3(player3), .player4(player4), .spin1(rec_spin1),
        .spin2(rec_spin2), .recording(),
        .boot_hold(rec_boot_hold), .st_load(1'b0), .st_in(32'd0),
        .st_index(6'd0), .st_out()
    );
    assign mem_preload = ld_preload || rb_busy;
    assign mem_address = rb_busy ? rb_address : ld_address;
    assign mem_read = rb_read;
    assign board_hold = ld_hold || rb_busy || dbg_settings[2] || rec_boot_hold || fail_reset;
    assign ioctl_wait = ld_wait || rb_busy;
    assign applied = dbg_settings[1] ? player : {6'd0, joystick_0[9:0]};
    assign ctl_joy1 = dbg_settings[1] ? player : joystick_0[15:0];
    assign ctl_joy2 = dbg_settings[1] ? player2 : joystick_1[15:0];
    assign ctl_joy3 = dbg_settings[1] ? player3 : joystick_2[15:0];
    assign ctl_joy4 = dbg_settings[1] ? player4 : joystick_3[15:0];
    assign pad_spin1 = dbg_settings[1] ? rec_spin1 : spinner_0;
    assign pad_spin2 = dbg_settings[1] ? rec_spin2 : spinner_1;
    assign {fo_vd, fo_gj, fo_ct, fo_halt, fo_hs, fo_ss} = dbg_settings[21:16];
    assign plant = dbg_settings[27:24];
`else
    assign mem_preload = ld_preload;
    assign mem_address = ld_address;
    assign mem_read = 1'b0;
    assign board_hold = ld_hold || fail_reset;
    assign ioctl_wait = ld_wait;
    assign ctl_joy1 = joystick_0[15:0];
    assign ctl_joy2 = joystick_1[15:0];
    assign ctl_joy3 = joystick_2[15:0];
    assign ctl_joy4 = joystick_3[15:0];
    assign pad_spin1 = spinner_0;
    assign pad_spin2 = spinner_1;
    assign {fo_vd, fo_gj, fo_ct, fo_halt, fo_hs, fo_ss} = 6'd0;
    assign plant = 4'd0;
`endif
    // silent once every source on the board has sat at 0 % for 13 ms, or at once while halted
    logic [19:0] quiet_n;
    always_ff @(posedge clk_sys)
        if (status[37:36] != 2'd3 || (status[39:38] != 2'd3 && !menumask[t2_board_pkg::OSD_NOOKI])) quiet_n <= '0;
        else if (muted) quiet_n <= '1;              // already silent under the halt: no fade to wait for
        else if (!(&quiet_n)) quiet_n <= quiet_n + 20'd1;
    // the sound muted while the board is halted (its chips are held too)
    assign AUDIO_L = (muted || &quiet_n) ? 16'sd0 : mono;
    assign AUDIO_R = AUDIO_L;
    assign AUDIO_S = 1'b1;
    assign AUDIO_MIX = 2'd0;

    // The picture black during a save or load, and during a ROM download: the choice taken on pix_ce, no stage added.
    logic        blank_q;                       // (a) the blank in force for this pixel
    logic [23:0] rgb_v;
    logic        dl_blank;
    assign dl_blank = ld_hold;                  // the loader's hold: a transfer, its pending writes, or no complete image
    always_ff @(posedge clk_sys) if (pix_ce) blank_q <= halt_blank || (dl_blank && !fo_vd);
    assign rgb_v = blank_q ? 24'd0 : rgb;

    // Framework video: CLK_VIDEO is the system clock, the mixer paces on pix_ce; Scandoubler Fx as sys/arcade_video.v.
    logic [2:0] sd_fx;
    logic [1:0] ar;
    assign sd_fx = status[16:14];
    assign VGA_SL = (sd_fx != 3'd0) ? 2'(sd_fx - 3'd1) : 2'd0;
    assign CLK_VIDEO = clk_sys;
    video_mixer #(.LINE_LENGTH(432), .HALF_DEPTH(0), .GAMMA(1)) mixer (
        .CLK_VIDEO(clk_sys), .CE_PIXEL(CE_PIXEL), .ce_pix(pix_ce),
        .scandoubler(dbl_on), .hq2x(sd_fx == 3'd1),
        .gamma_bus(gamma_bus), .R(rgb_v[23:16]), .G(rgb_v[15:8]), .B(rgb_v[7:0]),
        .HSync(v_hs), .VSync(v_vs), .HBlank(v_hblank), .VBlank(v_vblank), .HDMI_FREEZE(1'b0), .freeze_sync(),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B), .VGA_VS(VGA_VS), .VGA_HS(VGA_HS), .VGA_DE(VGA_DE)
    );
    // Aspect ratio: Original (4:3, 3:4 rotated), Full Screen, or the MiSTer.ini's custom ratios.
    assign ar = status[13:12];
    assign VIDEO_ARX = (ar == 2'd0) ? (rotate ? 13'd3 : 13'd4) : 13'(ar - 2'd1);
    assign VIDEO_ARY = (ar == 2'd0) ? (rotate ? 13'd4 : 13'd3) : 13'd0;

    // ---- save states: the board halt, the UI and slot file, the word map, the transport and the top's adapters ----
    // the board's id, variant and class, taken while the board is in reset (as t2_board's)
    t2_board_pkg::board_t board_r;
    logic [7:0]  variant_r;
    logic        dual_q;                        // (a) a board with a sound CPU: TP-025, TP-020, TP-021
    always_ff @(posedge clk_sys) begin
        if (rst_board) begin
            board_r <= board_id;
            variant_r <= variant;
            dual_q <= board_id == t2_board_pkg::TP025 || board_id == t2_board_pkg::TP020 ||
                      board_id == t2_board_pkg::TP021;
        end
    end

    // the board halt
    logic        hold68, hold_isl, svc_en, arm_nmi, cpu_resume, cpu_decided, cpu_parked, cpu_aligned;
    logic        z_canon, z_canon_ready, z_canon_fault, ym_halt, ym_frozen, mem_idle, halt_blank, muted, fail_reset;
    logic        gave_up;                       // a wait's bound passed before any live write: released untouched
    /* verilator lint_off UNUSEDSIGNAL */
    logic        halt_abandoned;                // an attempt given up and retried (read by the debug build's DBG8)
    /* verilator lint_on UNUSEDSIGNAL */
    logic        fm_ss_ready, fm_fault;         // the YM2151's +16 / +17 accessible; its load step failed
    logic [63:0] frozen_q;                      // the write gate with the YM2151's own acknowledgement for +16 / +17
    assign frozen_q = frozen & ~({62'd0, !fm_ss_ready, !fm_ss_ready} << 16);
    logic        halt_req, halt_load, halt_ready, halt_cap_ready, halt_release, halt_fail, halt_fail_d;
    logic        halt_untouched;                // a transfer failed before any live write: released at its own positions
    logic [21:0] pos68, posi, posy, sp68, spi, spy;
    logic [63:0] frozen;
    t2_halt halt (
        .clk(clk_sys), .rst(rst_board), .board(board_r), .fo_ss(fo_ss), .fo_halt(fo_halt), .line(gp_line), .g(gp_g),
        .ph(ck_st[2:0]), .stub_cnt(stub_cnt), .boundary(gp_boundary), .frame_long(frame_long), .pause_key(pause_key),
        .ss_req(halt_req), .ss_capture(1'b1), .hs_req(hs_halt_req), .ready(halt_ready), .cap_ready(halt_cap_ready),
        .ss_release(halt_release), .ss_untouched(halt_untouched),
        .use_slot_pos(halt_load), .slot_pos68(sp68), .slot_posi(spi), .slot_posy(spy), .pos68(pos68), .posi(posi),
        .posy(posy), .ss_fail(halt_fail), .fail_reset(fail_reset), .gave_up(gave_up), .abandoned(halt_abandoned), .arm_nmi(arm_nmi),
        .cpu_decided(cpu_decided), .cpu_parked(cpu_parked), .cpu_resume(cpu_resume), .cpu_aligned(cpu_aligned),
        .svc_en(svc_en), .acc_freeze(acc_freeze), .ce_mask(ce_mask), .hold68(hold68), .hold_isl(hold_isl),
        .gp_freeze(gp_freeze), .gp_quiesced(gp_quiesced), .z_canon(z_canon), .z_canon_ready(z_canon_ready),
        .z_canon_fault(z_canon_fault),
        .step_fault(fm_fault), .ym_halt(ym_halt), .ym_frozen(ym_frozen), .mem_idle(mem_idle), .halt_blank(halt_blank), .muted(muted),
        .paused(), .frozen(frozen)
    );
    // the halt's own failures (a board reset not after the file's failure, or a release untouched): answered as CPU busy
    always_ff @(posedge clk_sys) halt_fail_d <= halt_fail;

    // the UI, the request and the slot file (TV's, adapted), the verify pass's checker and the word map
    logic        ss_claim, ss_media_ready, chk_valid, chk_refuse, st_capture, st_restore, st_valid, st_ready, st_fault;
    logic [18:0] chk_index, st_index;
    logic [63:0] chk_word, st_wdata, st_q;
    logic [7:0]  chk_code;
    logic [31:0] acc_fs;                        // (a) t2_clocken's word at the last frame start outside a halt
    logic [18:0] ss_words;                      // the board's slot payload in 64-bit words
    logic [31:0] ss_game;                       // the slot's game word for this board and variant
    assign ss_words = t2_state_pkg::file_words(board_r);
    assign ss_game  = t2_state_pkg::game_tag(board_r, variant_r);
    logic        slot_request, slot_write, slot_ready, slot_response;
    logic [28:0] slot_addr;
    logic [63:0] slot_data, slot_result;
    logic        plant_ddr;                     // (a) plant 24: the DDR's replies withheld from the next request on
    assign ss_media_ready = !rst_board && !board_hold && !fo_ss;
    assign ss_unavail = !ss_media_ready || ss_claim;
`ifdef T2_DEBUG
    localparam integer SS_READBACK = 1;         // the load's read-back pass (T-SS-READBACK): debug build only
`else
    localparam integer SS_READBACK = 0;
`endif
    /* verilator lint_off UNUSEDSIGNAL */
    logic        rb_check;                      // the read-back's compare strobe and slot word (debug build)
    logic [63:0] rb_slot;
    /* verilator lint_on UNUSEDSIGNAL */
    toaplan_state_hps #(.READBACK(SS_READBACK)) state_host (
        .clk(clk_sys), .rst(rst_plat), .media_ready(ss_media_ready), .inhibit(hs_busy), .keys(fo_ss ? 11'd0 : ps2_key),
        .buttons(fo_ss ? 32'd0 : ui_word), .menu_slot(status[3:2]), .auto_next(status[4]),
        .menu_save(status[5] && !fo_ss), .menu_load(status[6] && !fo_ss), .claim(ss_claim), .slot_update(ss_slot_update),
        .info_req(ss_info_req), .selected_slot(ss_slot), .info(ss_info), .halt_req(halt_req), .halt_load(halt_load),
        .halt_ready(halt_cap_ready), .halt_release(halt_release), .halt_fail(halt_fail), .halt_untouched(halt_untouched),
        .halt_abort((fail_reset && !halt_fail_d) || gave_up), .stream_words(ss_words),
        .game_id(ss_game), .stream_index(st_index), .stream_capture(st_capture),
        .stream_restore(st_restore), .stream_data(st_wdata), .stream_valid(st_valid), .stream_ready(st_ready),
        .stream_fault(st_fault), .stream_q(st_q), .chk_valid(chk_valid), .chk_index(chk_index), .chk_word(chk_word),
        .chk_refuse(chk_refuse), .chk_code(chk_code), .mem_request(slot_request), .mem_write(slot_write),
        .mem_addr(slot_addr), .mem_data(slot_data), .mem_ready(slot_ready && !plant_ddr),
        .mem_response(slot_response && !plant_ddr), .mem_result(slot_result), .rb_check(rb_check), .rb_slot(rb_slot)
    );
    always_ff @(posedge clk_sys) begin
        if (rst_plat || !plant[0]) plant_ddr <= 1'b0;
        else if (slot_request && slot_ready) plant_ddr <= 1'b1;
    end
    always_ff @(posedge clk_sys) if (frame_start && !hold68) acc_fs <= {ck_st[31:5], 5'd0};
    t2_state_check slot_check (
        .clk(clk_sys), .rst(rst_plat), .dual(dual_q), .ld_crc(ld_crc), .acc_fs(acc_fs), .chk_valid(chk_valid),
        .chk_index(chk_index), .chk_word(chk_word), .chk_refuse(chk_refuse), .chk_code(chk_code)
    );
    // the word map: plant 27 inverts bit 0 of the 100th payload word on its way to the owner
    logic        rq_valid, rq_write, rs_ack, rs_fault;
    logic [7:0]  rq_dev;
    logic [15:0] rq_word;
    logic [31:0] rq_wdata, rs_rdata;
    t2_state_map word_map (
        .clk(clk_sys), .rst(rst_board), .board(board_r), .file_index(st_index), .capture_request(st_capture),
        .capture_valid(st_valid), .capture_word(st_q), .restore_valid(st_restore),
        .restore_word(st_wdata ^ {63'd0, plant[3] && st_index == 19'd99}), .restore_ready(st_ready),
        .rq_valid(rq_valid), .rq_write(rq_write), .rq_dev(rq_dev), .rq_word(rq_word), .rq_wdata(rq_wdata),
        .rs_ack(rs_ack), .rs_fault(rs_fault), .rs_rdata(rs_rdata), .fault(st_fault)
    );
    // the transport: t2_board's 16 answer lanes, then the top's 8
    logic              ss_go, ss_rd, ss_write;
    logic [7:0]        ss_dev;
    logic [15:0]       ss_word;
    logic [31:0]       ss_wdata;
    logic [23:0]       ss_ack, ss_step;
    logic [23:0][31:0] ss_rdata;
    t2_state_xport #(.NA(24)) xport (
        .clk(clk_sys), .rst(rst_board), .rq_valid(rq_valid && !fo_ss), .rq_write(rq_write), .rq_dev(rq_dev),
        .rq_word(rq_word), .rq_wdata(rq_wdata), .rs_ack(rs_ack), .rs_fault(rs_fault), .rs_rdata(rs_rdata),
        .frozen(frozen_q), .ss_go(ss_go), .ss_rd(ss_rd), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word),
        .ss_wdata(ss_wdata), .a_ack(ss_ack), .a_rdata(ss_rdata), .a_step(ss_step)
    );
    assign ss_step[23:16] = 8'd0;
    assign {ss_ack[23:22], ss_rdata[23], ss_rdata[22]} = '0;
    // lane 16: t2_clocken (written on boards 0-1; on 2-4 its phase at the frame start, checked by the verify pass)
    logic [31:0] ck_w;
    logic        ck_wl;
    t2_ss_word #(.DEV(t2_state_pkg::DEV_CLOCKEN)) ss_clocken (.clk(clk_sys), .rst(rst_board), .ss_go(ss_go),
        .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(ss_ack[16]),
        .rdata(ss_rdata[16]), .st_load(ck_wl), .st_in(ck_w), .st_out(dual_q ? acc_fs : {ck_st[31:5], 5'd0}));
    assign ck_ld = ck_wl && !dual_q;
    assign ck_in = ck_w;
    // lane 17: the palette RAM
    /* verilator lint_off PINCONNECTEMPTY */
    t2_ss_ram #(.DEV(t2_state_pkg::DEV_PAL), .DW(16), .AW(11), .LAT(2), .WORDS(16'd1024)) ss_pal (.clk(clk_sys),
        .rst(rst_board), .ss_go(ss_go), .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata),
        .ack(ss_ack[17]), .rdata(ss_rdata[17]), .m_own(), .m_en(pa_en), .m_we(pa_we), .m_addr(pa_a), .m_wdata(pa_wd),
        .m_q(pa_q));
    /* verilator lint_on PINCONNECTEMPTY */
    // lane 18: the GP9001's regions 0-3 (the raster's interrupt latch written alone)
    t2_ss_gp #(.DEV0(t2_state_pkg::DEV_GP_FE)) ss_gp (.clk(clk_sys), .rst(rst_board), .ss_go(ss_go),
        .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(ss_ack[18]),
        .rdata(ss_rdata[18]), .st_valid(gs_valid), .st_ready(gs_ready), .st_write(gs_write), .st_region(gs_region),
        .st_index(gs_index), .st_wdata(gs_wdata), .st_done(gs_done), .st_rdata(gs_rdata), .st_err(gs_err),
        .vint_load(gp_vint_load), .vint_in(gp_vint_in));
    // lane 19: the halt's own words {posi, pos68, {class of board, long frame, posy}, ld_crc}; a load's positions
    logic         hw_ld;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [127:0] hw_in;                        // a load takes the positions; ld_crc and the classes were checked
    /* verilator lint_on UNUSEDSIGNAL */
    logic [21:0]  rb68, rbi, rby;               // the positions read: the slot's during a load (the read-back), else this halt's
    assign {rbi, rb68, rby} = halt_load ? {spi, sp68, spy} : {posi, pos68, posy};
    t2_ss_word #(.DEV(t2_state_pkg::DEV_HALT), .NW(4)) ss_halt (.clk(clk_sys), .rst(rst_board), .ss_go(ss_go),
        .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(ss_ack[19]),
        .rdata(ss_rdata[19]), .st_load(hw_ld), .st_in(hw_in),
        .st_out({10'd0, rbi, 10'd0, rb68, dual_q, frame_long, 8'd0, rby, ld_crc}));
    always_ff @(posedge clk_sys) if (hw_ld) {spi, sp68, spy} <= {hw_in[117:96], hw_in[85:64], hw_in[53:32]};
    // lane 20: Ghox's joystick option (two words)
    logic        gj_ld;
    logic [63:0] gj_in, gj_st;
    t2_ss_word #(.DEV(t2_state_pkg::DEV_GHOX), .NW(2)) ss_ghox (.clk(clk_sys), .rst(rst_board), .ss_go(ss_go),
        .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(ss_ack[20]),
        .rdata(ss_rdata[20]), .st_load(gj_ld), .st_in(gj_in), .st_out(gj_st));
    // lane 21: the score module's word
    logic        sc_ld;
    logic [31:0] sc_in, sc_word;
    t2_ss_word #(.DEV(t2_state_pkg::DEV_SCORE)) ss_score (.clk(clk_sys), .rst(rst_board), .ss_go(ss_go),
        .ss_write(ss_write), .ss_dev(ss_dev), .ss_word(ss_word), .ss_wdata(ss_wdata), .ack(ss_ack[21]),
        .rdata(ss_rdata[21]), .st_load(sc_ld), .st_in(sc_in), .st_out(sc_word));
    // high scores (9.2): the hiscore.dat layout on index 5, the score file on index 2; neither reaches the loader
    logic        hs_scan_tick, hs_hold_req, hs_held, hs_halt_req;
    logic        hs_svc_req, hs_svc_write, hs_svc_owns, hs_svc_ready, hs_svc_done, hs_cpu_wr;
    logic [14:0] hs_svc_addr, hs_cpu_addr;
    logic [15:0] hs_svc_data, hs_svc_q;
    logic [1:0]  hs_svc_lanes, hs_cpu_lanes;
    always_ff @(posedge clk_sys) hs_scan_tick <= gp_ce && gp_line == 9'd128 && gp_g == 10'd0;   // once a frame, mid-display
    t2_score score (
        .clk(clk_sys), .rst_plat(rst_plat), .rst_board(rst_board), .fo_hs(fo_hs), .use_halt(1'b0),
        .ioctl_download(ioctl_download), .ioctl_upload(ioctl_upload), .ioctl_wr(ioctl_wr), .ioctl_index(ioctl_index),
        .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_din(hs_din), .ioctl_upload_req(hs_upload_req),
        .osd_status(OSD_STATUS), .autosave(status[7]), .save_cmd(status[8]), .layout_valid(hs_layout_valid),
        .scan_tick(hs_scan_tick), .ss_busy(ss_claim || hold68), .hs_busy(hs_busy), .ss_fail_clear(fail_reset),
        .svc_req(hs_svc_req), .svc_write(hs_svc_write), .svc_owns(hs_svc_owns), .svc_addr(hs_svc_addr),
        .svc_data(hs_svc_data), .svc_lanes(hs_svc_lanes), .svc_ready(hs_svc_ready), .svc_done(hs_svc_done),
        .svc_q(hs_svc_q), .cpu_wr(hs_cpu_wr), .cpu_addr(hs_cpu_addr), .cpu_lanes(hs_cpu_lanes),
        .hs_hold_req(hs_hold_req), .hs_held(hs_held), .hs_halt_req(hs_halt_req), .hs_halt_ok(halt_ready && hs_halt_req),
        .st_load(sc_ld), .st_in(sc_in), .st_out(sc_word)
    );
`ifdef T2_DEBUG
    // Debug build: the read-back's result and the halt's abandons in DBG8 (16 x 32, JTAG-readable), one word a clock
    logic [3:0]  d8_a, d8_w;                    // (a) the word read from the block, the word written a clock later
    logic [31:0] d8_q;
    always_ff @(posedge clk_sys) begin
        d8_a <= d8_a + 4'd1;
        d8_w <= d8_a;
    end
    t2_ss_readback ss_readback (
        .clk(clk_sys), .rst(rst_plat), .rb_check(rb_check), .rb_slot(rb_slot), .cap_word(st_q), .index(st_index),
        .last_index(ss_words - 19'd1), .capture(st_capture), .rq_valid(rq_valid), .rq_dev(rq_dev), .rq_word(rq_word),
        .rs_ack(rs_ack), .rs_fault(rs_fault), .bank_valid(sc_word[2]), .abandoned(halt_abandoned), .gave_up(gave_up),
        .cpu_decided(cpu_decided), .ym_halt(ym_halt), .ym_frozen(ym_frozen), .pos68(pos68), .posi(posi), .posy(posy),
        .rd_addr(d8_a), .rd_data(d8_q)
    );
    /* verilator lint_off PINCONNECTEMPTY */
    altsyncram #(
        .operation_mode("SINGLE_PORT"), .width_a(32), .widthad_a(4), .numwords_a(16), .outdata_reg_a("UNREGISTERED"),
        .ram_block_type("M10K"), .intended_device_family("Cyclone V"), .lpm_type("altsyncram"),
        .lpm_hint("ENABLE_RUNTIME_MOD=YES,INSTANCE_NAME=DBG8"), .power_up_uninitialized("FALSE")
    ) dbg8 (.clock0(clk_sys), .address_a(d8_w), .data_a(d8_q), .wren_a(1'b1), .q_a());
    /* verilator lint_on PINCONNECTEMPTY */
`endif

    // Ghox's joystick option on the spinner set: Left / Right as dial steps, after the pads' or input player's spinners
    logic gj_set;                               // the spinner set: board 4, not a joystick variant
    assign gj_set = t2_board_pkg::spinner_set(board_id, variant);
    t2_ghox_joy #(.QSTEP(t2_board_pkg::GHOX_JOY_QSTEP)) ghox_joy (
        .clk(clk_sys), .rst(rst_plat), .spin_set(gj_set), .joy_mode(status[9]),
        .fo_gj(fo_gj), .hold(hold68), .vblank(pvblank), .lr1({ctl_p1.left, ctl_p1.right}),
        .lr2({ctl_p2.left, ctl_p2.right}), .pad1(pad_spin1), .pad2(pad_spin2), .spin1(brd_spin1), .spin2(brd_spin2),
        .st_load(gj_ld), .st_in(gj_in), .st_out(gj_st)
    );

`ifdef MISTER_FB
    // Rotation through the DDR framebuffer, its writes and the save-state slots sharing DDRAM through the arbiter
    // (FO-SS: screen_rotate's own port, as before save states); the rotated picture blank until a fresh frame.
    logic [7:0]  rot_burst, rot_be, ddr_be;
    logic [28:0] rot_addr, ddr_addr;
    logic [63:0] rot_data, ddr_data;
    logic        rot_we, rot_rd, rot_drained, rot_overflow, rot_blank, ddr_rd, ddr_we, rot_vs_q;
    always_ff @(posedge clk_sys) rot_vs_q <= VGA_VS;   // the frame end as toaplan_state_rotated's
    screen_rotate rotation (
        .CLK_VIDEO(clk_sys), .CE_PIXEL(CE_PIXEL), .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS), .VGA_DE(VGA_DE), .rotate_ccw(1'b1), .no_rotate(!rotate), .flip(flip),
        .video_rotated(video_rotated), .FB_EN(FB_EN), .FB_FORMAT(FB_FORMAT), .FB_WIDTH(FB_WIDTH),
        .FB_HEIGHT(FB_HEIGHT), .FB_BASE(FB_BASE), .FB_STRIDE(FB_STRIDE), .FB_VBL(FB_VBL), .FB_LL(FB_LL),
        .DDRAM_CLK(DDRAM_CLK), .DDRAM_BUSY(fo_ss ? DDRAM_BUSY : 1'b0), .DDRAM_BURSTCNT(rot_burst),
        .DDRAM_ADDR(rot_addr), .DDRAM_DIN(rot_data), .DDRAM_BE(rot_be), .DDRAM_WE(rot_we), .DDRAM_RD(rot_rd)
    );
    toaplan_state_ddr #(.VIDEO_BITS(6)) shared_ddr (   // 64 entries: absorbs a DDR stall at HQ2x's write rate
        .clk(clk_sys), .reset(rst_board), .frame_end(VGA_VS && !rot_vs_q), .video_write(rot_we && !fo_ss),
        .video_addr(rot_addr), .video_data(rot_data),
        .video_be(rot_be), .video_overflow(rot_overflow), .video_drained(rot_drained),
        .slot_window(!fbuf || v_hblank || v_vblank), .slot_request(slot_request), .slot_write(slot_write),
        .slot_addr(slot_addr), .slot_data(slot_data), .slot_ready(slot_ready), .slot_response(slot_response),
        .slot_result(slot_result), .ddr_busy(DDRAM_BUSY), .ddr_valid(DDRAM_DOUT_READY), .ddr_input(DDRAM_DOUT),
        .ddr_read(ddr_rd), .ddr_write(ddr_we), .ddr_addr(ddr_addr), .ddr_output(ddr_data), .ddr_be(ddr_be)
    );
    assign {DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_WE, DDRAM_RD} = fo_ss ?
        {rot_burst, rot_addr, rot_data, rot_be, rot_we, rot_rd} : {rot_burst, ddr_addr, ddr_data, ddr_be, ddr_we, ddr_rd};
    toaplan_state_rotated restored_bank (
        .clk(clk_sys), .rst(rst_board), .restore_blank(halt_blank), .video_vs(VGA_VS), .video_write(rot_we),
        .video_drained(rot_drained), .video_overflow(rot_overflow), .writer_bank(rot_addr[21:20]),
        .display_bank(FB_BASE[24:23]), .blank(rot_blank)
    );
    assign FB_FORCE_BLANK = fbuf && rot_blank && !fo_ss;
`else
    assign video_rotated = 1'b0;
    assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;
    assign {slot_ready, slot_response, slot_result} = '0;
`endif

    // User LED: lit while the board is held in reset.
    assign LED_USER = rst_board;

`default_nettype wire
endmodule
