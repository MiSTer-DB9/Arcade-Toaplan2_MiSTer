// SPDX-License-Identifier: GPL-3.0-or-later
// opl2_fpga patch O8: the YM3812's timer-flag and /IRQ edges and register 4's write point on YM3812-LLE's call grid (PLAN D46, D52).
`default_nettype none
module t2_opl2_irq (
    input  logic        clk,
    input  logic        reset,          // opl2_fpga's /IC reset
    input  logic        ss_stall,       // M2: halted, nothing moves
    input  logic        smp,            // a sample event: the next clock starts the chip's internal cycle (phase 0)
    input  logic        ovf1,           // timer overflow pulses (phase 0)
    input  logic        ovf2,
    input  logic        ft1,            // the timer flags as they stand
    input  logic        ft2,
    input  logic        cs_n,           // the host pins (clk_host = clk)
    input  logic        wr_n,
    input  logic        a0,
    input  logic [4:0]  din,            // D7 D6 D5 D1 D0
    input  logic        sel4,           // register 4 is the selected register
    output logic        set1,           // this clock's edge is a call that sets FT1 unless masked (LLE t1_of[1])
    output logic        set2,
    output logic        clr,            // this clock's edge is a call that clears the flags (LLE reg_sel4_rst)
    output logic        wr4,            // this clock's edge is a call that writes register 4 (LLE reg_sel4_wr)
    output logic [3:0]  wr4_d,          // {MT1, MT2, ST2, ST1}
    output logic        irq_n,          // the /IRQ pin
    input  logic        ss_wr,          // M2 state port: word 16D
    input  logic [8:0]  ss_a,
    input  logic [31:0] ss_d,
    output logic [31:0] ss_q
);
    localparam logic [8:0] SS_WORD = 9'h16D;

    logic [3:0] cnt;                    // clocks into the current call (0-11)
    logic [2:0] k;                      // the current call: phase 12 * k of the 96-clock internal cycle
    logic       pend1, pend2;           // an overflow in this internal cycle (LLE t1_of[0], t2_of[0])
    logic       of1, of2;               // LLE t1_of[1], t2_of[1]
    logic       sr;                     // LLE write1_sr
    logic [5:0] lat;                    // LLE write1_latch[0..5]; lat[5] is write1
    logic       q_rst;                  // the data write selects register 4 with D7 = 1
    logic       q_wr;                   // the data write selects register 4 with D7 = 0
    logic [3:0] q_d;                    // its D6 D5 D1 D0
    logic       pin_n;                  // the /IRQ pin
    logic       call;
    logic [2:0] kn;
    logic       wrd;
    logic       sr_n;
    logic [5:0] lat_n;
    logic       of1_n, of2_n;
    logic       ld;

    always_comb ld = ss_wr && ss_a == SS_WORD;

    // the call grid: a call every 12 clocks, restarted at phase 0 by each sample event
    always_comb begin
        call = !ss_stall && (smp || cnt == 4'd11);
        kn = smp ? 3'd0 : k + 3'd1;
    end

    always_ff @(posedge clk) begin
        if (call) begin
            cnt <= 4'd0;
            k <= kn;
        end else if (!ss_stall)
            cnt <= cnt + 4'd1;

        if (ld) {k, cnt} <= ss_d[6:0];

        if (reset) begin
            cnt <= 4'd0;
            k <= 3'd0;
        end
    end

    // the data-strobe pipeline (LLE write1_sr, write1_latch): mclk1 at odd calls, mclk2 at even, clk1 at 0-1, clk2 at 4-5
    always_comb begin
        wrd = !cs_n && !wr_n && a0;
        sr_n = lat[5] ? 1'b0 : (wrd ? 1'b1 : sr);
        lat_n = lat;
        if (kn[0])
            lat_n[1] = lat[0];
        else begin
            lat_n[0] = sr_n;
            lat_n[2] = lat[1];
        end
        if (kn[2:1] == 2'd0)
            lat_n[4] = lat[3];
        if (kn[2:1] == 2'd2) begin
            lat_n[3] = lat_n[2];
            lat_n[5] = lat[4];
        end
    end

    always_ff @(posedge clk) begin
        if (call) begin
            sr <= sr_n;
            lat <= lat_n;
            if (wrd) begin
                q_rst <= sel4 && din[4];
                q_wr <= sel4 && !din[4];
                q_d <= din[3:0];
            end
        end

        if (ld) {q_d, q_wr, q_rst, lat, sr} <= ss_d[23:11];

        if (reset) begin
            sr <= 1'b0;
            lat <= 6'd0;
            q_rst <= 1'b0;
            q_wr <= 1'b0;
            q_d <= 4'd0;
        end
    end

    // the overflow: taken at the phase-48 call (clk2), held for one internal cycle
    always_comb begin
        of1_n = kn == 3'd4 ? pend1 : of1;
        of2_n = kn == 3'd4 ? pend2 : of2;
    end

    always_ff @(posedge clk) begin
        if (call) begin
            of1 <= of1_n;
            of2 <= of2_n;
            if (kn == 3'd4) begin
                pend1 <= 1'b0;
                pend2 <= 1'b0;
            end
        end

        if (ovf1) pend1 <= 1'b1;
        if (ovf2) pend2 <= 1'b1;

        if (ld) {of2, of1, pend2, pend1} <= ss_d[10:7];

        if (reset) begin
            pend1 <= 1'b0;
            pend2 <= 1'b0;
            of1 <= 1'b0;
            of2 <= 1'b0;
        end
    end

    // the pin: at each call, from the flags the previous call left
    always_ff @(posedge clk) begin
        if (call) pin_n <= !(ft1 || ft2);

        if (ld) pin_n <= ss_d[24];

        if (reset) pin_n <= 1'b1;
    end

    always_comb begin
        set1 = call && of1_n;
        set2 = call && of2_n;
        clr = call && lat_n[5] && q_rst;
        wr4 = call && lat_n[5] && q_wr;
        wr4_d = q_d;
        irq_n = pin_n;
        ss_q = ss_a == SS_WORD ? {7'd0, pin_n, q_d, q_wr, q_rst, lat, sr, of2, of1, pend2, pend1, k, cnt} : 32'd0;
    end
endmodule
`default_nettype wire
