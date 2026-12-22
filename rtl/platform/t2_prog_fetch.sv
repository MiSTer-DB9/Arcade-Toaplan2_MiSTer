// SPDX-License-Identifier: GPL-3.0-or-later
// 68000 program ROM reads from a direct-mapped cache of four-word lines, filled through SDRAM slot 0 requested word first; a miss holds DTACK until its word.
`default_nettype none

module t2_prog_fetch #(
    parameter int LINE_BITS = 9                  // 2**LINE_BITS lines of four words
) (
    input  logic        clk,
    input  logic        rst,                     // board reset: the cycle tracker
    input  t2_board_pkg::board_t board,          // the board id, taken under the board reset: its program ROM range
    input  logic        inval,                   // platform reset or ROM download: every line invalid
    output logic        busy,                    // invalidating; the board stays held
    // 68000 (fx68k with patch P1)
    input  logic        addr_valid,              // eab holds this bus cycle's address
    input  logic [23:1] eab,
    input  logic        rw_n,                    // high for a read: fx68k's write flag (P1), valid as addr_valid rises
    output logic        rom_rd,                  // this cycle reads the program ROM
    output logic        rom_ready,               // rom_data holds this cycle's word
    output logic [15:0] rom_data,
    output logic        rom_hold,                // withhold DTACK: a miss whose word is not in
    // SDRAM slot 0
    output logic        s0_rd,                   // request, taken by the controller on its rising edge
    output logic [17:0] s0_addr,                 // program word address; the line follows in wrap order
    input  logic        s0_dst,                  // first beat on s0_rdata
    input  logic        s0_busy,                 // slot 0 still holds a request; a new one waits
    input  logic [15:0] s0_rdata,
    // counter and state access
    output logic [15:0] n_miss,
    input  logic        st_load,
    input  logic [31:0] st_in,
    output logic [31:0] st_out,
    // the cache's contents (save states, the board halted and idle): data words, then {valid, tag} per line
    output logic                 idle,           // no miss or line fill in flight
    input  logic                 cs_en,
    input  logic                 cs_we,
    input  logic [LINE_BITS+2:0] cs_addr,        // below 4 x lines a data word, else a line's tag
    input  logic [15:0]          cs_wdata,
    output logic [15:0]          cs_q            // the word at cs_addr one clock later
);
    localparam int LINES = 1 << LINE_BITS;
    localparam int TAG_BITS = 16 - LINE_BITS;     // program word address 18 bits: tag, line, word

    // cycle start: the clock after addr_valid rises
    logic                 av_q, start;
    logic [17:0]          a_q;
    logic                 rom_q;
    always_ff @(posedge clk) begin
        av_q <= addr_valid;
        if (addr_valid && !av_q) begin
            a_q   <= eab[18:1];
            rom_q <= rw_n && t2_board_pkg::prog_rom(board, eab[23:18]);
        end
    end
    always_ff @(posedge clk) start <= !rst && addr_valid && !av_q;

    logic [LINE_BITS-1:0] idx;
    logic [TAG_BITS-1:0]  tag;
    assign idx = a_q[LINE_BITS+1:2];
    assign tag = a_q[17:LINE_BITS+2];

    // tags: valid and tag per line, asynchronous read
    (* ramstyle = "MLAB, no_rw_check" *) logic [TAG_BITS:0] tags [0:LINES-1];
    logic                 tag_we;
    logic [LINE_BITS-1:0] tag_wa;
    logic [TAG_BITS:0]    tag_wd;
    always_ff @(posedge clk) if (tag_we) tags[tag_wa] <= tag_wd;
    logic [TAG_BITS:0]    tag_rd;
    logic                 cs_tag;
    assign cs_tag = cs_addr[LINE_BITS+2];
    assign tag_rd = tags[cs_en ? cs_addr[LINE_BITS-1:0] : idx];

    // data: four words per line, registered read of this cycle's word
    (* ramstyle = "M10K, no_rw_check" *) logic [15:0] mem [0:4*LINES-1];
    logic                   dat_we;
    logic [LINE_BITS+1:0]   dat_wa;
    logic [15:0]            dat_q;
    always_ff @(posedge clk) begin
        if (cs_en ? (cs_we && !cs_tag) : dat_we) mem[cs_en ? cs_addr[LINE_BITS+1:0] : dat_wa] <= cs_en ? cs_wdata : s0_rdata;
        dat_q <= mem[cs_en ? cs_addr[LINE_BITS+1:0] : a_q[LINE_BITS+1:0]];
    end
    // a line being written keeps its old tag until the last beat: it never hits meanwhile
    logic                 hit;
    assign hit = tag_rd == {1'b1, tag} && !(dat_we && dat_wa[LINE_BITS+1:2] == idx);

    // the cycle: a hit, a miss waiting for its word, or a cycle with no ROM read; a miss holds DTACK, so it cannot end first
    typedef enum logic [1:0] { C_IDLE = 2'd0, C_HIT = 2'd1, C_MISS = 2'd2, C_DONE = 2'd3 } cyc_e;
    cyc_e        cyc_q, cyc_d;
    logic [15:0] word_q;
    logic        req_wait;                   // a miss whose request found slot 0 busy
    logic [17:0] m_a;                        // the word address of the miss in flight
    always_comb begin
        cyc_d = cyc_q;
        case (cyc_q)
            C_IDLE:  if (start && rom_q) cyc_d = hit ? C_HIT : C_MISS;
            C_HIT:   if (!addr_valid) cyc_d = C_IDLE;
            C_MISS:  if (s0_dst) cyc_d = addr_valid ? C_DONE : C_IDLE;
            C_DONE:  if (!addr_valid) cyc_d = C_IDLE;
            default: cyc_d = C_IDLE;
        endcase
    end
    always_ff @(posedge clk) begin
        if (rst || busy) cyc_q <= C_IDLE;
        else cyc_q <= cyc_d;
    end
    always_ff @(posedge clk) if (cyc_q == C_MISS && s0_dst) word_q <= s0_rdata;
    always_ff @(posedge clk) begin
        if (rst || busy || s0_rd) req_wait <= 1'b0;
        else if (cyc_q == C_IDLE && start && rom_q && !hit && s0_busy) req_wait <= 1'b1;
    end
    always_ff @(posedge clk) if (s0_rd) m_a <= a_q;

    assign s0_rd     = ((cyc_q == C_IDLE && start && rom_q && !hit) || req_wait) && !busy && !s0_busy;
    assign s0_addr   = a_q;
    assign rom_rd    = cyc_q == C_HIT || cyc_q == C_MISS || cyc_q == C_DONE;
    assign rom_ready = cyc_q == C_HIT || cyc_q == C_DONE;
    logic [15:0] sd_w;
    assign sd_w = (cyc_q == C_HIT) ? dat_q : word_q;
    assign rom_data  = {sd_w[7:0], sd_w[15:8]};  // D15-D8 take the even byte, which the SDRAM word holds on DQ[7:0]
    assign rom_hold  = cyc_q == C_MISS;

    // line fill: beat 0 is the requested word, the rest in wrap order; the tag is written after the last
    logic                 fill;
    logic [1:0]           beat;
    logic [LINE_BITS-1:0] f_idx;
    logic [TAG_BITS-1:0]  f_tag;
    logic [1:0]           f_w0;
    always_ff @(posedge clk) begin
        if (rst || busy) begin
            fill <= 1'b0;
            beat <= 2'd0;
        end else if (cyc_q == C_MISS && s0_dst) begin
            fill <= 1'b1;
            beat <= 2'd1;
            f_idx <= m_a[LINE_BITS+1:2];
            f_tag <= m_a[17:LINE_BITS+2];
            f_w0 <= m_a[1:0];
        end else if (fill) begin
            beat <= beat + 2'd1;
            if (beat == 2'd3) fill <= 1'b0;
        end
    end
    always_comb begin
        dat_we = 1'b0;
        dat_wa = '0;
        if (cyc_q == C_MISS && s0_dst) begin
            dat_we = 1'b1;
            dat_wa = m_a[LINE_BITS+1:0];
        end else if (fill) begin
            dat_we = 1'b1;
            dat_wa = {f_idx, f_w0 + beat};
        end
    end

    // invalidation sweep, then tag writes from the fill
    logic [LINE_BITS-1:0] sweep;
    logic                 sweep_on;
    always_ff @(posedge clk) begin
        if (inval) begin
            sweep_on <= 1'b1;
            sweep <= '0;
        end else if (sweep_on) begin
            sweep <= sweep + 1'b1;
            if (sweep == LINE_BITS'(LINES - 1)) sweep_on <= 1'b0;
        end
    end
    assign busy = inval || sweep_on;
    always_comb begin
        tag_we = 1'b0;
        tag_wa = f_idx;
        tag_wd = {1'b1, f_tag};
        if (busy) begin
            tag_we = 1'b1;
            tag_wa = sweep;
            tag_wd = '0;
        end else if (cs_en) begin
            tag_we = cs_we && cs_tag;
            tag_wa = cs_addr[LINE_BITS-1:0];
            tag_wd = cs_wdata[TAG_BITS:0];
        end else if (fill && beat == 2'd3) tag_we = 1'b1;
    end

    // the contents' read: the data word (registered by the RAM) or the tag (registered here)
    logic              cs_tag_q;                 // (d) the read was a tag
    logic [TAG_BITS:0] cs_tq;                    // (d) the tag read
    always_ff @(posedge clk) {cs_tag_q, cs_tq} <= {cs_tag, tag_rd};
    assign cs_q = cs_tag_q ? {{(15 - TAG_BITS){1'b0}}, cs_tq} : dat_q;
    assign idle = cyc_q == C_IDLE && !fill && !req_wait && !busy;

    // counter: misses, wrapping (consumers take 16-bit differences), loaded from the state word
    always_ff @(posedge clk) begin
        if (st_load) n_miss <= st_in[15:0];
        else if (s0_rd) n_miss <= n_miss + 16'd1;
    end
    assign st_out = {16'd0, n_miss};
    logic unused_st;
    assign unused_st = &{1'b0, st_in[31:16]};     // the state word's free half
endmodule

`default_nettype wire
