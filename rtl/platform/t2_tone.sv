// SPDX-License-Identifier: GPL-3.0-or-later
// Phase 1 test tone: a 1,000 Hz square at -12 dBFS, sampled every 1,536 clocks (64 fm_ce, the YM2151 rate).
`default_nettype none

module t2_tone (
    input  logic               clk,
    input  logic               reset,
    input  logic               gp_ce,      // 13.5 MHz: 6,750 per half period gives exactly 1,000 Hz
    input  logic               fm_ce,      // 3.375 MHz: every 64th is a sample enable
    input  logic               st_load,    // load the state word while the enables are held low
    input  logic        [35:0] st_in,      // {sample, fm_cnt, level, half_cnt}, as st_out
    output logic        [35:0] st_out,
    output logic               sample_ce,  // one clock per sample, for the recorder's count
    output logic signed [15:0] sample      // changes only on sample_ce
);
    localparam logic [12:0]        HALF = 13'd6749;   // gp_ce per half period, minus one
    localparam logic signed [15:0] AMP  = 16'sd8231;  // 32,767 x 10^(-12/20)

    logic [12:0] half_cnt;
    logic        level;
    logic [5:0]  fm_cnt;

    assign st_out = {sample, fm_cnt, level, half_cnt};

    // Half-period counter and the square's level.
    always_ff @(posedge clk) begin
        if (reset) begin
            half_cnt <= 13'd0;
            level <= 1'b0;
        end else if (st_load) begin
            {level, half_cnt} <= st_in[13:0];
        end else if (gp_ce) begin
            half_cnt <= (half_cnt == HALF) ? 13'd0 : half_cnt + 13'd1;
            if (half_cnt == HALF) level <= ~level;
        end
    end

    // Sample enable: every 64th fm_ce.
    always_ff @(posedge clk) begin
        if (reset) begin
            fm_cnt <= 6'd0;
            sample_ce <= 1'b0;
        end else if (st_load) begin
            fm_cnt <= st_in[19:14];
            sample_ce <= 1'b0;
        end else begin
            sample_ce <= fm_ce && fm_cnt == 6'd63;
            if (fm_ce) fm_cnt <= fm_cnt + 6'd1;
        end
    end

    // Sample register, held between sample enables.
    always_ff @(posedge clk) begin
        if (reset) sample <= 16'sd0;
        else if (st_load) sample <= st_in[35:20];
        else if (sample_ce) sample <= level ? AMP : -AMP;
    end
endmodule

`default_nettype wire
