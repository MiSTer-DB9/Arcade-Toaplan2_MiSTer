# Accuracy questions

Where this core stands on accuracy: what was measured, what comes from documents, what was taken from MAME or from the earlier per-game cores, and what is our own guess. Every open point is listed with the measurement on a real board that would settle it.

The five boards are Teki Paki / Whoopee!! (TP-020), Ghox (TP-021), Truxton II (TP-024), Pipi & Bibis (TP-025) and Snow Bros. 2 (TP-033). All five use one GP9001 video chip.

## How decisions were made

Each behaviour of the core was given the best source available, in this order:

1. **Measured on the board itself.**
2. **Measured on another board with the same chip or circuit.** These are called *transfers* below. They are listed as unverified on the board they are used for.
3. **Documents for the board or its chips.** The board's own factory documents (DIP sheets, manuals), chip makers' data sheets, parts and values read from photos of the board, and gate-level chip models made from die photos (YM3812-LLE and Nuked-OPM, both by nukeykt).
4. **A sibling board's schematic.** Knuckle Bash (TP-023) is the only Toaplan GP9001 board with a full schematic. Some points come from Toaplan 1 drawings (Out Zone, TP-018).
5. **The game's own program.** What the code shows the hardware must do.
6. **MAME.** Used only as a functional reference: memory maps, register layouts, which bit does what. It is never the yardstick for timing, pitch, tempo or levels.
7. **The earlier per-game MiSTer cores, then our own approximation.** Where none of the above exists, the core takes the setting of that game's per-game core (listed in the README). It takes only their deliberate settings, not their evident bugs. If there is no per-game core setting either, the core makes its own choice, and the choice is listed here.

A lower source never overrides a higher one.

## Where the core stands

About 150 behaviours were tracked one by one. Counted by the main source of each:

| Main source | Share |
|---|---|
| Measured on hardware (on the board itself or a sibling with the same chip) | about 20 % |
| Schematics, data sheets, factory documents, photos, die-derived chip models | about 33 % |
| Read from the games' own programs | about 14 % |
| MAME | about 18 % |
| Earlier per-game cores, or our own approximation | about 15 % |

About a quarter of the behaviours (37) are only partly covered by good evidence. A measurement, schematic or data sheet settles one part, and the rest is a detail that nothing better covers, so it comes from MAME or is our own choice. For example, Knuckle Bash's schematic shows how DTACK is wired, and the core follows it. But it can't show how long the GP9001 takes inside before it answers, so that delay is a guess. A measurement may also cover some boards but not others, and a data sheet may be silent on a point. Each of those parts is listed below.

Some context for those numbers:

- **Most hardware measurements were made by other people, many on sibling boards.** The video timing comes from scope work published by 6t8k, marqs and invzim, partly on V-V (TP-027) and Batsugun (TP-030). The GP9001's sprite and interrupt behaviour comes from diagnostic-ROM measurements on a Battle Garegga board.
- **Testing the core on a MiSTer checks the core, not the boards.** The core was compared frame by frame against MAME in simulation and checked on a MiSTer, but those tests produce no new board evidence.
- **Much of the MAME share is memory maps and register layouts.** The games' own accesses pin these down. The rest of the MAME share is listed below.
- **The approximations are mostly about the inside of custom chips and about audio.** That means wait states, exact timing within a line, and audio levels and filters.
- **By board:** Truxton II and Ghox are the best covered. Snow Bros. 2 is the weakest. Its clocks, audio stage and colour resistors are all unmeasured, and its 0x700000 line counter is a guess.

## The boards at a glance

| | Truxton II (TP-024) | Snow Bros. 2 (TP-033) | Pipi & Bibis (TP-025) | Teki Paki / Whoopee!! (TP-020) | Ghox (TP-021) |
|---|---|---|---|---|---|
| 68000 | 16 MHz, measured | 16 MHz; whether from the 16 MHz oscillator or the 32 MHz halved is a guess | 10 MHz, measured | 10 MHz, measured on Ghox and Pipi & Bibis | 10 MHz, measured |
| Video | 13.5 MHz, 263 lines, 59.4106 Hz, measured | 263 lines plus 68 GP9001 clocks, 59.3929 Hz, measured on four other GP9001 boards | 263 lines, measured on other boards | 263 lines, measured | 263 lines, measured on other boards |
| Interrupt | level 2 through /VPA (MAME) | level 4 (MAME, sibling schematic) | level 4 (MAME, sibling schematic) | level 4 (MAME, sibling schematic) | level 4 (MAME, sibling schematic); the program never unmasks it |
| Colour DAC | Knuckle Bash's resistor ladder (sibling schematic) | the same, unverified; this board's resistors can't be read | the same; the values on the photo agree | the same | the same |
| Sound CPU | none | none | Z80 at 3.375 MHz, measured | HD647180X at 5 MHz (documents) | HD647180X at 5 MHz (documents) |
| FM | YM2151 at 3.375 MHz (oscillator photo and the sibling board's divider) | YM2151 at 3.375 MHz (MAME, chosen by ear) | YM3812 at 3.375 MHz, measured | YM3812 at 3.375 MHz, measured on Pipi & Bibis | YM2151 at 3.375 MHz, measured |
| ADPCM | M6295, 4 MHz, pin 7 low, 24,242 Hz, measured | M6295 at 24,242 Hz, a guess (see below) | none | none | none |
| Audio path | Knuckle Bash's mixer and filter (sibling schematic) | no board stage: MAME's mix | the per-game core's level, flat | the per-game core's level, flat | the per-game core's level, flat; mono (factory sheet) |
| Inputs | through the HK-1000 (documents) | MAME's bit layout | Toaplan's bit layout (Toaplan 1 drawings) | Toaplan's bit order (Toaplan 1 drawings) | read by the MCU through the HK-1000; Toaplan's bit order |

## What was measured, and by whom

**Video timing.** Mostly published by 6t8k, marqs and invzim. Some of it was taken on these five boards, some on siblings:

- **Line period:** by scope on Tatsujin Oh (TP-024) and V-V (TP-027). On Teki Paki (TP-020) it was derived from the frame period and the 13.5 MHz video clock.
- **HSYNC width:** 4.840 µs by cursors on V-V, and 4.80 µs from the CSYNC width on Batsugun (TP-030).
- **VSYNC length:** measured on Batsugun and V-V, together with marqs' report from his boards.
- **Vertical layout** (where the picture starts and ends): one scope capture of V-V's blanking pin.
- **Not measured on any of the five boards:** HSYNC width, VSYNC width and vertical layout. The line length is unmeasured on Ghox, Pipi & Bibis and Snow Bros. 2.

**Snow Bros. 2's longer frame.** Snow Bros. 2 writes a value to the GP9001 that makes each frame 68 GP9001 clocks longer. The length is taken from four other boards with the same chip (V-V, Dogyuun, Batsugun, Knuckle Bash). For Snow Bros. 2 boards themselves, owners report only that upscalers struggle to lock to the stock frame.

**GP9001 behaviour.** These measurements come from a diagnostic ROM run on a Battle Garegga board:

- sprite visibility and overload;
- interrupt and status timing;
- the sprite list pointer.

They apply to these five boards as transfers. Snow Bros. 2 sets the GP9001 up with different values from the ones that test used.

**Clocks.** Measured on the boards themselves:

- the 68000 on Truxton II (16 MHz), Pipi & Bibis and Ghox (10 MHz);
- the 13.5 MHz video clock on Truxton II;
- the Z80 and YM3812 on Pipi & Bibis (3.375 MHz);
- the YM2151 on Ghox (3.375 MHz);
- the M6295 clock and pin 7 on Truxton II.

**The M6295 phrase end.** This comes from a measurement of a real MSM6295 on a CPS-1 board, published by Coin-Op Collection. Their raw data was not published.

**Truxton II palette writes.** Footage of a real Truxton II board at 59-60 fps shows no sparkle when the game writes the palette during the picture. The core follows the footage.

**Ghox first boss.** A board owner reports the high-score text flickering at the first boss explosion on a real Ghox (MAME Testers 00235).

**Documents used:**

- the Knuckle Bash (TP-023) schematic;
- Toaplan's factory DIP sheets and manuals;
- photos of each board;
- Hitachi's HD647180X and HD64180 manuals;
- Yamaha and OKI data sheets;
- the YM3812-LLE and Nuked-OPM die-derived models, used as references for the FM chips' timers.

## Measured on other boards (transfers)

These come from a sibling board with the same chip or circuit. They are unverified on the board they are used for.

- **Truxton II:**
  - the Garegga GP9001 results;
  - the interrupt line;
  - the M6295 phrase end.
  - From Knuckle Bash's schematic: the clock tree, the DTACK logic, the address decode's structure, the raster counter at 0x600000, the RESET instruction's reach, the colour DAC and the audio stage.
- **Snow Bros. 2:**
  - the longer frame;
  - the Garegga results, taken under the different set-up values Snow Bros. 2 writes;
  - the M6295 phrase end.
  - From Knuckle Bash: the clock tree, the DTACK logic and the colour ladder.
  - Nothing of Knuckle Bash's audio stage is used here.
- **Pipi & Bibis:**
  - the frame length;
  - the Garegga results;
  - the interrupt line and status window.
  - From Knuckle Bash: the clock tree, the DTACK and shared-RAM structure, and the colour DAC.
  - From the Toaplan 1 Out Zone drawing: the Z80's control lines, the RESET instruction's reach and the input layout.
- **Teki Paki / Whoopee!!:**
  - the YM3812 clock (measured on Pipi & Bibis);
  - the 68000 clock (measured on Ghox and Pipi & Bibis);
  - the Garegga results;
  - the interrupt line and status window.
  - From Knuckle Bash: the clock tree, DTACK, the RESET instruction's reach and the colour DAC.
  - From Toaplan 1: the input bit order.
- **Ghox:**
  - the frame length;
  - the Garegga results (with the owner's flicker report);
  - the interrupt line and status window.
  - From Knuckle Bash: the clock tree, DTACK and shared-RAM structure, the RESET instruction's reach, the colour DAC, the YM2151's unconnected /IRQ and the YM3014 DAC.
  - From Toaplan 1: the input bit order.

## Open questions by area

Each entry gives what the core does, what that rests on, and what would settle it.

### Clocks

- **Snow Bros. 2 68000 clock.** The core runs it at 16 MHz. The board has 27, 32 and 16 MHz oscillators, and whether the 68000 takes the 16 MHz can or the 32 MHz can halved is not known.
  - *Would settle it:* a frequency counter on the 68000's clock pin.
- **Snow Bros. 2 YM2151 clock.** The core uses 3.375 MHz, as MAME does. MAME chose it by ear. Which oscillator feeds the YM2151 can't be read from the photo.
  - *Would settle it:* a counter on the YM2151's clock pin.
- **Snow Bros. 2 M6295 sample rate.** The core uses 24,242 Hz (a 4 MHz clock with pin 7 low), as current MAME and FBNeo do. MAME chose it in 2023 by ear against a board video. The program's own note lengths fit about 22.8 kHz, which is nearest to this choice. Older MAME versions use 20,455 Hz, a VGM rip uses 25,000 Hz, and another source uses 30,303 Hz. None of the four rates comes from a measured board.
  - *Would settle it:* the frequency on the M6295's clock pin (pin 5) and the level of pin 7.
- **Truxton II YM2151 clock.** The core uses 27 MHz / 8 = 3.375 MHz. The only frequency-counter reading was taken on a variant board. So this rests on the 27 MHz oscillator in the photo and the sibling board's divider.
  - *Would settle it:* a counter on YM2151 pin 24 of a common TP-024.

### Video timing

- **Sync widths and vertical layout.** These were measured on V-V and Batsugun (see above), not on any of these five boards. The line length is also unmeasured on Ghox, Pipi & Bibis and Snow Bros. 2.
  - *Would settle it:* a scope on HSYNC, VSYNC and the blanking pin of each board.
- **Horizontal layout.** The core uses 32 pixels of sync, a 54-pixel back porch, 320 active pixels and a 26-pixel front porch. These figures came from capture-device constants, not a scope.
  - *Would settle it:* a scope on HSYNC against the pixel clock.
- **Visible area.** 320 x 240, as MAME has it.
- **Snow Bros. 2 frame length.** The core makes each frame 263 lines plus 68 GP9001 clocks long (59.3929 Hz, against 59.4106 Hz on the other boards). That follows the value the program writes, as measured on four other GP9001 boards. Where inside the frame the 68 extra clocks go is the core's own choice.
  - *Would settle it:* a scope reading of the VSYNC period on a TP-033.

### GP9001 (graphics)

- **Register layout, VRAM layout, palette format, sprite fields.** These are as MAME has them. The games' own accesses pin them down.
- **Layer and sprite scroll offsets.** These are as MAME has them, but emulators disagree about them.
  - *Would settle it:* a capture of known scenes on a board.
- **Sprite list mirror at 0x1C00.** As MAME has it, but disputed.
- **Sprite against tile on a priority tie.** The sprite wins. This is our choice.
- **Sprites per line.** The core uses RaizingMD's draw-budget model and the overload rule measured on Battle Garegga, where an early part of the sprite list survives.
  - A Ghox owner reports the high-score text flickering at the first boss explosion. MAME doesn't show this, and the core has not been played to that point on a MiSTer.
  - *Would settle it:* a capture of the HI text during that explosion on a real Ghox.
- **Graphics ROM sizes and mirrors.** The sizes are MAME's. What reads past a ROM's end, and Snow Bros. 2's 512 KB window, are our choice.
- **VRAM writes while a row is being built.** The core reads each tile's entry when its graphics fetch reaches that tile, so a VRAM write made during a row reaches the row or not depending on the core's memory timing. The real chip's read schedule is unknown. Truxton II does write VRAM during the picture.
  - *Would settle it:* a crafted mid-row VRAM write, measured on a board.
- **Sprite capture and drawing.** The real GP9001 draws sprites into external frame buffers. The core draws them into line buffers, using RaizingMD's renderer. When the sprite list is taken, and how pixels line up with the blanking signal, are our choice.
- **GP9001 access time.** The core adds no wait state. The chip drives its own acknowledge, and its delay is not known.
  - *Would settle it:* a logic-analyser trace of the 68000's address strobe and DTACK on a GP9001 access.

### Interrupts and line counters

- **The frame interrupt.** One interrupt per frame, held until the program acknowledges it with a write to the GP9001 (as MAME). On Ghox only the set-up write acknowledges it.
  - The interrupt is level 4 on four boards and level 2 through /VPA on Truxton II, as MAME has them.
  - Where inside the line it fires is our choice. The line itself comes from the Garegga measurements.
- **The GP9001's status window.** When the chip accepts a VRAM write inside its status window, and when the status is sampled, are our choices.
  - *Would settle it:* a logic analyser on the GP9001's bus.
- **Truxton II line counter at 0x600000.** The core counts lines with Knuckle Bash's counter.
  - The boot's RAM tests and font upload run only while the counter reads 0xF0-0xFE. That is 18 lines a frame in the core, against MAME's 15, so the core's boot ends 57 frames before MAME's.
  - What isn't settled is whether the line where VSYNC starts reloads the counter or counts. If it reloads, the window is 17 lines, and a real board's boot would end up to about 16 frames after the core's.
  - *Would settle it:* a probe on U60 / U61, or counting frames from power-on to the first picture on a board (the core takes 593).
- **Snow Bros. 2 line counter at 0x700000.** The core makes it a 10-bit line count reset at VSYNC, with bit 15 as HSYNC. This was chosen because the program's wait routine is Truxton II's with its branch flipped. MAME has no counter here, and the per-game core reads the jumpers there instead. This is a guess.
  - With this counter the game waits for the next blank whenever its interrupt work starts late, so it runs one frame behind MAME from the end of the boot. It also drops a frame when one overruns: 6 times in 1,800 frames of attract and 9 times in 3,000 frames of four-player play.
  - *Would settle it:* a probe on U40 / U42, or dumps of the GALs SB01-SB03.
- **Jumper bit 5 on Pipi & Bibis and Teki Paki.** It reads 0, as in MAME and the per-game cores. Both programs test bit 5 before VRAM writes, and TP-025 has five jumpers (JP7-JP11), so the bit may mean something.
  - *Would settle it:* which bit each jumper drives, and where bit 5 comes from.

### Bus, memory maps and inputs

- **DTACK and wait states.** Every board's DTACK timing is our choice, built on Knuckle Bash's DTACK logic.
  - *Would settle it:* a logic-analyser trace of address strobe and DTACK on each board.
- **Shared RAM (Pipi & Bibis: 68000 and Z80; Ghox: 68000 and MCU).** Neither CPU waits.
  - TP-025's photo shows a single-port 2 KB RAM. Every Toaplan drawing on file arbitrates shared RAM by a bus request, but how these two boards do it is not known.
  - Each CPU reads the byte as it stands a few clocks before it latches, as the per-game cores' dual-port RAMs do.
  - Ghox's shared RAM starts at 0 on power-up, where a board's would be random. Neither game's mailbox races.
  - *Would settle it:* a drawing or trace of the arbitration on TP-025 or TP-021.
- **Memory maps.** The maps are MAME's. The decode details are the per-game cores' or our choice: sizes, mirrors, the upper byte of byte-wide ports, and what an unmapped read returns.
  - On Truxton II and Snow Bros. 2 a selected but unconnected address reads 0xFFFF, and an access with A23 high gets no DTACK.
  - On Pipi & Bibis and Teki Paki an unmapped address reads 0x0000.
  - On Ghox it reads 0xFFFF, as in its per-game core (MAME reads 0x0000). On `ghoxj` this makes the INPUT CHECK page's two sums count down a frame at a time. It has no gameplay effect.
  - *Would settle it:* the decode PALs, and a probe of the data bus on an unconnected read.
- **Snow Bros. 2 word reads.** A 16-bit read of an input port or a sound chip returns 0x00 in the upper byte, as in MAME. Snow Bros. 2 keeps some of these as whole words.
  - *Would settle it:* a probe on D15-D8 during such a read.
- **Snow Bros. 2 inputs.** MAME's bit layout, with idle level 0. The board has two coin inputs. Players 3 and 4's coins are mapped onto them, which is a MiSTer choice.
- **Coin counters and lockouts (Pipi & Bibis, Teki Paki, Ghox).** The latch is kept with MAME's bits and drives no output. Its reset value is our choice.
- **The 68000's RESET instruction:**
  - On Truxton II it resets the YM2151 and the M6295. On Teki Paki and Ghox it resets the MCU and the FM chip. Both follow Knuckle Bash's schematic.
  - On Pipi & Bibis it resets the Z80 and the YM3812, following the Toaplan 1 drawings.
  - On Snow Bros. 2 it reaches nothing, as in its per-game core.
  - MAME and the per-game cores mostly reset less or nothing.
  - Teki Paki and Ghox execute RESET once, at power-on, before any FM write. Truxton II also runs it when leaving test mode, where it silences any held FM notes at once.
  - *Would settle it:* continuity from the 68000's RESET pin to those chips' reset pins.
- **Ghox spinner.** Each read returns the change since the last read, wrapping at 256, as the per-game core and MAME do. One count moves the hero 1 or 2 pixels. The encoder's steps per turn are unknown.
  - *Would settle it:* the encoder resolution and the counter circuit on a board.
- **Ghox button timing.** The MCU copies the inputs to shared RAM once per music tick, so a press can reach the game a frame apart from MAME. This comes from reading the program.
  - *Would settle it:* frames from a button edge to the 68000's copy, on a board.
- **Truxton II button 3.** Button 3 is kept. The fast-scroll debug bit is left out. Whether TP-024 wires JAMMA pin 24 is unknown.
- **Tilt.** Not provided. No factory sheet shows a tilt input.

### Sound CPUs

- **Pipi & Bibis Z80.**
  - The memory map is MAME's, and the program uses exactly that map.
  - The decode is exact, and unmapped reads return 0xFF, as in the per-game core (MAME returns 0x00). The program makes no such reads.
  - /WAIT and /NMI are tied high, as on Toaplan 1's Out Zone drawing.
  - *Would settle it:* a trace of the Z80's decoder and control lines.
- **HD647180X (Teki Paki, Ghox).** The instruction timing follows Hitachi's manual. Several points remain open:
  - Its internal RAM is not cleared at reset, as in the per-game cores.
  - The first memory refresh comes 10 states after reset, as in the Toaplan 1 core. The programs switch refresh off at boot.
  - External I/O takes one wait state. Two pages of Hitachi's manual disagree on this.
  - On Ghox, the MCU's undriven address pins read high (a pull-up, our choice).
  - Features no program uses are simplified: the pins during internal cycles, serial-port reset bits, unused port pins, DMA request forcing, and the free-running counter.
  - Of the HD64180-only instructions, only OTIM (the one Ghox runs) is built.
  - If a program moved the internal I/O block, its wait states would be wrong. No game here moves it.
  - *Would settle it:* a logic analyser on a board-mounted HD647180's pins.
- **Teki Paki sound command latch.** The latch's function is MAME's. The write strobe, the set and clear priority, and the MCU's decode (status at 0x83, 0xFF on unmapped reads) are the per-game core's. The reset value is our choice.
  - *Would settle it:* a trace of the latch and the MCU's decode on a TP-020.
- **Ghox start-up.** The 68000 and the MCU are released from reset one clock apart. The start-up handshake completes in the same frame as in MAME.
  - *Would settle it:* the two CPUs' reset release, measured on a TP-021.
- **Ghox YM2151 interrupt.** The YM2151's /IRQ is not connected, following MAME and the sibling board.

### Sound chips

- **M6295 (Truxton II, Snow Bros. 2):**
  - **Status bits:** follow the OKI data sheet exactly.
  - **Output delay:** the sound itself comes out 1.6-3.3 samples (0.07-0.14 ms) later than the data sheet's figures, from JT6295's pipeline. The program can't see it, and no one can hear it.
  - **Busy voices:** a start on a busy voice is ignored, as in MAME.
  - **Phrase end:** a phrase ends before the byte at its stop address, and the voice holds its last value for two more samples. This follows the published measurement of a real MSM6295 and is provisional. The data sheet's figure suggests the stop byte is played.
  - **Level of one voice:** the core takes the sum of all four voices as full scale, so one voice plays 12.04 dB below it and four loud voices never clip. The OKI data sheet doesn't say which is right. The core follows both per-game cores. OKI documents its own two-channel chips (MSM6375, MSM6376) the same way.
  - **After reset:** every register is cleared, so the sample phase starts the same way on every boot. The chip's reset behaviour is not documented.
  - *Would settle it:* a scope on the M6295's output pin (DAO) against /WR, and one voice's swing at full level.
- **Snow Bros. 2 sample bank.** The latch's function is MAME's. Its reset value, a bank write just before a sample starts, and keeping the bank through the RESET instruction are our choices.
  - *Would settle it:* a logic probe on the latch output (M6295 ROM A18).
- **YM3812 timers (Pipi & Bibis, Teki Paki).**
  - Each timer steps on a free-running count, following the die-derived model. The original opl2_fpga module restarted it at each start.
  - The count's value at power-on is the per-game cores' (0).
  - One small difference from the die model remains: a stopped timer keeps its count, where the model zeroes it. No game here can see it.
  - *Would settle it:* a YM3812's first timer overflow timed from the start write at several phases.
- **YM2151 timer A (Truxton II, Snow Bros. 2, Ghox).** A timer start is taken at one point of the chip's 32-cycle frame, as in the die-derived Nuked-OPM model. The first period after a start can therefore be up to about 19 µs longer. Each game starts timer A once per power-on.
  - *Would settle it:* the first timer A overflow after a start, on a board.
- **Sound-chip read timing (Truxton II, Snow Bros. 2).** When the read byte is taken relative to the 68000's latch is our choice.

### Audio output and levels

No board's audio output level has been measured. The core's levels are its own figures, measured on a MiSTer.

- **Truxton II.** Its audio circuit isn't drawn anywhere, so the core uses Knuckle Bash's schematic: the M6295's low-pass filter (about 5.4 kHz), the music and voice mix (0.574 and 1.0) and the output network.
  - Two resistors on Truxton II's own board read differently from Knuckle Bash's parts with the same numbers. If the numbers mean the same parts, only the M6295 filter's corner would differ.
  - Not modelled: the volume pot and amplifier, the coupling capacitor's 2.8 Hz corner, the DAC's ultrasonic component and the op-amp's asymmetric clipping.
  - *Would settle it:* R20 and R23 and the filter capacitors read on a Truxton II, or a frequency sweep at the speaker output.
- **Snow Bros. 2.** There is no board audio stage in the core. The YM2151 and the M6295 are mixed at MAME's levels, 0.5 each.
  - Because of the M6295 level choice above, its voices and effects sit 12.04 dB below MAME's balance against the music.
  - The board's audio parts differ from Knuckle Bash's, and none of their values can be read.
  - *Would settle it:* the audio parts read on a TP-033, or a sweep at its speaker output.
- **Pipi & Bibis and Teki Paki.** The YM3812's output goes through the YM3014 DAC, doubled and limited to 16 bits, with no filter. That is the per-game cores' chain at their level.
  - The boards' audio parts are on their photos, but the values can't be read.
  - Toaplan 1's drawings of the same chip set are flat too.
  - Measured on a MiSTer against the per-game cores: the same pitch, tempo within 0.05 %, and levels within 0.5 dB.
  - *Would settle it:* the audio parts read on a board, or a sweep at its speaker output.
- **Ghox.** The YM2151's left and right outputs are averaged into mono at the per-game core's level, with no filter. The factory sheet shows mono.
  - Measured on a MiSTer against the per-game core: the same pitch and tempo, and levels within 0.07 dB.
  - *Would settle it:* the audio parts on a TP-021.

### Colour

- **The colour DAC.** Every board uses Knuckle Bash's resistor ladder. The level table itself is our choice.
  - Snow Bros. 2 has a third colour latch and 16 resistor positions whose values can't be read from the photo.
  - *Would settle it:* the resistor values read on each board.
- **Palette writes during the picture.** These don't show on screen. This follows real Truxton II footage. It is unmeasured on the other four boards.

### Truxton II text layer

- **Text position.** The text sits where MAME draws it: X origin 43 on a normal screen and 469 with Flip Screen on (the normal placement mirrored).
  - *Would settle it:* a photo or capture of the attract's skull screen with Flip Screen off and on.
- **After a board reset.** Each text line is built during the line before it, so on the first frame after a reset line 0 has no text. A board would show it.
- **The text fetch sequencer (U30)** is not modelled. The program can't observe it.

## Differences from MAME you might notice

- **Snow Bros. 2** runs one frame behind MAME from the end of the boot, and drops a frame where an interrupt handler starts late. This comes from the 0x700000 counter above.
- **Snow Bros. 2's** M6295 voices and effects are 12.04 dB quieter against the music than in MAME.
- **Truxton II's** boot ends 57 frames before MAME's, mostly through the line counter's 18-line window against MAME's 15.
- **Ghox:** a button press can reach the game a frame apart from MAME. On `ghoxj` the INPUT CHECK page's two sums count down.

## Known differences by design

These come from building the board in an FPGA with SDRAM. Each was tested to be invisible to the games.

- **Program ROM in SDRAM.** The 68000's program comes from a cache filled from SDRAM.
  - When a read misses, the 68000's clock is held at the point where it would see the late acknowledge, and the held clocks are given back straight afterwards. The 68000 never takes a wait state the board wouldn't, and every bus cycle keeps the board's length.
  - Against a reference whose program ROM never waits, over 1,800 frames, every picture, bus cycle and sound-chip write was identical on Truxton II, Pipi & Bibis, Teki Paki and Ghox.
  - Inside a frame the 68000 can run up to about half a microsecond behind the board. At every frame end it is back in step.
- **M6295 sample ROM in SDRAM.** The M6295's ROM is in SDRAM, behind a cache that fetches ahead.
  - On Truxton II's attract and Snow Bros. 2's attract, SOUND CHECK and four-player play, every sample was identical to a chip whose ROM answers at once.
- **One clock.** Every CPU clock is a fraction of one system clock, with one system clock of jitter, and the board reset is released at a frame start.
  - So every boot of the core is the same, where a board's clocks start at random and its RAM powers up with random contents.
  - Any one boot of the core is one a board could produce.
- **FM synthesis timing.** The YM3812 module computes all 18 operators in one burst per sample, so a register write reaches every operator at the next sample (under 21.3 µs). No program can read the difference.
- **Bus timing of the Z80-family CPUs.** The T80 core changes its bus signals on whole clock cycles, not half cycles. No program can see half a cycle.
- **Save states.** A save leaves the game's run unchanged. A load replays the game exactly from the save, on every board.
  - After a load the YM2151's registers are replayed and its timers, busy flag, interrupt and internal phase are set exactly. Only the YM2151 notes in progress at the save sound different (Truxton II, Snow Bros. 2, Ghox).
  - The YM3812 is restored in full.

## Known issues

- **Save and load timing:**
  - After a save or load the 68000 can run a few clocks off the schedule it would keep without one. In a long comparison on a MiSTer the picture differed in one frame only. A load still replays exactly.
- **Slow saves and loads on Teki Paki / Whoopee!!** (and sometimes Pipi & Bibis): a save or load can take 3-11 frames of retries, with a black picture meanwhile. It always succeeds.
- **Missed save keys:** a save or load key pressed in the exact last clock of a transfer is ignored. Press it again.
- **High scores and save states:** with Autosave NVRAM on, loading an older state rolls the high-score table back to the state's. The next autosave then writes that table, as on other MiSTer cores with both features.
- **Teki Paki high scores:** MAME's high-score entry starts one byte into the top-score field. A top score of 10,000,000 or more would restore without its first two digits.
- **Old button maps:** MiSTer reuses a saved button map for the same game name. A map saved by another core or an earlier version of this one can put buttons in the wrong place or leave them unassigned. Redefine the buttons for this core.
  - Truxton II and Ghox (the earlier per-game cores): Start, Coin and Pause.
  - Pipi & Bibis and Whoopee!!: Gal Cancel and the save shortcut.
  - Snow Bros. 2: Start for players 3 and 4.
- **Scandoubler with rotation:** with a Scandoubler Fx or Force Scandoubler on, the rotated or flipped HDMI picture is built from the doubled lines. The scaler then sizes it differently, smaller with Original and stretched unevenly with Full Screen. The Fx settings are meant for analog.
- **CRT V offset limits:** some V settings act as the nearest safe one.
  - With any line doubling on, V -2 acts as -1. At -2 the last doubled line would fall inside VSYNC.
  - On Direct Video and in Snow Bros. 2's longer frame, V -1 and -2 act as 0.
  - On Direct Video without doubling, V +13 and +14 act as +12 to keep at least one spare line at each edge. At V 0 the window has 13 lines above the picture and one below.
  - On Snow Bros. 2 over Direct Video with doubling on and H negative, V +14 acts as +13.
  - Large decreases in V on Direct Video take up to four frames to settle so the changing window does not clip the bottom row.
- **Saved Rotate setting (Ghox, Truxton II):** the Video Settings page moved Rotate to a new place in the saved settings. A Rotate = No saved before then reads as Yes once. Set it again.
- **Not yet checked on real displays:** the CRT H / V offsets and scanlines on an analog CRT, and Flip Screen on the analog output. Flip Screen is proven on HDMI.

## If you have a board

These measurements would settle the most, roughly in order of what they would change:

1. **Any of the five boards:** HSYNC width, VSYNC width and the blanking layout by scope. None of these has been measured on the boards themselves.
2. **Snow Bros. 2:**
   - the M6295 clock and its pin 7 level;
   - the YM2151 clock;
   - the 68000 clock source;
   - the VSYNC period;
   - a probe of the 0x700000 counter (U40 / U42) or dumps of the GALs SB01-SB03.
3. **Truxton II and Snow Bros. 2:** one M6295 voice's swing at the DAO pin, which decides the voices' level against the music.
4. **Any board:** a logic-analyser trace of address strobe and DTACK, on a work-RAM access and a GP9001 access, which would settle the wait states.
5. **Truxton II:** frames from power-on to the first picture, or a probe on U60 / U61, which would settle the boot length. Also R20 and R23 and the audio filter capacitors.
6. **Pipi & Bibis and Ghox:** how the shared RAM is arbitrated.
7. **Pipi & Bibis and Teki Paki:** which bit each jumper drives.
8. **Any board:** the audio parts or a sweep at the speaker output, and the colour resistor values.
9. **Ghox:** the spinner encoder's resolution, and a capture of the first boss explosion.
