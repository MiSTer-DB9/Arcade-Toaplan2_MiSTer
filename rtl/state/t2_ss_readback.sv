// SPDX-License-Identifier: GPL-3.0-or-later
// Debug build only: the load's read-back (T-SS-READBACK, PHASE9_1 4.7) and the halt's abandons, as DBG8's 16 words.
`default_nettype none

module t2_ss_readback
    import t2_state_pkg::*;
(
    input  logic             clk,
    input  logic             rst,               // the platform reset: the words survive a board reset
    // the slot file's pass 3 and the word map's requests
    input  logic             rb_check,          // the owner's word for this slot word is on cap_word
    input  logic [63:0]      rb_slot,           // the slot's word
    input  logic [63:0]      cap_word,
    input  logic [18:0]      index,
    input  logic [18:0]      last_index,        // the board's file words - 1
    input  logic             capture,           // the file's capture request
    input  logic             rq_valid,
    input  logic [7:0]       rq_dev,
    input  logic [15:0]      rq_word,
    input  logic             rs_ack,
    input  logic             rs_fault,
    input  logic             bank_valid,        // the score module's live bank valid (device 0x35 bit 2)
    // the halt's abandons
    input  logic             abandoned,
    input  logic             gave_up,
    input  logic             cpu_decided,
    input  logic             ym_halt,
    input  logic             ym_frozen,
    input  logic [POS_W-1:0] pos68,
    input  logic [POS_W-1:0] posi,
    input  logic [POS_W-1:0] posy,
    // DBG8's words, one a clock
    input  logic [3:0]       rd_addr,
    output logic [31:0]      rd_data
);
    // ---- each file word's two halves: device and word asked, and whether the transport faulted it ----
    logic        cap_q, rq_q, hi_n;             // (a) the capture's and request's last level, the next half is high
    logic [23:0] dw_lo, dw_hi;                  // (a) {device, word} of each half
    logic        f_lo, f_hi, p_hi;              // (a) each half faulted; the high half asked (else padding)
    always_ff @(posedge clk) begin
        cap_q <= capture;
        rq_q  <= rq_valid;
        if (capture && !cap_q) begin hi_n <= 1'b0; p_hi <= 1'b0; f_lo <= 1'b0; f_hi <= 1'b0; end
        if (rq_valid && !rq_q) begin
            if (!hi_n) dw_lo <= {rq_dev, rq_word}; else begin dw_hi <= {rq_dev, rq_word}; p_hi <= 1'b1; end
            hi_n <= 1'b1;
        end
        if (rs_ack && rs_fault) begin if (p_hi) f_hi <= 1'b1; else f_lo <= 1'b1; end
    end

    // ---- the expected word: the slot's, with device 0x35 as its load rule leaves it (toaplan_score_file patch S) ----
    function automatic logic [31:0] expect_half(input logic [7:0] dev, input logic [31:0] s, input logic v);
        if (dev == DEV_SCORE) return {29'd0, v, v && (s[1] || !s[0]), s[0]};
        return s;
    endfunction
    logic [31:0] e_lo, e_hi;
    logic        bad_lo, bad_hi;
    always_comb begin
        e_lo   = expect_half(dw_lo[23:16], rb_slot[31:0], bank_valid);
        e_hi   = expect_half(dw_hi[23:16], rb_slot[63:32], bank_valid);
        bad_lo = cap_word[31:0] != e_lo || f_lo;
        bad_hi = p_hi && (cap_word[63:32] != e_hi || f_hi);
    end

    // ---- the read-back's words ----
    logic [31:0] n_done, n_cmp, n_bad, first_dw, first_idx, first_exp, first_got, n_rf;
    always_ff @(posedge clk) begin
        if (rst) begin
            n_done <= '0; n_cmp <= '0; n_bad <= '0; first_dw <= '0; first_idx <= '0; first_exp <= '0; first_got <= '0;
            n_rf <= '0;
        end else begin
            if (rb_check) begin
                if (index == 19'd0) begin
                    n_cmp <= 32'd1;
                    n_bad <= 32'(bad_lo) + 32'(bad_hi);
                    first_dw <= '0; first_idx <= '0; first_exp <= '0; first_got <= '0;
                    n_rf <= 32'(f_lo) + 32'(f_hi && p_hi);
                end else begin
                    n_cmp <= n_cmp + 32'd1;
                    n_bad <= n_bad + 32'(bad_lo) + 32'(bad_hi);
                    n_rf <= n_rf + 32'(f_lo) + 32'(f_hi && p_hi);
                end
                if ((index == 19'd0 || !first_dw[31]) && (bad_lo || bad_hi)) begin
                    first_dw  <= bad_lo ? {1'b1, f_lo, 6'd0, dw_lo} : {1'b1, f_hi, 6'd0, dw_hi};
                    first_idx <= {13'd0, index};
                    first_exp <= bad_lo ? e_lo : e_hi;
                    first_got <= bad_lo ? cap_word[31:0] : cap_word[63:32];
                end
                if (index == last_index) n_done <= n_done + 32'd1;
            end
        end
    end

    // ---- the halt's abandons: which wait gave up (a debug read for board 3's retries) ----
    logic        dec_q, frz_q, yh_q, yf_q;      // (a) last clock's decision, freeze, YM3812 halt and frozen
    logic [11:0] ycnt;                          // (a) clocks from the YM3812's halt to its freeze
    logic [31:0] n_ab68, n_abi, n_aby, n_gave, y_last, ab_68, ab_i, ab_y;
    always_ff @(posedge clk) begin
        dec_q <= cpu_decided;
        frz_q <= ym_frozen;
        yh_q  <= ym_halt;
        yf_q  <= ym_frozen;
        if (ym_halt && !yh_q) ycnt <= 12'd0;
        else if (ym_halt && ycnt != 12'hFFF) ycnt <= ycnt + 12'd1;
        if (rst) begin
            n_ab68 <= '0; n_abi <= '0; n_aby <= '0; n_gave <= '0; y_last <= '0; ab_68 <= '0; ab_i <= '0; ab_y <= '0;
        end else begin
            if (ym_halt && ym_frozen && !yf_q) y_last <= {20'd0, ycnt};
            if (gave_up) n_gave <= n_gave + 32'd1;
            if (abandoned) begin
                if (dec_q) n_ab68 <= n_ab68 + 32'd1;
                else if (frz_q) n_aby <= n_aby + 32'd1;
                else n_abi <= n_abi + 32'd1;
                ab_68 <= {dec_q ? 2'd1 : frz_q ? 2'd3 : 2'd2, 8'd0, pos68};
                ab_i  <= {10'd0, posi};
                ab_y  <= {10'd0, posy};
            end
        end
    end

    always_ff @(posedge clk) begin
        case (rd_addr)
            4'd0:  rd_data <= n_done;
            4'd1:  rd_data <= n_cmp;
            4'd2:  rd_data <= n_bad;
            4'd3:  rd_data <= first_dw;
            4'd4:  rd_data <= first_idx;
            4'd5:  rd_data <= first_exp;
            4'd6:  rd_data <= first_got;
            4'd7:  rd_data <= n_rf;
            4'd8:  rd_data <= n_ab68;
            4'd9:  rd_data <= n_abi;
            4'd10: rd_data <= n_aby;
            4'd11: rd_data <= n_gave;
            4'd12: rd_data <= y_last;
            4'd13: rd_data <= ab_68;
            4'd14: rd_data <= ab_i;
            default: rd_data <= ab_y;
        endcase
    end
endmodule

`default_nettype wire
