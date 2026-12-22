// SPDX-License-Identifier: GPL-3.0-or-later
// The GP9001 builders' ROM ports on toaplan_sdram's three 64-bit graphics lanes (PHASE2 plan 4.2 A1, A1.10).
`default_nettype none

module t2_gfx_adapter
    import t2_board_pkg::*;
(
    input  logic        clk,
    input  logic        rst,                      // toaplan_sdram's io_reset
    input  board_t      board,
    input  logic [7:0]  variant,
    // sprite builder (rzspr_scanline, MEM_AW 23, EXT_TAG 1)
    input  logic        spr_rst,                  // the sprite builder's reset
    input  logic        spr_req_valid,
    output logic        spr_req_ready,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [22:0] spr_req_addr,             // {half byte address, 1'b0}: bit 0 is always 0
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [7:0]  spr_req_tag,
    output logic        spr_rsp_valid,
    input  logic        spr_rsp_ready,
    output logic [31:0] spr_rsp_data,
    output logic [7:0]  spr_rsp_tag,
    output logic        spr_rsp_error,
    // tile builder (rztile_scanline, MEM_AW 22), its level protocol per plane
    input  logic        tile_rst,                 // the tile builder's reset
    input  logic [2:0]  tile_mem_req,
    input  logic [65:0] tile_mem_addr,            // half byte address per plane
    output logic [2:0]  tile_mem_ok,
    output logic [95:0] tile_mem_data,
    // toaplan_sdram lanes: 0 sprite A (slot 4), 1 tiles (slot 5), 2 sprite B (slot 6)
    output logic [2:0]       gfx_request,
    input  logic [2:0]       gfx_ready,
    output logic [2:0][21:0] gfx_addr,
    output logic [2:0][7:0]  gfx_tag,
    input  logic [2:0]       gfx_response,
    output logic [2:0]       gfx_consume,
    input  logic [2:0][63:0] gfx_data,
    input  logic [2:0][7:0]  gfx_response_tag,
    // state access (plan 8.3): read-only words, fault clear; nothing is saved
    input  logic [1:0]  st_index,
    output logic [63:0] st_rdata,
    input  logic        st_clear,
    output logic        st_idle,
    output logic        fault
);
    localparam int QN = 4;                        // in-order sprite queue entries

    // lane fetch machine, encoded {allocated, request held}
    typedef enum logic [1:0] {F_FREE = 2'b00, F_FLIGHT = 2'b10, F_REQ = 2'b11} fetch_e;

    // 4-aligned SDRAM line holding row r of cells 2n and 2n+1 (t2_rom_layout); bit 4 selects the cell
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [18:0] line_of(input logic [21:0] a);
        return {a[20:5], a[3:1]};
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    function automatic logic [21:0] word_of(input logic [18:0] l);
        return {1'b0, l, 2'b00};
    endfunction
    // one cell row from a line, in the builders' wrapper order
    function automatic logic [31:0] cell_of(input logic [63:0] line, input logic sel);
        logic [31:0] d;
        d = sel ? line[63:32] : line[31:0];
        return {d[15:8], d[31:24], d[7:0], d[23:16]};
    endfunction

    assign gfx_consume = 3'b111;

    // ================================================================ sprite lane
    // record r fetches on lane LANE[r]
    localparam int LANE0 = 0, LANE1 = 2;

    logic [21:0] s_a;
    logic [18:0] s_line;
    logic        s_sel, s_acc;
    assign s_a    = gfx_rom_map(board, variant, spr_req_addr[22:1]);
    assign s_line = line_of(s_a);
    assign s_sel  = s_a[4];

    (* ramstyle = "logic" *) logic [1:0][63:0] sc_data;   // cache line data
    logic [1:0][18:0] sc_line;
    logic [1:0]       sc_valid;
    logic             sc_victim;                          // next line replaced

    fetch_e           rec_q [2], rec_d [2];               // per record
    logic [1:0]       rec_busy, rec_req, rec_stale;       // allocated, request held, absorbed without effect
    logic [1:0][18:0] rec_line;
    logic [1:0][6:0]  rec_seqr;                           // tag sequence per record; the tag is {seq, record}
    logic [6:0]       rec_seq;

    logic [QN-1:0]       q_valid, q_done, q_wait, q_sel;  // entry live, answered, record waited on, cell select
    logic [QN-1:0][7:0]  q_tag;
    logic [QN-1:0][31:0] q_data;
    logic [1:0]          q_head, q_tail;
    logic [2:0]          q_count;

    // fill events per record
    logic [1:0]       f_rsp, f_inflight, f_ok;
    logic [1:0][63:0] f_data;
    always_comb begin
        f_rsp[0]  = gfx_response[LANE0];
        f_rsp[1]  = gfx_response[LANE1];
        f_data[0] = gfx_data[LANE0];
        f_data[1] = gfx_data[LANE1];
        for (int r = 0; r < 2; r++) begin
            f_inflight[r] = rec_busy[r] && !rec_req[r];
            f_ok[r] = f_rsp[r] && f_inflight[r] && !rec_stale[r] &&
                      gfx_response_tag[r == 0 ? LANE0 : LANE1] == {rec_seqr[r], 1'(r)};
        end
    end

    // lookup of the offered request
    logic [1:0] hit_c, hit_r;
    logic       any_c, any_r, alloc_r, push_done;
    logic [1:0] alloc;
    logic       wait_r;
    logic [31:0] push_data;
    always_comb begin
        for (int i = 0; i < 2; i++) begin
            hit_c[i] = sc_valid[i] && sc_line[i] == s_line;
            hit_r[i] = rec_busy[i] && !rec_stale[i] && rec_line[i] == s_line;
        end
        any_c = |hit_c;
        any_r = |hit_r;
        alloc_r = rec_busy[0];                            // record 0 first
        alloc = 2'b00;
        if (s_acc && !any_c && !any_r) alloc[alloc_r] = 1'b1;
        wait_r = any_r ? hit_r[1] : alloc_r;
        push_done = any_c || (any_r && f_ok[wait_r]);
        push_data = 32'd0;
        if (any_c)                     push_data = cell_of(sc_data[hit_c[1]], s_sel);
        else if (any_r && f_ok[wait_r]) push_data = cell_of(f_data[wait_r], s_sel);
    end

    assign spr_req_ready = !spr_rst && q_count != 3'(QN) && rec_busy != 2'b11;
    assign s_acc = spr_req_valid && spr_req_ready;

    // fill records: state register, next state, stale flags, payload
    always_ff @(posedge clk) begin
        if (rst) begin
            rec_q[0] <= F_FREE; rec_q[1] <= F_FREE;
        end else begin
            rec_q[0] <= rec_d[0]; rec_q[1] <= rec_d[1];
        end
    end
    always_comb begin
        for (int r = 0; r < 2; r++) begin
            rec_d[r] = rec_q[r];
            case (rec_q[r])
                F_FREE:   if (alloc[r]) rec_d[r] = F_REQ;
                F_REQ:    if (gfx_ready[r == 0 ? LANE0 : LANE1]) rec_d[r] = F_FLIGHT;
                F_FLIGHT: if (f_rsp[r]) rec_d[r] = F_FREE;
                default:  rec_d[r] = F_FREE;
            endcase
        end
    end
    always_comb begin
        for (int r = 0; r < 2; r++) begin
            rec_busy[r] = rec_q[r] != F_FREE;
            rec_req[r]  = rec_q[r] == F_REQ;
        end
    end
    always_ff @(posedge clk) begin
        if (rst) rec_stale <= 2'b00;
        else begin
            for (int r = 0; r < 2; r++) begin
                if (alloc[r])                    rec_stale[r] <= 1'b0;
                else if (spr_rst && rec_busy[r]) rec_stale[r] <= 1'b1;
            end
        end
    end
    always_ff @(posedge clk) begin
        if (rst) rec_seq <= 7'd0;
        else begin
            for (int r = 0; r < 2; r++) begin
                if (alloc[r]) begin
                    rec_line[r] <= s_line;
                    rec_seqr[r] <= rec_seq;
                end
            end
            if (|alloc) rec_seq <= rec_seq + 7'd1;
        end
    end

    // sprite cache: fills replace lines in fill order
    always_ff @(posedge clk) begin
        if (rst) begin
            sc_valid <= 2'b00; sc_victim <= 1'b0;
        end else if (f_ok[0] && f_ok[1]) begin
            sc_data[sc_victim] <= f_data[0];  sc_line[sc_victim] <= rec_line[0];  sc_valid[sc_victim] <= 1'b1;
            sc_data[!sc_victim] <= f_data[1]; sc_line[!sc_victim] <= rec_line[1]; sc_valid[!sc_victim] <= 1'b1;
        end else if (|f_ok) begin
            sc_data[sc_victim] <= f_data[f_ok[1]];
            sc_line[sc_victim] <= rec_line[f_ok[1]];
            sc_valid[sc_victim] <= 1'b1;
            sc_victim <= !sc_victim;
        end
    end

    // queue entries: pushed at the tail, answered by fills, popped at the head
    logic s_pop;
    assign spr_rsp_valid = q_valid[q_head] && q_done[q_head];
    assign spr_rsp_data  = q_data[q_head];
    assign spr_rsp_tag   = q_tag[q_head];
    assign spr_rsp_error = 1'b0;
    assign s_pop = spr_rsp_valid && spr_rsp_ready;

    always_ff @(posedge clk) begin
        if (rst || spr_rst) begin
            q_valid <= '0; q_done <= '0;
        end else begin
            for (int e = 0; e < QN; e++) begin
                if (q_valid[e] && !q_done[e] && f_ok[q_wait[e]]) begin
                    q_done[e] <= 1'b1;
                    q_data[e] <= cell_of(f_data[q_wait[e]], q_sel[e]);
                end
            end
            if (s_pop) q_valid[q_head] <= 1'b0;
            if (s_acc) begin
                q_valid[q_tail] <= 1'b1;
                q_done[q_tail]  <= push_done;
                q_wait[q_tail]  <= wait_r;
                q_sel[q_tail]   <= s_sel;
                q_tag[q_tail]   <= spr_req_tag;
                q_data[q_tail]  <= push_data;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst || spr_rst) begin
            q_head <= 2'd0; q_tail <= 2'd0; q_count <= 3'd0;
        end else begin
            if (s_pop) q_head <= q_head + 2'd1;
            if (s_acc) q_tail <= q_tail + 2'd1;
            q_count <= q_count + 3'(s_acc) - 3'(s_pop);
        end
    end

    // ================================================================ tile lane
    (* ramstyle = "logic" *) logic [2:0][1:0][63:0] tc_data;   // per plane, two lines
    logic [2:0][1:0][18:0] tc_line;
    logic [2:0][1:0]       tc_valid;
    logic [2:0]            tc_victim;

    logic        ta_valid;                       // answer for the request held at ta_plane/ta_addr
    logic [1:0]  ta_plane;
    logic [21:0] ta_addr;
    logic [31:0] ta_data;
    fetch_e      tp_q, tp_d;                     // pending fetch
    logic        tp_busy, tp_req, tp_stale;
    logic [1:0]  tp_plane;
    logic [21:0] tp_addr;
    logic [1:0]  tp_hi;                         // decoded address bits 20:19 (the board masks keep bits 18:1)
    logic [5:0]  tp_seq;
    logic [18:0] tp_line;
    logic        tp_sel;
    assign tp_line = {tp_hi, tp_addr[18:5], tp_addr[3:1]};
    assign tp_sel  = tp_addr[4];

    logic [1:0]       t_p;
    logic [21:0]      t_raw, t_a;
    logic [18:0]      t_line;
    logic [1:0]       t_hit;
    logic             t_any, t_match, t_lookup, t_fill, t_fill_ok, t_fill_answer;
    logic [2:0][21:0] t_addr;
    always_comb begin
        for (int p = 0; p < 3; p++) begin
            t_addr[p] = tile_mem_addr[p * 22 +: 22];
            tile_mem_ok[p] = tile_mem_req[p] && ta_valid && ta_plane == 2'(p) && t_addr[p] == ta_addr;
        end
        t_p = tile_mem_req[0] ? 2'd0 : tile_mem_req[1] ? 2'd1 : 2'd2;
        t_any = |tile_mem_req;
        t_raw = t_addr[t_p];
        t_a = gfx_rom_map(board, variant, t_raw);
        t_line = line_of(t_a);
        for (int i = 0; i < 2; i++) t_hit[i] = tc_valid[t_p][i] && tc_line[t_p][i] == t_line;
        t_match = |tile_mem_ok;
        t_lookup = t_any && !t_match && !tp_busy && !tile_rst;
        t_fill = gfx_response[1];
        t_fill_ok = t_fill && tp_busy && !tp_req && !tp_stale && gfx_response_tag[1] == {tp_seq, tp_plane};
        t_fill_answer = t_fill_ok && tile_mem_req[tp_plane] && t_addr[tp_plane] == tp_addr;
    end
    assign tile_mem_data = {3{ta_data}};

    always_ff @(posedge clk) begin
        if (rst || tile_rst) begin
            ta_valid <= 1'b0;
        end else if (t_fill_answer) begin
            ta_valid <= 1'b1; ta_plane <= tp_plane; ta_addr <= tp_addr; ta_data <= cell_of(gfx_data[1], tp_sel);
        end else if (t_lookup && |t_hit) begin
            ta_valid <= 1'b1; ta_plane <= t_p; ta_addr <= t_raw; ta_data <= cell_of(tc_data[t_p][t_hit[1]], t_a[4]);
        end else if (ta_valid && !t_match) begin
            ta_valid <= 1'b0;
        end
    end

    // tile fetch: state register, next state, stale flag, sequence, payload
    logic t_start;
    assign t_start = t_lookup && !(|t_hit);
    always_ff @(posedge clk) begin
        if (rst) tp_q <= F_FREE;
        else     tp_q <= tp_d;
    end
    always_comb begin
        tp_d = tp_q;
        case (tp_q)
            F_FREE:   if (t_start) tp_d = F_REQ;
            F_REQ:    if (gfx_ready[1]) tp_d = F_FLIGHT;
            F_FLIGHT: if (t_fill) tp_d = F_FREE;
            default:  tp_d = F_FREE;
        endcase
    end
    assign tp_busy = tp_q != F_FREE;
    assign tp_req  = tp_q == F_REQ;
    always_ff @(posedge clk) begin
        if (rst)                      tp_stale <= 1'b0;
        else if (t_start)             tp_stale <= 1'b0;
        else if (tile_rst && tp_busy) tp_stale <= 1'b1;
    end
    always_ff @(posedge clk) begin
        if (rst)                           tp_seq <= 6'd0;
        else if (tp_q == F_FLIGHT && t_fill) tp_seq <= tp_seq + 6'd1;
    end
    always_ff @(posedge clk) begin
        if (!rst && t_start) begin
            tp_plane <= t_p; tp_addr <= t_raw; tp_hi <= t_a[20:19];
        end
    end

    // lane requests, all from registers
    always_comb begin
        gfx_request[LANE0] = rec_req[0];
        gfx_addr[LANE0]    = word_of(rec_line[0]);
        gfx_tag[LANE0]     = {rec_seqr[0], 1'b0};
        gfx_request[1]     = tp_req;
        gfx_addr[1]        = word_of(tp_line);
        gfx_tag[1]         = {tp_seq, tp_plane};
        gfx_request[LANE1] = rec_req[1];
        gfx_addr[LANE1]    = word_of(rec_line[1]);
        gfx_tag[LANE1]     = {rec_seqr[1], 1'b1};
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            tc_valid <= '0; tc_victim <= 3'b000;
        end else if (t_fill_ok) begin
            tc_data[tp_plane][tc_victim[tp_plane]]  <= gfx_data[1];
            tc_line[tp_plane][tc_victim[tp_plane]]  <= tp_line;
            tc_valid[tp_plane][tc_victim[tp_plane]] <= 1'b1;
            tc_victim[tp_plane] <= !tc_victim[tp_plane];
        end
    end

    // ================================================================ status, faults, state port
    logic [3:0] faults;                          // tile tag, tile stray, sprite tag, sprite stray
    logic [3:0] fault_now;
    logic [7:0] last_req_tag, last_rsp_tag;
    always_comb begin
        fault_now[0] = (f_rsp[0] && !f_inflight[0]) || (f_rsp[1] && !f_inflight[1]);
        fault_now[1] = (f_rsp[0] && f_inflight[0] && !rec_stale[0] && gfx_response_tag[LANE0] != {rec_seqr[0], 1'b0}) ||
                       (f_rsp[1] && f_inflight[1] && !rec_stale[1] && gfx_response_tag[LANE1] != {rec_seqr[1], 1'b1});
        fault_now[2] = t_fill && !(tp_busy && !tp_req);
        fault_now[3] = t_fill && tp_busy && !tp_req && !tp_stale && gfx_response_tag[1] != {tp_seq, tp_plane};
    end
    always_ff @(posedge clk) begin
        if (rst || st_clear) faults <= 4'd0;
        else faults <= faults | fault_now;
    end
    always_ff @(posedge clk) begin
        if (rst) begin
            last_req_tag <= 8'd0; last_rsp_tag <= 8'd0;
        end else begin
            if (s_acc) last_req_tag <= spr_req_tag;
            if (s_pop) last_rsp_tag <= spr_rsp_tag;
        end
    end

    assign fault   = |faults;
    assign st_idle = q_count == 3'd0 && rec_busy == 2'b00 && !tp_busy;
    always_comb begin
        st_rdata = 64'd0;
        case (st_index)
            2'd0: st_rdata[28:0] = {q_tail, q_head, ta_plane, ta_valid, tp_plane, tp_stale, tp_req, tp_busy,
                                    rec_stale, rec_req, rec_busy, q_done, q_valid, q_count};
            2'd1: st_rdata[39:0] = {gfx_tag[1], gfx_tag[LANE1], gfx_tag[LANE0], last_rsp_tag, last_req_tag};
            2'd2: st_rdata[3:0]  = faults;
            default: st_rdata = 64'd0;
        endcase
    end
endmodule

`default_nettype wire
