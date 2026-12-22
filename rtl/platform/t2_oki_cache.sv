// SPDX-License-Identifier: GPL-3.0-or-later
// M6295 ROM words kept ahead of the chip: a 32-word cache with demand, phrase-table, phrase-start and next-word fetches,
// replacing only words that no voice still needs (by age; under an overload the oldest fill) and never the word the chip
// is reading, and the phrase table (bytes 0x000-0x3FF of each bank) in a shadow the cache fills from the ROM after each
// reset (PHASE3_TRUXTON2_PLAN 5k, 5k-b, 5k-c; the forced take's fix: docs\agent-notes\G3_coverage_gaps.md; the bank:
// PHASE4_SNOWBROS2_PLAN 5.4; on a banked board each next and start word's twin in the other bank too, answered on the
// bank write's own clock, and a forced choice made again at each age tick: P4.4b and its addendum 12).
`default_nettype none

module t2_oki_cache #(
    parameter int ENTRIES = 32,
    parameter int AW = 18                        // ROM address bits: 18, or 19 with A18 the board's bank latch
) (
    input  logic          clk,
    input  logic          rst,                   // platform reset or ROM download: every entry invalid, the shadow refilled
    input  logic          banked,                // the board has the bank latch: the shadow holds both tables (AW 19)
    // the M6295's ROM port
    input  logic [AW-1:0] addr,
    output logic [7:0]    data,
    output logic          ok,                    // data is the byte at addr
    input  logic          cmd_wr,                // the CPU writes the M6295 (one clock)
    input  logic [7:0]    cmd_d,
    // the SDRAM wrapper's sample port, used to fetch words
    output logic [AW-1:0] sd_addr,
    input  logic [7:0]    sd_data,
    input  logic          sd_ok,
    // counters and state access (a load empties the cache, which refills itself; the shadow is ROM and stays)
    output logic [15:0]   n_demand,              // fetches the chip had to wait for
    output logic [15:0]   n_ahead,               // shadow, phrase-table, phrase-start and next-word fetches
    output logic [15:0]   n_live,                // fills that replaced a word not yet stale (an overload)
    input  logic          st_load,
    input  logic [31:0]   st_in,
    output logic [31:0]   st_out,
    // save states: the board halt's hold (every state register stands once the fetcher is idle) and the whole state
    input  logic          hold,
    output logic          idle,                  // no ROM fetch in flight
    input  logic          cs_en,
    input  logic          cs_we,
    input  logic [6:0]    cs_addr,               // 2i, 2i + 1: entry i; 64-72 the fetcher, scan, snoops and counters
    input  logic [31:0]   cs_wdata,
    output logic [31:0]   cs_q                   // the word at cs_addr two clocks later
);
    localparam int EB  = $clog2(ENTRIES);
    localparam int WW  = AW - 1;                 // word address bits
    localparam int PH  = WW - 15;                // the start word's bits above the table's 15
    localparam int SHW = (AW > 18) ? 10 : 9;     // shadow words: one table per bank
    typedef enum logic [1:0] { F_IDLE = 2'd0, F_LOW = 2'd1, F_HIGH = 2'd2 } f_e;
    typedef enum logic [2:0] { SRC_DEMAND = 3'd0, SRC_START = 3'd1, SRC_NEXT = 3'd2, SRC_TABLE = 3'd3, SRC_SHADOW = 3'd4,
                               SRC_START_TW = 3'd5, SRC_NEXT_TW = 3'd6 } src_e;
    // the victim scan, coded {vic_ok, forced}: scanning, forced (taken next clock), a stale victim ready, a forced one ready
    typedef enum logic [1:0] { VS_SCAN = 2'd0, VS_FORCED = 2'd1, VS_OK = 2'd2, VS_FORCED_OK = 2'd3 } vs_e;
    generate if (AW != 18 && AW != 19) begin : g_aw_bad   // no such module: the build stops
        t2_oki_cache_AW_must_be_18_or_19 u_refuse ();
    end endgenerate
    generate if (ENTRIES != 32) begin : g_ent_bad         // the state words' layout is for 32 entries
        t2_oki_cache_ENTRIES_must_be_32 u_refuse ();
    end endgenerate

    // the board's bank: a second table to fill (with AW 18 there is none, and the bank bits are dropped)
    logic two;
    logic unused_bank;
    logic sh_hi;                                 // (a) the fill is in bank 1's table
    assign two = AW > 18 && banked;
    assign unused_bank = &{1'b0, banked, sh_hi};

    // entries: valid, word address, word, fresh (filled, not yet read), and an age in ticks of 2,048 clocks since
    // the entry was filled or read
    logic [ENTRIES-1:0] e_valid, e_fresh;
    logic [3:0]         e_age  [ENTRIES];
    logic [WW-1:0]      e_tag  [ENTRIES];
    logic [15:0]        e_word [ENTRIES];
    function automatic logic present(input logic [WW-1:0] w);
        present = 1'b0;
        for (int i = 0; i < ENTRIES; i++) if (e_valid[i] && e_tag[i] == w) present = 1'b1;
    endfunction
    // {w's twin present, w present}: one compare of the bits below the top for both
    function automatic logic [1:0] present2(input logic [WW-1:0] w);
        present2 = 2'b00;
        for (int i = 0; i < ENTRIES; i++)
            if (e_valid[i] && e_tag[i][WW-2:0] == w[WW-2:0]) begin
                if (e_tag[i][WW-1] == w[WW-1]) present2[0] = 1'b1;
                else present2[1] = 1'b1;
            end
    endfunction

    // the fetcher's state, used by the snoop, the next-word and the victim blocks
    f_e            f_q, f_d;
    src_e          f_src, f_src_d;
    logic [WW-1:0] f_word, f_word_d;
    logic          f_take, f_drop, fill;
    logic [7:0]    f_lo;
    logic [EB-1:0] vic;
    vs_e           vs_q, vs_d;                   // (a) the victim scan's state
    logic          vic_ok;                       // vic may be replaced
    logic [EB-1:0] lap;                          // (a) entries the victim scan has passed since the last fill, 0 to ENTRIES-1
    logic          forced;                       // no stale entry in a whole lap: the lap's first entry is taken anyway
    logic          in_use;                       // the port shows vic's word or will next clock: it waits
    logic          vv_q;                         // (b) e_valid[vic] a clock ago, the guard's copy
    logic [WW-1:0] vt_q;                         // (b) e_tag[vic] a clock ago, the guard's copy

    // the board halt: once the fetcher is idle every state register stands (the hit and output stages follow them)
    logic frz;
    assign frz  = hold && f_q == F_IDLE;
    assign idle = f_q == F_IDLE;
    // the state port's writes: an entry's word (cs_addr[0] its tag) or machine word 64-72
    localparam logic [6:0] M0 = 7'd64, M1 = 7'd65, M_FW = 7'd66, M_PS = 7'd67, M_TB = 7'd68, M_LW = 7'd69,
                           M_NW = 7'd70, M_NL = 7'd71, M_CNT = 7'd72;
    logic          cw, cw_e;
    logic [EB-1:0] ce;
    assign cw   = cs_en && cs_we;
    assign cw_e = cw && !cs_addr[6];
    assign ce   = cs_addr[EB:1];

    // the phrase-table shadow's fill state
    logic [8:0]    sh_cnt;                       // (a) the next shadow word to fill
    logic          tbl_ready;                    // (a) every shadow word is in: table reads come from the shadow
    logic          sh_wr;

    // the chip side: hit vector at t+1, byte and ok at t+2
    logic [ENTRIES-1:0] hv, hv_q, lo_a, hb_a;
    logic [ENTRIES-1:0] tw, tw_q;                // the twin hit: the chip's word in the other bank (TP-033)
    logic [AW-1:0]      a_q, a_q2;
    logic               sh_q;                    // (a) the address at t+1 is a table read the shadow answers
    always_comb begin
        for (int i = 0; i < ENTRIES; i++) begin
            lo_a[i] = e_tag[i][WW-2:0] == addr[AW-2:1];   // every bit but the top one
            hb_a[i] = e_tag[i][WW-1] == addr[AW-1];       // the top bit: the bank at AW 19
            hv[i] = e_valid[i] && lo_a[i] && hb_a[i];
            tw[i] = two && e_valid[i] && lo_a[i] && !hb_a[i];
        end
    end
    always_ff @(posedge clk) begin
        hv_q <= hv;                              // (a) the hit stage
        tw_q <= tw;                              // (a) the twin side of the hit stage
        a_q  <= addr;
        sh_q <= tbl_ready && addr[17:10] == 8'd0;
    end
    // the shadow: a table of 512 words per bank, written by the fill, read at the chip's address (registered read, old data)
    logic [SHW-1:0] sh_wa, sh_ra;
    assign sh_wa = SHW'({f_word[WW-1], f_word[8:0]});
    assign sh_ra = SHW'({addr[AW-1], addr[9:1]});
    (* ramstyle = "M10K" *) logic [15:0] sh_mem [0:(1 << SHW) - 1];
    logic [15:0] sh_w;
    always_ff @(posedge clk) begin
        if (sh_wr) sh_mem[sh_wa] <= {sd_data, f_lo};
        sh_w <= sh_mem[sh_ra];
    end
    logic [15:0] w_sel;
    always_comb begin
        w_sel = sh_q ? sh_w : 16'd0;
        for (int i = 0; i < ENTRIES; i++) if (hv_q[i]) w_sel = w_sel | e_word[i];
    end
    // the twin of the word the hit stage answers (TP-033): a bank write under a held address is answered at once
    logic [15:0] w_tw;
    always_comb begin
        w_tw = 16'd0;
        for (int i = 0; i < ENTRIES; i++) if (tw_q[i]) w_tw = w_tw | e_word[i];
    end
    logic [7:0] data_q, data_tw;                 // (a) the output stage's byte, and its twin's
    logic       ok_q, ok_tw_q;                   // (a) the output stage's hits: the word, its twin
    always_ff @(posedge clk) begin
        data_q <= a_q[0] ? w_sel[15:8] : w_sel[7:0];
        data_tw <= a_q[0] ? w_tw[15:8] : w_tw[7:0];
        ok_q <= !rst && !st_load && (hv_q != '0 || sh_q);
        ok_tw_q <= !rst && !st_load && tw_q != '0;
        a_q2 <= a_q;
    end
    // the chip's address against the answered one, below the top bit and the top bit; only the bank flipped: the twin
    logic a_lo, a_hb, flip;
    assign a_lo = a_q2[AW-2:0] == addr[AW-2:0];
    assign a_hb = a_q2[AW-1] == addr[AW-1];
    assign flip = two && a_lo && !a_hb;
    assign data = flip ? data_tw : data_q;
    assign ok = ok_q && a_lo && a_hb || flip && ok_tw_q;

    // phrase table snoop: offsets 0-2 of an entry below 0x400 are the phrase's start address, in the bank read
    logic [WW-1:0] ps_word;                      // (a) the start address's word
    logic [6:0]    ps_phr;
    logic [1:0]    ps_have;                      // (a) how many start bytes are in, for phrase ps_phr
    logic          ps_go;                        // (a) a start word to fetch
    logic          tbl;
    assign tbl = ok && addr[17:10] == 8'd0;
    always_ff @(posedge clk) begin
        if (rst || st_load) begin
            ps_have <= 2'd0;
            ps_go <= 1'b0;
        end else if (cw) begin
            if (cs_addr == M0) {ps_have, ps_go} <= cs_wdata[4:2];
            if (cs_addr == M1) ps_phr <= cs_wdata[23:17];
            if (cs_addr == M_PS) ps_word <= cs_wdata[WW-1:0];
        end else if (!frz) begin
            if (tbl && addr[2:0] == 3'd0) begin
                ps_word[WW-1:15] <= PH'({addr[AW-1], data[1:0]});
                ps_phr <= addr[9:3];
                ps_have <= 2'd1;
            end else if (tbl && addr[2:0] == 3'd1 && ps_have == 2'd1 && addr[9:3] == ps_phr) begin
                ps_word[14:7] <= data;
                ps_have <= 2'd2;
            end else if (tbl && addr[2:0] == 3'd2 && ps_have == 2'd2 && addr[9:3] == ps_phr) begin
                ps_word[6:0] <= data[7:1];
                ps_have <= 2'd0;
            end
            if (tbl && addr[2:0] == 3'd2 && ps_have == 2'd2 && addr[9:3] == ps_phr) ps_go <= 1'b1;
            else if (f_take && f_src_d == SRC_START) ps_go <= 1'b0;
        end
    end
    // the start word's twin (TP-033): raised with the start word, fetched after it
    logic          pt_pend;                      // (a) a start twin to fetch
    logic [WW-1:0] pt_word;
    assign pt_word = {~ps_word[WW-1], ps_word[WW-2:0]};
    always_ff @(posedge clk) begin
        if (rst || st_load) pt_pend <= 1'b0;
        else if (cw && cs_addr == M0) pt_pend <= cs_wdata[1];
        else if (frz) pt_pend <= pt_pend;
        else if (tbl && addr[2:0] == 3'd2 && ps_have == 2'd2 && addr[9:3] == ps_phr) pt_pend <= two;
        else if (f_take && f_src_d == SRC_START_TW) pt_pend <= 1'b0;
    end

    // command snoop: a phrase select (bit 7, no command pending) names the table entry the chip reads after the next byte;
    // its table words are fetched only while the shadow is not ready
    logic          cmd_wait;                     // (a) the next byte is a command's second byte
    logic [WW-1:0] tb_word;                      // (a) the next table word to fetch
    logic [1:0]    tb_left;                      // (a) table words still to fetch
    always_ff @(posedge clk) begin
        if (rst || st_load) cmd_wait <= 1'b0;
        else if (cw && cs_addr == M0) cmd_wait <= cs_wdata[0];
        else if (cmd_wr && !frz) cmd_wait <= !cmd_wait && cmd_d[7];
    end
    always_ff @(posedge clk) begin
        if (rst || st_load) tb_left <= 2'd0;
        else if (cw) begin
            if (cs_addr == M1) tb_left <= cs_wdata[16:15];
            if (cs_addr == M_TB) tb_word <= cs_wdata[WW-1:0];
        end else if (frz) tb_left <= tb_left;
        else if (cmd_wr && !cmd_wait && cmd_d[7] && !tbl_ready) begin
            tb_word <= WW'({addr[AW-1], 8'd0, cmd_d[6:0], 2'b00});
            tb_left <= 2'd3;
        end else if (f_take && f_src_d == SRC_TABLE) begin
            tb_word <= tb_word + WW'(1);
            tb_left <= tb_left - 2'd1;
        end
    end

    // the next word after each sample word the chip starts reading, in the same bank
    logic [WW-1:0] nw_word, last_w;
    logic          nw_go;                        // (a) a next word to fetch
    logic          new_w;
    assign new_w = hv_q != '0 && a_q[17:10] != 8'd0 && a_q[AW-1:1] != last_w;
    always_ff @(posedge clk) begin
        if (cw && cs_addr == M_LW) last_w <= cs_wdata[WW-1:0];
        else if (new_w && !frz) last_w <= a_q[AW-1:1];
    end
    always_ff @(posedge clk) begin
        if (rst || st_load) nw_go <= 1'b0;
        else if (cw) begin
            if (cs_addr == M1) nw_go <= cs_wdata[14];
            if (cs_addr == M_NW) nw_word <= cs_wdata[WW-1:0];
        end else if (frz) nw_go <= nw_go;
        else if (new_w) begin
            nw_word <= WW'({a_q[AW-1], a_q[17:1] + 17'd1});
            nw_go <= 1'b1;
        end else if (f_take && f_src_d == SRC_NEXT) nw_go <= 1'b0;
    end
    // the next word's twin (TP-033): raised with the next word, fetched after it
    logic          nt_pend;                      // (a) a next twin to fetch
    logic [WW-1:0] nt_word;
    assign nt_word = {~nw_word[WW-1], nw_word[WW-2:0]};
    always_ff @(posedge clk) begin
        if (rst || st_load) nt_pend <= 1'b0;
        else if (cw && cs_addr == M1) nt_pend <= cs_wdata[13];
        else if (frz) nt_pend <= nt_pend;
        else if (new_w) nt_pend <= two;
        else if (f_take && f_src_d == SRC_NEXT_TW) nt_pend <= 1'b0;
    end

    // the fetcher: demand first, then the phrase table, the phrase start, the next word, and the shadow fill until it is
    // done; a word present is not fetched; a table read the shadow answers is no demand
    logic demand;
    assign demand = a_q == addr && !sh_q && !present(a_q[AW-1:1]);
    logic [1:0] ps_pres, nw_pres;                // {twin, word} present, one compare each
    assign ps_pres = present2(ps_word);
    assign nw_pres = present2(nw_word);
    always_comb begin
        f_d = f_q;
        f_take = 1'b0;
        f_drop = 1'b0;
        f_src_d = f_src;
        f_word_d = f_word;
        case (f_q)
            F_IDLE: begin
                if (demand) begin
                    f_take = 1'b1; f_src_d = SRC_DEMAND; f_word_d = a_q[AW-1:1]; f_d = F_LOW;
                end else if (tb_left != 2'd0) begin
                    f_take = 1'b1; f_src_d = SRC_TABLE; f_word_d = tb_word;
                    if (present(tb_word)) f_drop = 1'b1; else f_d = F_LOW;
                end else if (ps_go) begin
                    f_take = 1'b1; f_src_d = SRC_START; f_word_d = ps_word;
                    if (ps_pres[0]) f_drop = 1'b1; else f_d = F_LOW;
                end else if (pt_pend) begin
                    f_take = 1'b1; f_src_d = SRC_START_TW; f_word_d = pt_word;
                    if (ps_pres[1]) f_drop = 1'b1; else f_d = F_LOW;
                end else if (nw_go) begin
                    f_take = 1'b1; f_src_d = SRC_NEXT; f_word_d = nw_word;
                    if (nw_pres[0]) f_drop = 1'b1; else f_d = F_LOW;
                end else if (nt_pend) begin
                    f_take = 1'b1; f_src_d = SRC_NEXT_TW; f_word_d = nt_word;
                    if (nw_pres[1]) f_drop = 1'b1; else f_d = F_LOW;
                end else if (!tbl_ready) begin
                    f_take = 1'b1; f_src_d = SRC_SHADOW; f_word_d = WW'({sh_hi, 8'd0, sh_cnt}); f_d = F_LOW;
                end
            end
            F_LOW:   if (sd_ok) f_d = F_HIGH;
            F_HIGH:  if (sd_ok && ((vic_ok && !in_use) || f_src == SRC_SHADOW)) f_d = F_IDLE;
            default: f_d = F_IDLE;
        endcase
    end
    always_ff @(posedge clk) begin
        if (rst || st_load) f_q <= F_IDLE;
        else if (!frz) f_q <= f_d;
    end
    always_ff @(posedge clk) begin
        if (cw && cs_addr == M0) f_src <= src_e'(cs_wdata[31:29]);
        else if (!frz) f_src <= f_src_d;         // (a) the fetch in flight
        if (cw && cs_addr == M_FW) f_word <= cs_wdata[WW-1:0];
        else if (!frz) f_word <= f_word_d;
    end
    always_ff @(posedge clk) begin
        if (cw && cs_addr == M1) f_lo <= cs_wdata[31:24];
        else if (f_q == F_LOW && sd_ok) f_lo <= sd_data;
    end
    assign sd_addr = {f_word, f_q == F_HIGH};
    // vic's entry a clock ago: equal to vic's entry now on every clock vic_ok is set
    always_ff @(posedge clk) vv_q <= e_valid[vic];
    // the guard's copy of the tags: a RAM written as e_tag is, read at vic (registered read, old data)
    (* ramstyle = "M10K" *) logic [WW-1:0] vt_mem [0:ENTRIES-1];
    always_ff @(posedge clk) begin
        if (cw_e && cs_addr[0]) vt_mem[ce] <= cs_wdata[WW-1:0];
        else if (fill) vt_mem[vic] <= f_word;
        vt_q <= vt_mem[vic];
    end
    // a fill never writes the entry the port shows (the hit stage) or will show next clock (this clock's hit), nor on a
    // banked board the twin of either (the twin's answer)
    assign in_use = vv_q && vt_q[WW-2:0] == addr[AW-2:1] && (vt_q[WW-1] == addr[AW-1] || two) || hv_q[vic] || tw_q[vic];
    assign fill  = f_q == F_HIGH && sd_ok && vic_ok && !in_use && f_src != SRC_SHADOW;
    assign sh_wr = f_q == F_HIGH && sd_ok && f_src == SRC_SHADOW;

    // the shadow fill: words 0-511 of bank 0's table, then of bank 1's on a banked board, in order after a reset, then
    // ready; a state load leaves it as it is
    always_ff @(posedge clk) begin
        if (rst) begin
            sh_cnt <= 9'd0;
            tbl_ready <= 1'b0;
            sh_hi <= 1'b0;
        end else if (cw && cs_addr == M1) begin
            {tbl_ready, sh_hi, sh_cnt} <= cs_wdata[12:2];
        end else if (sh_wr) begin
            sh_cnt <= sh_cnt + 9'd1;
            if (sh_cnt == 9'd511) begin
                if (two && !sh_hi) sh_hi <= 1'b1;
                else tbl_ready <= 1'b1;
            end
        end
    end

    // ages: a tick every 2,048 clocks; stale when empty, fresh and 8 ticks old, or read and 3 ticks old
    logic [10:0]        tick_cnt;                // (a) clocks since the last tick
    logic               tick;
    assign tick = &tick_cnt;
    logic [ENTRIES-1:0] stale;
    always_ff @(posedge clk) begin
        if (rst || st_load) tick_cnt <= 11'd0;
        else if (cw && cs_addr == M0) tick_cnt <= cs_wdata[16:6];
        else if (!frz) tick_cnt <= tick_cnt + 11'd1;
    end
    always_comb for (int i = 0; i < ENTRIES; i++)
        stale[i] = !e_valid[i] || (e_fresh[i] ? e_age[i] >= 4'd8 : e_age[i] >= 4'd3);

    // the victim: the next stale entry, round robin; after a whole lap with none, one step more to the lap's first entry
    // (the oldest fill), taken a clock later, or the next one while the port reads it; on a banked board a forced choice
    // stands until the next age tick, then the scan starts again (entries may have gone stale)
    logic vic_inc, lap_inc, lap_clr;
    // next scan state, and the steps of vic and lap
    always_comb begin
        vs_d = vs_q;
        vic_inc = 1'b0;
        lap_inc = 1'b0;
        lap_clr = 1'b0;
        if (fill) begin
            vs_d = VS_SCAN;
            vic_inc = 1'b1;
            lap_clr = 1'b1;
        end else begin
            case (vs_q)
                VS_SCAN: begin
                    if (stale[vic]) vs_d = VS_OK;
                    else if (lap == EB'(ENTRIES - 1)) begin
                        vs_d = VS_FORCED;
                        vic_inc = 1'b1;
                    end else begin
                        vic_inc = 1'b1;
                        lap_inc = 1'b1;
                    end
                end
                VS_FORCED: vs_d = VS_FORCED_OK;
                VS_OK: if (!stale[vic]) vs_d = VS_SCAN;
                VS_FORCED_OK: begin
                    if (in_use) begin
                        vs_d = VS_FORCED;
                        vic_inc = 1'b1;
                    end else if (tick && two) begin
                        vs_d = VS_SCAN;
                        lap_clr = 1'b1;
                    end
                end
                default: vs_d = VS_SCAN;
            endcase
        end
    end
    // scan state register
    always_ff @(posedge clk) begin
        if (rst || st_load) vs_q <= VS_SCAN;
        else if (cw && cs_addr == M0) vs_q <= vs_e'(cs_wdata[28:27]);
        else if (!frz) vs_q <= vs_d;
    end
    assign vic_ok = vs_q == VS_OK || vs_q == VS_FORCED_OK;
    assign forced = vs_q == VS_FORCED || vs_q == VS_FORCED_OK;
    // the victim entry, round robin
    always_ff @(posedge clk) begin
        if (rst || st_load) vic <= '0;
        else if (cw && cs_addr == M0) vic <= cs_wdata[26:22];
        else if (vic_inc && !frz) vic <= EB'(vic + 1'b1);
    end
    // the scan's lap count
    always_ff @(posedge clk) begin
        if (rst || st_load) lap <= '0;
        else if (cw && cs_addr == M0) lap <= cs_wdata[21:17];
        else if (frz) lap <= lap;
        else if (lap_clr) lap <= '0;
        else if (lap_inc) lap <= EB'(lap + 1'b1);
    end

    // the entries: a fill writes the victim
    always_ff @(posedge clk) begin
        if (rst || st_load) e_valid <= '0;
        else if (cw_e && !cs_addr[0]) e_valid[ce] <= cs_wdata[5];
        else if (fill) e_valid[vic] <= 1'b1;
    end
    always_ff @(posedge clk) begin
        if (cw_e) begin
            if (cs_addr[0]) e_tag[ce] <= cs_wdata[WW-1:0];
            else e_word[ce] <= cs_wdata[31:16];
        end else if (fill) begin
            e_tag[vic]  <= f_word;
            e_word[vic] <= {sd_data, f_lo};
        end
    end
    // a candidate found present: its entry is refreshed on the next clock, as by a fill
    logic               drop_q;                  // (a) last clock's candidate was found present
    logic [ENTRIES-1:0] touch;
    always_ff @(posedge clk) begin
        if (cw && cs_addr == M0) drop_q <= cs_wdata[5];
        else if (!frz) drop_q <= f_take && f_drop;
    end
    always_comb for (int i = 0; i < ENTRIES; i++) touch[i] = drop_q && e_valid[i] && e_tag[i] == f_word;
    // ages: 0 on a fill, a read or a refresh, one more per tick (saturating); fresh from a fill or refresh until the
    // first read
    always_ff @(posedge clk) begin
        for (int i = 0; i < ENTRIES; i++) begin
            if (rst || st_load) begin
                e_age[i] <= 4'd15;
                e_fresh[i] <= 1'b0;
            end else if (cw_e && !cs_addr[0] && EB'(i) == ce) begin
                e_age[i] <= cs_wdata[3:0];
                e_fresh[i] <= cs_wdata[4];
            end else if (frz) begin
                e_age[i] <= e_age[i];
            end else if (fill && EB'(i) == vic) begin
                e_age[i] <= 4'd0;
                e_fresh[i] <= 1'b1;
            end else if (hv_q[i] || tw_q[i]) begin   // a twin is aged as a read while its word is read
                e_age[i] <= 4'd0;
                e_fresh[i] <= 1'b0;
            end else if (touch[i]) begin
                e_age[i] <= 4'd0;
                e_fresh[i] <= 1'b1;
            end else if (tick && e_age[i] != 4'd15) e_age[i] <= e_age[i] + 4'd1;
        end
    end

    // counters (saturating)
    always_ff @(posedge clk) begin
        if (rst) n_live <= '0;
        else if (cw && cs_addr == M_NL) n_live <= cs_wdata[15:0];
        else if (fill && forced && n_live != 16'hFFFF) n_live <= n_live + 16'd1;
    end
    // n_demand and n_ahead: each clock's step registered, added at the output, so each count is exact on every clock
    logic        dem_q, ahd_q;                   // (b) last clock's steps: the fetch choice's path ends here (G-time p44c)
    logic [15:0] dem_r, ahd_r;                   // (a) the counts before those steps
    always_ff @(posedge clk) begin
        dem_q <= !rst && !st_load && !frz && f_q == F_IDLE && demand;   // a demand is always taken, never dropped
        ahd_q <= !rst && !st_load && !frz && f_take && !f_drop && f_src_d != SRC_DEMAND;
        if (rst) begin
            dem_r <= '0;
            ahd_r <= '0;
        end else if (st_load) begin
            dem_r <= st_in[15:0];
            ahd_r <= st_in[31:16];
        end else if (cw && cs_addr == M_CNT) begin
            dem_r <= cs_wdata[15:0];
            ahd_r <= cs_wdata[31:16];
        end else begin
            dem_r <= n_demand;
            ahd_r <= n_ahead;
        end
    end
    assign n_demand = (dem_q && dem_r != 16'hFFFF) ? dem_r + 16'd1 : dem_r;
    assign n_ahead  = (ahd_q && ahd_r != 16'hFFFF) ? ahd_r + 16'd1 : ahd_r;
    assign st_out = {n_ahead, n_demand};

    // the state port's read: an entry's word or a machine word (stage 1), then the choice (stage 2)
    logic [31:0] ent_q, mach_q;                  // (b) stage 1
    logic        mach_sel;                       // (b) stage 1: a machine word
    always_ff @(posedge clk) begin
        ent_q <= cs_addr[0] ? 32'(e_tag[ce]) : {e_word[ce], 10'd0, e_valid[ce], e_fresh[ce], e_age[ce]};
        case (cs_addr[3:0])
            4'd0:    mach_q <= {f_src, vs_q, vic, lap, tick_cnt, drop_q, ps_have, ps_go, pt_pend, cmd_wait};
            4'd1:    mach_q <= {f_lo, ps_phr, tb_left, nw_go, nt_pend, tbl_ready, sh_hi, sh_cnt, 2'd0};
            4'd2:    mach_q <= 32'(f_word);
            4'd3:    mach_q <= 32'(ps_word);
            4'd4:    mach_q <= 32'(tb_word);
            4'd5:    mach_q <= 32'(last_w);
            4'd6:    mach_q <= 32'(nw_word);
            4'd7:    mach_q <= {16'd0, n_live};
            4'd8:    mach_q <= {n_ahead, n_demand};
            default: mach_q <= 32'd0;
        endcase
        mach_sel <= cs_addr[6];
        cs_q <= mach_sel ? mach_q : ent_q;
    end
endmodule

`default_nettype wire
