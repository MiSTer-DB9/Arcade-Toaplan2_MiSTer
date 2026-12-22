// SPDX-License-Identifier: LGPL-3.0-or-later
// From gtaylormb/opl2_fpga_MiSTer 063fcb9 src/timer.sv lines 1-112, Greg Taylor, LGPL-3.0-or-later.
// Modified: patch O3 of Arcade-Toaplan1_MiSTer ba9ce36 and our O5 (PHASE5_PIPIBIBIS_PLAN 12.1); see patches/.
// Arcade-Toaplan2MD patch O5: steps from the free-running prescaler; ST1 taken at a sample event, ST2 at once (PLAN D38)
// opl2_fpga_MiSTer 063fcb9 + Toaplan1MD patch: no tick while halted, count and tick counter on the state port (PLAN 7.8 M2)
/*******************************************************************************
#   +html+<pre>
#
#   FILENAME: timer.sv
#   AUTHOR: Greg Taylor     CREATION DATE: 11 Jan 2015
#
#   DESCRIPTION:
#
#   CHANGE HISTORY:
#   11 Jan 2015    Greg Taylor
#       Initial version
#
#   Copyright (C) 2015 Greg Taylor <gtaylor@sonic.net>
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
/* altera message_off 10230 */

module timer
    import opl2_pkg::*;
#(
    parameter START_AT_EVENT = 1 // O5: 1 = start bit latched at a sample event (ST1), 0 = taken at once (ST2) (LLE)
) (
    input wire clk,
    input wire reset,
    input wire [REG_TIMER_WIDTH-1:0] timer_reg,
    input wire start_timer,
    input wire smp, // O5: a sample event (the prescaler counts these; none while halted)
    input wire step, // O5: the prescaler carries into this timer at this event
    input wire ss_stall, // M2: halted (no tick)
    input wire ss_wt, // M2: state write of {count, start latch} (O5)
    input wire [31:0] ss_d,
    output logic [31:0] ss_t, // M2: {count[23:16], start latch[0]} (O5)
    output logic timer_overflow_pulse = 0
);
    logic tick_pulse;
    logic [REG_TIMER_WIDTH-1:0] timer = 0;
    logic start_q; // O5: the start bit the timer runs on
    logic start_now;
    logic start_timer_set_pulse;

    /*
     * O5: the start bit is taken at a sample event (or at once) and held while halted; a 0-to-1 change loads
     * timer_reg and takes no step; a step uses the start bit held before the event (LLE fmopl2.c a61c464).
     */
    always_comb start_now = ss_stall || (START_AT_EVENT && !smp) ? start_q : start_timer;
    always_comb start_timer_set_pulse = start_now && !start_q;
    always_comb tick_pulse = smp && step && start_q;

    always_ff @(posedge clk) begin
        start_q <= start_now;

        if (ss_wt)
            start_q <= ss_d[0];

        if (reset)
            start_q <= 0;
    end

    /*
     * Timer gets set to timer_reg upon overflow
     */
    always_ff @(posedge clk) begin
        if (start_timer_set_pulse)
            timer <= timer_reg;
        else if (tick_pulse) begin
            if (timer == 2**REG_TIMER_WIDTH - 1)
                timer <= timer_reg;
            else
                timer <= timer + 1;
        end

        if (ss_wt)
            timer <= ss_d[23:16];

        if (reset)
            timer <= 0;
    end

    always_comb ss_t = {8'd0, timer, 15'd0, start_q};

    always_ff @(posedge clk)
        timer_overflow_pulse <= (timer == 2**REG_TIMER_WIDTH - 1) && tick_pulse;

endmodule
`default_nettype wire
