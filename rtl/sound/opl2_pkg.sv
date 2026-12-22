// SPDX-License-Identifier: LGPL-3.0-or-later
// Core-side package for opl2_fpga_MiSTer 063fcb9: the YM3812 at phiM 3.375 MHz on the 81 MHz clk_sys (PHASE5_PIPIBIBIS_PLAN 5.5).
// From gtaylormb/opl2_fpga_MiSTer 063fcb9 src/opl2_pkg.sv (Greg Taylor) by way of Arcade-Toaplan1_MiSTer ba9ce36 rtl/opl2_pkg.sv (9e58698a); clock values and the O8 switches ours.
/*******************************************************************************
#   +html+<pre>
#
#   FILENAME: opl2_pkg.sv
#   AUTHOR: Greg Taylor     CREATION DATE: 13 Oct 2014
#
#   DESCRIPTION:
#   Generates a clk enable pulse based on the frequency specified by
#   OUTPUT_CLK_EN_FREQ.
#
#   CHANGE HISTORY:
#   13 Oct 2014        Greg Taylor
#       Initial version
#
#   Copyright (C) 2014 Greg Taylor <gtaylor@sonic.net>
#
#   This file is part of OPL3 FPGA.
#
#   OPL3 FPGA is free software: you can redistribute it and/or modify
#   it under the terms of the GNU Lesser General Public License as published by
#   the Free Software Foundation, either version 3 of the License, or
#   (at your option) any later version.
#
#   OPL3 FPGA is distributed in the hope that it will be useful,
#   but WITHOUT ANY WARRANTY; without even the implied warranty of
#   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#   GNU Lesser General Public License for more details.
#
#   You should have received a copy of the GNU Lesser General Public License
#   along with OPL3 FPGA.  If not, see <http://www.gnu.org/licenses/>.
#
#   Original Java Code:
#   Copyright (C) 2008 Robson Cozendey <robson@cozendey.com>
#
#   Original C++ Code:
#   Copyright (C) 2012  Steffen Ohrendorf <steffen.ohrendorf@gmx.de>
#
#   Some code based on forum posts in:
#   http://forums.submarine.org.uk/phpBB/viewforum.php?f=9,
#   Copyright (C) 2010-2013 by carbon14 and opl3
#
#******************************************************************************/
`timescale 1ns / 1ps
`default_nettype none

/* verilator lint_off UNUSEDPARAM */
// upstream's full set of package constants is kept, some unused by the module (and the timer intervals since O5)
package opl2_pkg;
    // the chip's clock: phiM = 81 MHz / 24 = 3.375 MHz, one sample every 72 phiM
    localparam CLK_FREQ = 81e6; // clk_sys
    localparam int CLK_DIV_COUNT = 1728; // 81 MHz / 1,728 = 46,875 Hz = phiM / 72, exact
    localparam DAC_OUTPUT_WIDTH = 16;
    localparam INSTANTIATE_TIMERS = 1; // the Z80's /INT
    localparam INSTANTIATE_MASTER_HOST_CDC = 0; // the Z80 runs on clk_sys
    localparam INSTANTIATE_SAMPLE_DAC_CDC = 0; // the sample stays in clk_sys, where the audio path runs
    localparam INSTANTIATE_TRICK_SW_DETECTION = 0; // not used
    localparam NUM_LEDS = 0; // not used
    localparam bit O8_LLE_IRQ = 1'b1; // patch O8: the timer flags and /IRQ at YM3812-LLE's points (PLAN D46)
    localparam bit O8_LLE_REG4 = 1'b1; // patch O8: register 4's D7 = 0 bits at LLE's write point, with O8_LLE_IRQ (PLAN D52)

    /*
     * do not change below this line
     */
    localparam DESIRED_SAMPLE_FREQ = 46.875e3; // 3.375 MHz / 72
    localparam ACTUAL_SAMPLE_FREQ = CLK_FREQ/CLK_DIV_COUNT;

    localparam NUM_REG_PER_BANK = 'hF6;
    localparam REG_FILE_DATA_WIDTH = 8;
    localparam REG_TIMER_WIDTH = 8;
    localparam REG_MULT_WIDTH = 4;
    localparam REG_FNUM_WIDTH = 10;
    localparam REG_BLOCK_WIDTH = 3;
    localparam REG_WS_WIDTH = 2;
    localparam REG_ENV_WIDTH = 4;
    localparam REG_TL_WIDTH = 6;
    localparam REG_KSL_WIDTH = 2;
    localparam REG_FB_WIDTH = 3;

    localparam SAMPLE_WIDTH = 16;
    localparam DAC_LEFT_SHIFT = signed'(DAC_OUTPUT_WIDTH - SAMPLE_WIDTH - 2) < 0 ? 0 : DAC_OUTPUT_WIDTH - SAMPLE_WIDTH - 3;
    localparam FINAL_ENV_WIDTH = 11;
    localparam OP_OUT_WIDTH = 13;
    localparam PHASE_ACC_WIDTH = 20;
    localparam PHASE_FINAL_WIDTH = 10;
    localparam VIB_VAL_WIDTH = REG_FNUM_WIDTH - 7;
    localparam ENV_SHIFT_WIDTH = 2;
    localparam TREMOLO_MAX_COUNT = 13*1024;
    localparam TREMOLO_INDEX_WIDTH = $clog2(TREMOLO_MAX_COUNT);
    localparam AM_VAL_WIDTH = TREMOLO_INDEX_WIDTH - 8;
    localparam KSL_ADD_WIDTH = 8;

    localparam NUM_BANKS = 1;
    localparam NUM_OPERATORS_PER_BANK = 18;
    localparam NUM_CHANNELS_PER_BANK = 9;
    localparam BANK_NUM_WIDTH = $clog2(NUM_BANKS);
    localparam OP_NUM_WIDTH = $clog2(NUM_OPERATORS_PER_BANK);

    // the timer steps: 288 and 1,152 phiM (6,912 and 27,648 clocks); with O5 they are 4 and 16 samples of the prescaler
    localparam TIMER1_TICK_INTERVAL = 288.0/3.375e6;
    localparam TIMER2_TICK_INTERVAL = 1152.0/3.375e6;

    typedef enum logic [2:0] {
        OP_NORMAL,
        OP_BASS_DRUM,
        OP_HI_HAT,
        OP_TOM_TOM,
        OP_SNARE_DRUM,
        OP_TOP_CYMBAL
    } operator_t;

    typedef struct packed {
        logic valid;
        logic [REG_FILE_DATA_WIDTH-1:0] address;
        logic [REG_FILE_DATA_WIDTH-1:0] data;
    } opl2_reg_wr_t;

    typedef struct packed {
        logic valid;
        logic [$clog2(NUM_OPERATORS_PER_BANK)-1:0] op_num;
        logic signed [OP_OUT_WIDTH-1:0] op_out;
    } operator_out_t;
endpackage
/* verilator lint_on UNUSEDPARAM */
`default_nettype wire
