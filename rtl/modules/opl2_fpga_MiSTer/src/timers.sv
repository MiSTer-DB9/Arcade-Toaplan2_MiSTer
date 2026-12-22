// SPDX-License-Identifier: LGPL-3.0-or-later
// From gtaylormb/opl2_fpga_MiSTer 063fcb9 src/timers.sv lines 1-154, Greg Taylor, LGPL-3.0-or-later.
// Modified: patch O3 of Arcade-Toaplan1_MiSTer ba9ce36 and our O5, O7, O8 (PHASE5_PIPIBIBIS_PLAN 12.1, PHASE6_TEKIPAKI_PLAN 12); see patches/.
// Arcade-Toaplan2MD patch O5: the free-running timer prescaler, sample events since the board reset (PLAN D38)
// Arcade-Toaplan2MD patch O7: a set mask bit clears its timer flag continuously, as YM3812-LLE (PLAN D50)
// Arcade-Toaplan2MD patch O8: flags, /IRQ and register 4's write point at YM3812-LLE's points, in t2_opl2_irq (PLAN D46, D52)
// opl2_fpga_MiSTer 063fcb9 + Toaplan1MD patch: 04 with D7 = 1 keeps D0-D6; timers on the state port (PLAN 7.8 M2)
/*******************************************************************************
#   +html+<pre>
#
#   FILENAME: timers.sv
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

module timers
    import opl2_pkg::*;
(
    input wire clk,
    input wire clk_host,
    input wire reset,
    input var opl2_reg_wr_t opl2_reg_wr,
    output logic irq_n = 0,
    output logic [REG_FILE_DATA_WIDTH-1:0] status,
    input wire force_timer_overflow, // comes from trick_sw_detection logic
    input wire sample_valid, // O5: a sample left the channels (the prescaler counts these)
    input wire prescaler_rst, // O5: board reset, not /IC: clears the prescaler
    input wire cs_n, // O8: the host pins (clk_host = clk)
    input wire wr_n,
    input wire address,
    input wire [REG_FILE_DATA_WIDTH-1:0] din,
    input wire ss_stall, // M2 state port: halted, write strobe, word address and data, read data
    input wire ss_wr,
    input wire [8:0] ss_a,
    input wire [31:0] ss_d,
    output logic [31:0] ss_q_tm
);
    logic [REG_TIMER_WIDTH-1:0] timer1 = 0;
    logic [REG_TIMER_WIDTH-1:0] timer2 = 0;
    logic irq_rst = 0;
    logic mt1 = 0; // mask timer
    logic mt2 = 0;
    logic st1 = 0; // start timer
    logic st2 = 0;
    logic timer1_overflow_pulse;
    logic timer2_overflow_pulse;
    logic ft1 = 0;
    logic ft2 = 0;
    logic irq;
    logic irq_n_pre_synced;
    logic [31:0] ss_t1, ss_t2;
    logic [3:0] prescaler; // O5: sample events, free-running (LLE lfo_cnt): timer 1 steps on 4, timer 2 on 16
    logic smp;
    logic set1, set2, clr; // O8: the flag set and clear terms (O8's at LLE's calls, else upstream's)
    logic mt1_nx, mt2_nx; // O8: the mask bits as this clock's edge leaves them
    logic reg4_now; // a register-4 write with D7 = 0 lands at once (else at O8's write point)
    logic o8_set1, o8_set2, o8_clr, o8_wr4, o8_irq_n;
    logic [3:0] o8_wr4_d;
    logic [31:0] o8_ss_q;

    // O5: a sample event, none while halted (a state write of word 16A re-sends a sample)
    always_comb smp = sample_valid && !ss_stall;

    always_ff @(posedge clk) begin
        if (smp)
            prescaler <= prescaler + 1'd1;

        if (ss_wr && ss_a == 9'h16C)
            prescaler <= ss_d[3:0];

        if (prescaler_rst)
            prescaler <= 0;
    end

    // O8 (D52): the host's register-4 writes land at O8's write point; the state port's at once
    always_comb reg4_now = !(O8_LLE_IRQ && O8_LLE_REG4) || (ss_wr && !ss_a[8]);

    always_ff @(posedge clk) begin
        irq_rst <= 0; // irq_rst gets pulsed, does not stay high

        if (opl2_reg_wr.valid) begin
            if (opl2_reg_wr.address == 2)
                timer1 <= opl2_reg_wr.data;

            if (opl2_reg_wr.address == 3)
                timer2 <= opl2_reg_wr.data;

            if (opl2_reg_wr.address == 4) begin
                irq_rst <= opl2_reg_wr.data[7];
                if (!opl2_reg_wr.data[7] && reg4_now) begin // D7 (IRQ RESET) = 1: D0-D6 ignored (manual p.12)
                    mt1 <= opl2_reg_wr.data[6];
                    mt2 <= opl2_reg_wr.data[5];
                    st2 <= opl2_reg_wr.data[1];
                    st1 <= opl2_reg_wr.data[0];
                end
            end
        end

        if (O8_LLE_IRQ && O8_LLE_REG4 && o8_wr4)
            {mt1, mt2, st2, st1} <= o8_wr4_d; // O8 (D52): register 4 at LLE's write point

        if (reset) begin
            timer1 <= 0;
            timer2 <= 0;
            mt1 <= 0;
            mt2 <= 0;
            st2 <= 0;
            st1 <= 0;
        end
    end

    timer #(
        .START_AT_EVENT(1)
    ) timer1_inst (
        .clk,
        .reset,
        .timer_reg(timer1),
        .start_timer(st1),
        .smp,
        .step(prescaler[1:0] == 2'b11),
        .ss_stall,
        .ss_wt(ss_wr && ss_a == 9'h166),
        .ss_d,
        .ss_t(ss_t1),
        .timer_overflow_pulse(timer1_overflow_pulse)
    );

    timer #(
        .START_AT_EVENT(0)
    ) timer2_inst (
        .clk,
        .reset,
        .timer_reg(timer2),
        .start_timer(st2),
        .smp,
        .step(prescaler == 4'hF),
        .ss_stall,
        .ss_wt(ss_wr && ss_a == 9'h167),
        .ss_d,
        .ss_t(ss_t2),
        .timer_overflow_pulse(timer2_overflow_pulse)
    );

    // O8: the flags and /IRQ on YM3812-LLE's call grid (t2_opl2_irq); off, the upstream terms
    generate
    if (O8_LLE_IRQ) begin : g_o8
        t2_opl2_irq o8 (
            .clk,
            .reset,
            .ss_stall,
            .smp,
            .ovf1(timer1_overflow_pulse),
            .ovf2(timer2_overflow_pulse),
            .ft1,
            .ft2,
            .cs_n,
            .wr_n,
            .a0(address),
            .din({din[7:5], din[1:0]}),
            .sel4(opl2_reg_wr.address == 4),
            .set1(o8_set1),
            .set2(o8_set2),
            .clr(o8_clr),
            .wr4(o8_wr4),
            .wr4_d(o8_wr4_d),
            .irq_n(o8_irq_n),
            .ss_wr,
            .ss_a,
            .ss_d,
            .ss_q(o8_ss_q)
        );
    end else begin : g_no_o8
        always_comb begin
            {o8_set1, o8_set2, o8_clr, o8_wr4, o8_irq_n} = 5'b00001;
            o8_wr4_d = 4'd0;
            o8_ss_q = 32'd0;
        end
    end
    if (O8_LLE_IRQ && INSTANTIATE_MASTER_HOST_CDC) begin : g_o8_cdc
        o8_needs_clk_host_equal_to_clk refuse (); // O8 runs on clk with the host pins: no CDC build
    end
    endgenerate

    always_comb begin
        set1 = O8_LLE_IRQ ? o8_set1 : timer1_overflow_pulse || force_timer_overflow;
        set2 = O8_LLE_IRQ ? o8_set2 : timer2_overflow_pulse;
        clr = O8_LLE_IRQ ? o8_clr : irq_rst;
        mt1_nx = O8_LLE_IRQ && O8_LLE_REG4 && o8_wr4 ? o8_wr4_d[3] : mt1;
        mt2_nx = O8_LLE_IRQ && O8_LLE_REG4 && o8_wr4 ? o8_wr4_d[2] : mt2;
    end

    always_ff @(posedge clk) begin
        if (set1 && !mt1_nx)
            ft1 <= 1;

        if (set2 && !mt2_nx)
            ft2 <= 1;

        if (ss_wr && ss_a == 9'h168) begin
            ft1 <= ss_d[0];
            ft2 <= ss_d[1];
        end

        if (mt1_nx) ft1 <= 0; // O7: a set mask bit clears its flag (LLE)
        if (mt2_nx) ft2 <= 0;

        if (reset || clr) begin
            ft1 <= 0;
            ft2 <= 0;
        end
    end

    always_comb irq = ft1 || ft2;

    always_ff @(posedge clk)
        irq_n_pre_synced <= !irq;

    generate
    if (O8_LLE_IRQ)
        always_comb irq_n = o8_irq_n;
    else if (INSTANTIATE_MASTER_HOST_CDC)
        synchronizer synchronizer_irq (
            .clk(clk_host),
            .in(irq_n_pre_synced),
            .out(irq_n)
        );
    else
        always_comb irq_n = irq_n_pre_synced;
    endgenerate

    always_comb
        unique case (ss_a)
        9'h002:  ss_q_tm = {24'd0, timer1};
        9'h003:  ss_q_tm = {24'd0, timer2};
        9'h004:  ss_q_tm = {25'd0, mt1, mt2, 3'd0, st2, st1};
        9'h166:  ss_q_tm = ss_t1;
        9'h167:  ss_q_tm = ss_t2;
        9'h168:  ss_q_tm = {30'd0, ft2, ft1};
        9'h16C:  ss_q_tm = {28'd0, prescaler};
        9'h16D:  ss_q_tm = o8_ss_q; // O8's state
        default: ss_q_tm = 32'd0;
        endcase

    always_comb begin
        status = 0;
        status[7] = O8_LLE_IRQ ? !o8_irq_n : irq; // O8: the /IRQ pin's level
        status[6] = ft1;
        status[5] = ft2;
    end
endmodule
`default_nettype wire
