// SPDX-License-Identifier: GPL-3.0-or-later
// GP9001 state-access engine: regions 0 front-end words, 1 epoch store, 2 epoch book, 3 raster, 4 diagnostics (plan 8.3).
`default_nettype none
module t2_gp_state (
    input  logic        clk, rst,
    input  logic        quiesced,
    // state port
    input  logic        st_valid,
    output logic        st_ready,
    input  logic        st_write,
    input  logic [3:0]  st_region,
    input  logic [15:0] st_index,
    input  logic [63:0] st_wdata,
    output logic        st_done,
    output logic [63:0] st_rdata,
    output logic [1:0]  st_err,
    // the front end's state service (toaplan_gp_frontend STATE_SERVICE = 1)
    output logic        fe_owns, fe_capture, fe_restore,
    output logic [11:0] fe_index,
    output logic [63:0] fe_word,
    input  logic        fe_capture_valid, fe_restore_ready,
    input  logic [63:0] fe_capture_word,
    input  logic [11:0] fe_word_count,
    // rzgp_epoch
    output logic        gen_we, gen_rd_en,
    output logic [9:0]  gen_addr,
    output logic [63:0] gen_wdata,
    input  logic [63:0] gen_rdata,          // the epoch's raw descriptor output
    output logic        bk_we,
    output logic [63:0] bk_wdata,
    input  logic [63:0] bk_rdata,
    output logic        slot_we,
    output logic [1:0]  slot_we_idx,
    output logic [17:0] slot_wdata,
    input  logic [17:0] slot_meta0, slot_meta1, slot_meta2,
    output logic        yview_we,
    output logic [16:0] yview_wdata,
    input  logic [16:0] yview_rdata,        // {valid, value}
    input  logic [63:0] counters_rdata,     // {ignored, collision, overrun, deferred}
    // regions 3 and 4, outside the core: write strobe with the live index and data, held region and index for reads
    output logic        ext_we,
    output logic [3:0]  ext_region,
    output logic [15:0] ext_index,
    input  logic [63:0] ext_rdata
);
    localparam logic [1:0] ERR_NONE = 2'd0, ERR_OWNERSHIP = 2'd1, ERR_RANGE = 2'd2;
    localparam logic [3:0] REGION_FE = 4'd0, REGION_GEN = 4'd1, REGION_BOOK = 4'd2, REGION_RASTER = 4'd3,
                           REGION_DIAG = 4'd4;
    localparam logic [15:0] GEN_WORDS = 16'd768;
    localparam logic [15:0] BK_GENBOOK = 16'd0, BK_SLOT0 = 16'd1, BK_SLOT2 = 16'd3, BK_YVIEW = 16'd4,
                            BK_COUNTERS = 16'd5;
    localparam logic [15:0] DIAG_LAST = 16'd11, DIAG_CLR_MON = 16'd0, DIAG_CLR_AD = 16'd8;

    typedef enum logic [1:0] {S_IDLE = 2'd0, S_FE = 2'd1, S_WAIT = 2'd2, S_DONE = 2'd3} state_e;
    state_e state, state_d;

    // ---- decode of the offered request ----
    logic        accept, is_fe, is_gen, is_bk, is_ras, is_diag, bk_known, bk_ro, diag_ro, ok;
    logic [1:0]  err_d;
    always_comb begin
        accept   = st_valid && state == S_IDLE && !rst;
        is_fe    = st_region == REGION_FE;
        is_gen   = st_region == REGION_GEN;
        is_bk    = st_region == REGION_BOOK;
        is_ras   = st_region == REGION_RASTER;
        is_diag  = st_region == REGION_DIAG;
        bk_known = st_index <= BK_COUNTERS;
        bk_ro    = st_index == BK_COUNTERS;
        diag_ro  = st_index != DIAG_CLR_MON && st_index != DIAG_CLR_AD;
        err_d    = ERR_NONE;
        if (!quiesced)                                            err_d = ERR_OWNERSHIP;
        else if (is_fe && st_index >= {4'd0, fe_word_count})      err_d = ERR_RANGE;
        else if (is_gen && st_index >= GEN_WORDS)                 err_d = ERR_RANGE;
        else if (is_bk && (!bk_known || (st_write && bk_ro)))     err_d = ERR_RANGE;
        else if (is_ras && st_index != 16'd0)                     err_d = ERR_RANGE;
        else if (is_diag && (st_index > DIAG_LAST || (st_write && diag_ro))) err_d = ERR_RANGE;
        else if (!is_fe && !is_gen && !is_bk && !is_ras && !is_diag) err_d = ERR_RANGE;
        ok = accept && err_d == ERR_NONE;
    end

    // ---- epoch writes and the read issue, in the accept clock ----
    always_comb begin
        gen_we      = ok && is_gen && st_write;
        gen_rd_en   = ok && is_gen && !st_write;
        gen_addr    = st_index[9:0];
        gen_wdata   = st_wdata;
        bk_we       = ok && is_bk && st_write && st_index == BK_GENBOOK;
        bk_wdata    = st_wdata;
        slot_we     = ok && is_bk && st_write && st_index >= BK_SLOT0 && st_index <= BK_SLOT2;
        slot_we_idx = 2'(st_index - BK_SLOT0);
        slot_wdata  = st_wdata[17:0];
        yview_we    = ok && is_bk && st_write && st_index == BK_YVIEW;
        yview_wdata = st_wdata[16:0];
        ext_we      = ok && (is_ras || is_diag) && st_write;
    end

    // ---- the accepted request, held ----
    logic        t_write;
    logic [3:0]  t_region;
    logic [15:0] t_index;
    logic [1:0]  t_err;
    logic [63:0] t_word;
    always_ff @(posedge clk) begin
        if (rst) begin
            t_write  <= 1'b0;
            t_region <= 4'd0;
            t_index  <= 16'd0;
            t_err   <= ERR_NONE;
            t_word  <= 64'd0;
        end else if (accept) begin
            t_write  <= st_write;
            t_region <= st_region;
            t_index  <= st_index;
            t_err   <= err_d;
            t_word  <= st_wdata;
        end
    end

    // ---- the front end's service: request held from the clock after the accept until it answers ----
    logic fe_answer;
    always_comb begin
        fe_answer  = fe_capture_valid || fe_restore_ready;
        fe_owns    = quiesced;
        fe_capture = state == S_FE && !t_write;
        fe_restore = state == S_FE && t_write;
        fe_index   = t_index[11:0];
        fe_word    = t_word;
        ext_region = t_region;
        ext_index  = t_index;
    end

    // ---- FSM: one state register, next state apart (H14) ----
    always_comb begin
        state_d = state;
        case (state)
            S_IDLE:  if (accept) state_d = (is_fe && err_d == ERR_NONE) ? S_FE : S_WAIT;
            S_FE:    if (fe_answer || !quiesced) state_d = S_DONE;
            S_WAIT:  state_d = S_DONE;
            S_DONE:  state_d = S_IDLE;
            default: state_d = S_IDLE;
        endcase
    end
    always_ff @(posedge clk) begin
        if (rst) state <= S_IDLE;
        else     state <= state_d;
    end

    // ---- read data and result: registered when the request finishes ----
    logic [63:0] book_now, rdata_q;
    logic [1:0]  err_q;
    logic        done_q;
    always_comb begin
        case (t_index)
            BK_GENBOOK:      book_now = bk_rdata;
            BK_SLOT0:        book_now = {46'd0, slot_meta0};
            16'd2:           book_now = {46'd0, slot_meta1};
            BK_SLOT2:        book_now = {46'd0, slot_meta2};
            BK_YVIEW:        book_now = {47'd0, yview_rdata};
            BK_COUNTERS:     book_now = counters_rdata;
            default:         book_now = 64'd0;
        endcase
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            rdata_q <= 64'd0;
            err_q   <= ERR_NONE;
        end else if (state == S_FE && (fe_answer || !quiesced)) begin
            err_q   <= fe_answer ? ERR_NONE : ERR_OWNERSHIP;
            rdata_q <= (fe_answer && !t_write) ? fe_capture_word : 64'd0;
        end else if (state == S_WAIT) begin
            err_q   <= t_err;
            rdata_q <= (t_err != ERR_NONE || t_write) ? 64'd0 :
                       (t_region == REGION_GEN) ? gen_rdata :
                       (t_region == REGION_RASTER || t_region == REGION_DIAG) ? ext_rdata : book_now;
        end
    end
    always_ff @(posedge clk) begin
        if (rst) done_q <= 1'b0;
        else     done_q <= (state == S_FE && (fe_answer || !quiesced)) || state == S_WAIT;
    end

    always_comb begin
        st_ready = state == S_IDLE && !rst;
        st_done  = done_q;
        st_rdata = rdata_q;
        st_err   = err_q;
    end
endmodule
`default_nettype wire
