// SPDX-License-Identifier: GPL-3.0-or-later
// The board's audio chain: the YM3014 and the M6295 DAC, then the board's path from t2_board_pkg (stage, mix or gain).
// The OSD volumes scale each chip's term where the board mixes it; at 0 (Default) the chain is the board's.
`default_nettype none
module t2_audio
    import t2_board_pkg::*;
(
    input  logic               clk,
    input  logic               rst,                 // board reset
    input  board_t             board,               // the board id latched under reset (t2_board)
    input  logic               state_freeze,
    input  logic               fm_ce,               // 3.375 MHz
    input  logic               fm_r_smp,            // the YM2151's right sample is on fm_r
    input  logic               fm_l_smp,            // the YM2151's left sample is on fm_l
    input  logic signed [15:0] fm_r,
    input  logic signed [15:0] fm_l,
    input  logic               oki_smp,             // the M6295's sample is on oki
    input  logic signed [13:0] oki,
    input  logic               opl_smp,             // the YM3812's sample is on opl (opl2_fpga sample_valid)
    input  logic signed [15:0] opl,
    input  logic [1:0]         fm_vol,              // OSD: 0 the board's level, 1 75 %, 2 50 %, 3 off
    input  logic [1:0]         ad_vol,              // the M6295's, as fm_vol
    output logic signed [15:0] mono,                // AUDIO_L and AUDIO_R
    output logic               mono_upd,            // mono changed this clock
    input  logic               auto_ss_rd,
    input  logic               auto_ss_wr,
    input  logic [31:0]        auto_ss_data_in,
    input  logic [7:0]         auto_ss_device_idx,
    input  logic [15:0]        auto_ss_state_idx,
    input  logic [7:0]         auto_ss_base_device_idx,
    output logic [31:0]        auto_ss_data_out,
    output logic               auto_ss_ack
);
    localparam logic [4:0] IDLE = 5'd31;
    localparam int         N_ID = 8;                // every board_t value

    // the YM3014's output for a YM3012 code, Q1.26: the code's interval midpoint at its exponent
    function automatic logic signed [26:0] dac(input logic signed [15:0] x);
        logic [5:0]  m;
        logic [16:0] xs;
        m  = x[14:9] ^ {6{x[15]}};
        xs = {x[15], x};
        unique casez (m)
            6'b1?????: dac = {xs[16:6], 16'h8000};
            6'b01????: dac = {xs[16:5], 15'h4000};
            6'b001???: dac = {xs[16:4], 14'h2000};
            6'b0001??: dac = {xs[16:3], 13'h1000};
            6'b00001?: dac = {xs[16:2], 12'h0800};
            6'b000001: dac = {xs[16:1], 11'h0400};
            default:   dac = {xs[16:0], 10'h200};
        endcase
    endfunction

    // the M6295's DAC input, Q1.26: one voice or the four-voice sum spans the full scale
    function automatic logic signed [26:0] oki_in(input logic signed [13:0] s);
        if (!t2_audio_coef_pkg::OKI_SPAN_VOICE) oki_in = {s, 13'd0};
        else if (s > 14'sd2047) oki_in = {12'h7FF, 15'd0};
        else if (s < -14'sd2048) oki_in = {12'h800, 15'd0};
        else oki_in = {s[11:0], 15'd0};
    endfunction

    // a chip's term at its OSD volume (0 leaves it as the board's)
    function automatic logic signed [26:0] vol(input logic signed [26:0] x, input logic [1:0] l);
        unique case (l)
            2'd0:    vol = x;
            2'd1:    vol = x - (x >>> 2);
            2'd2:    vol = x >>> 1;
            default: vol = '0;
        endcase
    endfunction

    // the board's path, from its constant set
    au_path_e path;
    assign path = au_path(board);

    // the inputs at the DAC, held between their strobes
    logic [3:0]         st_cnt;                     // (a) fm_ce count within a stage period
    logic signed [26:0] fm_rd;                      // (a) the right sample through the DAC, held for the left
    logic signed [26:0] fm_m;                       // (a) the DAC's mean of the pair
    logic signed [26:0] ad;                         // (a) the ADPCM value at the DAC
    logic signed [26:0] fm_ld;
    logic signed [27:0] fm_sum;
    logic               st_go;
    assign fm_ld = dac(fm_l);
    assign fm_sum = 28'(fm_rd) + 28'(fm_ld);
    assign st_go = fm_ce && st_cnt == 4'd15;

    // filter history
    logic signed [26:0] x1, x2, y1, y2;             // (a) the low-pass's inputs and outputs
    logic signed [26:0] m1, o1;                     // (a) the output pole's input and output
    logic signed [26:0] x0s, fms, m0;               // (a) this period's ADPCM, FM and mixer values

    // an output made at other volumes (changed while held, or loaded): silent until the first at the current ones, the
    // output pole from that mix
    logic [3:0] hv;                                 // (a) the volumes the held output and the pole history were made at
    logic       pr;                                 // (a) the next output pole from its mix alone (its steady state)
    logic       vdiff;
    assign vdiff = {ad_vol, fm_vol} != hv;

    // the sequencer: one multiply-add issued per step
    logic [4:0]         step;                       // (a) the issue step, IDLE between periods
    logic signed [26:0] c_sel, d_sel;
    logic               v_sel, f_sel, l_sel;
    logic [1:0]         g_sel;
    always_comb begin
        c_sel = '0; d_sel = '0; v_sel = 1'b1; f_sel = 1'b0; l_sel = 1'b0; g_sel = 2'd0;
        unique case (step)
            5'd0:  begin c_sel = t2_audio_coef_pkg::SK_B0;  d_sel = x0s; f_sel = 1'b1; end
            5'd1:  begin c_sel = t2_audio_coef_pkg::SK_B1;  d_sel = x1; end
            5'd2:  begin c_sel = t2_audio_coef_pkg::SK_B2;  d_sel = x2; end
            5'd3:  begin c_sel = t2_audio_coef_pkg::SK_NA1; d_sel = y1; end
            5'd4:  begin c_sel = t2_audio_coef_pkg::SK_NA2; d_sel = y2; l_sel = 1'b1; end
            5'd8:  begin c_sel = t2_audio_coef_pkg::G_FM;   d_sel = vol(fms, fm_vol); f_sel = 1'b1; g_sel = 2'd1; end
            5'd9:  begin c_sel = t2_audio_coef_pkg::G_AD;   d_sel = vol(y1, ad_vol); l_sel = 1'b1; g_sel = 2'd1; end
            5'd13: begin c_sel = t2_audio_coef_pkg::LP_B0;  d_sel = m0; f_sel = 1'b1; g_sel = 2'd2; end
            5'd14: begin c_sel = t2_audio_coef_pkg::LP_B1;  d_sel = pr ? m0 : m1; g_sel = 2'd2; end
            5'd15: begin c_sel = t2_audio_coef_pkg::LP_NA1; d_sel = pr ? m0 : o1; l_sel = 1'b1; g_sel = 2'd2; end
            default: v_sel = 1'b0;
        endcase
    end

    // the multiply-add: registered operands, registered product, accumulator
    logic signed [26:0] c_r, d_r;                   // (d) operand stage
    logic signed [53:0] p_r;                        // (d) product stage
    logic signed [56:0] acc;                        // (a) the group's sum
    logic               v1, f1, l1, v2, f2, l2, l3; // (d) valid, first and last travel with their term
    logic [1:0]         g1, g2, g3;                 // (d) the group travels with its terms
    logic               state_hit, state_write, run, w9;
    assign state_hit = auto_ss_device_idx == auto_ss_base_device_idx;
    assign state_write = auto_ss_wr && state_hit;
    assign run = !state_freeze && !state_write;
    assign w9 = state_write && auto_ss_state_idx == 16'd9;
    always_ff @(posedge clk) begin
        if (run) begin
            c_r <= c_sel;
            d_r <= d_sel;
            p_r <= c_r * d_r;
        end
    end

    // a group's result, Q1.26, rounded and saturated
    logic signed [56:0] acc_r;
    logic signed [32:0] res_w;
    logic signed [26:0] res;
    logic signed [27:0] out_r;
    logic signed [16:0] out_s;
    logic signed [15:0] st16;
    assign acc_r = acc + 57'sd8388608;
    assign res_w = acc_r[56:24];
    assign res = (res_w > 33'sd67108863) ? 27'sd67108863 : (res_w < -33'sd67108864) ? 27'sh4000000
               : res_w[26:0];
    assign out_r = 28'(res) + 28'sd1024;
    assign out_s = out_r[27:11];
    assign st16 = (out_s > 17'sd32767) ? 16'sd32767 : out_s[15:0];

    // the mix's inputs at their volumes: registered, and the board's own value at 0 (no clock added)
    logic signed [26:0] fm_mq, ad_q;                // (d) a clock behind fm_m and ad
    logic signed [26:0] fm_mx, ad_x;
    always_ff @(posedge clk) begin
        fm_mq <= vol(fm_m, fm_vol);
        ad_q  <= vol(ad, ad_vol);
    end
    assign fm_mx = (fm_vol == 2'd0) ? fm_m : fm_mq;
    assign ad_x  = (ad_vol == 2'd0) ? ad : ad_q;

    // the mix at each board's constant gains (no multiplier is built), then the board's: sat16(round(sum / 2^26))
    logic signed [45:0] mix_b [N_ID];
    logic signed [26:0] opl_dac;
    logic signed [28:0] opl_b [N_ID];
    assign opl_dac = vol(dac(opl), fm_vol);
    genvar b;
    generate for (b = 0; b < N_ID; b = b + 1) begin : g_id
        localparam logic signed [16:0] G_MFM  = au_mix_fm(board_t'(b));
        localparam logic signed [16:0] G_MOKI = au_mix_oki(board_t'(b));
        localparam logic signed [3:0]  G_OPL  = au_fm_gain(board_t'(b));
        assign mix_b[b] = ((46'(fm_mx) * 46'(G_MFM)) <<< 2) + 46'(ad_x) * 46'(G_MOKI);
        assign opl_b[b] = 29'(opl_dac) * 29'(G_OPL);
    end endgenerate
    logic signed [45:0] mix;
    logic signed [45:0] mix_r;
    logic signed [19:0] r20;
    logic signed [15:0] mix16;
    assign mix = mix_b[board];
    assign mix_r = mix + 46'sd33554432;
    assign r20 = 20'(mix_r >>> 26);
    assign mix16 = (r20 > 20'sd32767) ? 16'sd32767 : (r20 < -20'sd32768) ? 16'sh8000 : r20[15:0];

    // the YM3812 path: sat16(gain * dac(sample) / 2^10)
    logic signed [28:0] g;
    logic signed [18:0] s;
    logic signed [15:0] opl16;
    assign g = opl_b[board];
    assign s = g[28:10];
    assign opl16 = (s > 19'sd32767) ? 16'sd32767 : (s < -19'sd32768) ? 16'sh8000 : s[15:0];

    logic unused_au;                                // state padding and the rounded-off bits
    assign unused_au = &{1'b0, auto_ss_data_in[31:27], fm_sum[0], acc_r[23:0], out_r[10:0], mix_r[25:0], g[9:0]};

    // the history's volumes: the current ones while running, kept while held, a load's from word 9; if they differ while
    // held, the pole primed from the restart until its next result
    always_ff @(posedge clk) begin
        if (rst) begin
            hv <= '0; pr <= 1'b0;
        end else if (w9) begin
            hv <= auto_ss_data_in[24:21]; pr <= 1'b0;
        end else if (!run) begin
            if (vdiff) pr <= 1'b1;
        end else if (pr) begin
            if (l3 && g3[1]) pr <= 1'b0;
        end else hv <= {ad_vol, fm_vol};
    end

    // the period's fm_ce count
    always_ff @(posedge clk) begin
        if (rst) st_cnt <= 4'd0;
        else if (state_write) begin
            case (auto_ss_state_idx)
                16'd9: begin
                    st_cnt <= auto_ss_data_in[19:16];
                end
                default: ;
            endcase
        end else if (!state_freeze) begin
            if (fm_ce) st_cnt <= st_cnt + 4'd1;
        end
    end

    // the inputs at the DAC, each taken at its strobe
    always_ff @(posedge clk) begin
        if (rst) begin
            fm_rd <= '0; fm_m <= '0; ad <= '0;
        end else if (state_write) begin
            case (auto_ss_state_idx)
                16'd6: fm_rd <= auto_ss_data_in[26:0];
                16'd7: fm_m <= auto_ss_data_in[26:0];
                16'd8: ad <= auto_ss_data_in[26:0];
                default: ;
            endcase
        end else if (!state_freeze) begin
            if (fm_r_smp) fm_rd <= dac(fm_r);
            if (fm_l_smp) fm_m <= fm_sum[27:1];
            if (oki_smp) ad <= oki_in(oki);
        end
    end

    // the issue step: 0 at a period's start, one more each clock to 15, then IDLE
    always_ff @(posedge clk) begin
        if (rst) step <= IDLE;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd9) step <= IDLE;
        end else if (!state_freeze) begin
            if (st_go) step <= 5'd0;
            else if (step != IDLE) step <= (step == 5'd15) ? IDLE : step + 5'd1;
        end
    end

    // this period's ADPCM and FM values, taken at its start
    always_ff @(posedge clk) begin
        if (rst) begin
            x0s <= '0; fms <= '0;
        end else if (run && st_go) begin
            x0s <= ad;
            fms <= fm_m;
        end
    end

    // valid, first, last and group of the term in the operand stage
    always_ff @(posedge clk) begin
        if (rst) {v1, f1, l1, g1} <= '0;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd9) v1 <= 1'b0;
        end else if (!state_freeze) begin
            v1 <= v_sel; f1 <= f_sel; l1 <= l_sel; g1 <= g_sel;
        end
    end

    // valid, first, last and group of the term in the product stage
    always_ff @(posedge clk) begin
        if (rst) {v2, f2, l2, g2} <= '0;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd9) v2 <= 1'b0;
        end else if (!state_freeze) begin
            v2 <= v1; f2 <= f1; l2 <= l1; g2 <= g1;
        end
    end

    // a group's last term accumulated, and its group
    always_ff @(posedge clk) begin
        if (rst) {l3, g3} <= '0;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd9) l3 <= 1'b0;
        end else if (!state_freeze) begin
            l3 <= v2 && l2; g3 <= g2;
        end
    end

    // the accumulator: a group's first product loads it, the others add
    always_ff @(posedge clk) begin
        if (rst) acc <= '0;
        else if (run && v2) acc <= f2 ? 57'(p_r) : acc + 57'(p_r);
    end

    // filter history: each group's result written back at its last term
    always_ff @(posedge clk) begin
        if (rst) begin
            x1 <= '0; x2 <= '0; y1 <= '0; y2 <= '0; m0 <= '0; m1 <= '0; o1 <= '0;
        end else if (state_write) begin
            case (auto_ss_state_idx)
                16'd0: x1 <= auto_ss_data_in[26:0];
                16'd1: x2 <= auto_ss_data_in[26:0];
                16'd2: y1 <= auto_ss_data_in[26:0];
                16'd3: y2 <= auto_ss_data_in[26:0];
                16'd4: m1 <= auto_ss_data_in[26:0];
                16'd5: o1 <= auto_ss_data_in[26:0];
                default: ;
            endcase
        end else if (!state_freeze) begin
            if (l3) begin
                unique case (g3)
                    2'd0: begin x2 <= x1; x1 <= x0s; y2 <= y1; y1 <= res; end
                    2'd1: m0 <= res;
                    default: begin
                        m1 <= m0;
                        o1 <= res;
                    end
                endcase
            end
        end
    end

    // the board's output and its change flag: the stage's last group, the mix each period, or each YM3812 sample
    always_ff @(posedge clk) begin
        mono_upd <= 1'b0;
        if (rst) mono <= '0;
        else if (path == AU_FM) begin
            if (w9) {mono_upd, mono} <= {auto_ss_data_in[20], auto_ss_data_in[15:0]};
            else if (opl_smp) begin
                mono <= opl16;
                mono_upd <= 1'b1;
            end else if (!run && vdiff && mono != '0) {mono_upd, mono} <= {1'b1, 16'sd0};
        end else if (state_write) begin
            if (w9) mono <= auto_ss_data_in[15:0];
        end else if (!state_freeze && (path == AU_MIX ? st_go : l3 && g3[1])) begin
            mono <= (path == AU_MIX) ? mix16 : st16;
            mono_upd <= 1'b1;
        end else if (state_freeze && vdiff && mono != '0) {mono_upd, mono} <= {1'b1, 16'sd0};
    end

    // State read.
    always_comb begin
        auto_ss_data_out = 32'd0;
        auto_ss_ack = 1'b0;
        if (auto_ss_rd && state_hit) begin
            auto_ss_ack = auto_ss_state_idx <= 16'd9;
            unique case (auto_ss_state_idx)
                16'd0: auto_ss_data_out = 32'(x1);
                16'd1: auto_ss_data_out = 32'(x2);
                16'd2: auto_ss_data_out = 32'(y1);
                16'd3: auto_ss_data_out = 32'(y2);
                16'd4: auto_ss_data_out = 32'(m1);
                16'd5: auto_ss_data_out = 32'(o1);
                16'd6: auto_ss_data_out = 32'(fm_rd);
                16'd7: auto_ss_data_out = 32'(fm_m);
                16'd8: auto_ss_data_out = 32'(ad);
                16'd9: auto_ss_data_out = {7'd0, hv, mono_upd, st_cnt, mono};   // the history's volumes
                default: ;
            endcase
        end
    end
endmodule
`default_nettype wire
