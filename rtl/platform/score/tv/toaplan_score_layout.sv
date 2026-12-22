// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_score_layout.sv lines 1-92, TheJesusFish, GPL-3.0-or-later.
// Modified: the work-RAM limit keyed to this core's board ids, 64 KB on boards 0 and 1, else 16 KB (HK; patches/toaplan_score_layout_hk.patch); each line's first and last byte offset out, for a write test per line (H1; patches/toaplan_score_layout_h1.patch); a line sharing bytes with an earlier one keeps its guards but its bytes are stored once, in a table of merged spans the walk's byte pass reads (H2; patches/toaplan_score_layout_h2.patch).
// SPDX-License-Identifier: GPL-3.0-or-later
// Version, range count, board, reserved, 32-bit set/media ID, then six bytes
// per range: work-RAM offset, length, first/last initialization sentinels.
module toaplan_score_layout (
    input  logic        clk, reset, invalidate, download, wr,
    input  logic [2:0]  board_id,
    input  logic [26:0] address,
    input  logic [7:0]  data,
    input  logic [1:0]  query,
    output logic        valid,
    output logic [31:0] title_id,
    output logic [2:0]  range_count,
    output logic [8:0]  score_bytes,
    output logic [14:0] first_word, last_word,
    output logic [15:0] range_offset,
    output logic [8:0]  range_length,
    output logic [7:0]  range_first, range_last,
    output logic [63:0] line_lo, line_hi,   // H1: each line's first and last byte offset
    output logic [2:0]  span_count,         // H2: merged spans, for the walk's byte pass
    output logic [15:0] span_offset,
    output logic [8:0]  span_length
);
    logic receiving, bad;
    logic [5:0] next_address;
    logic [2:0] field, records;
    logic [15:0] offset, length;
    logic [7:0] first;
    logic [3:0][15:0] offsets;
    logic [3:0][8:0] lengths;
    logic [3:0][7:0] firsts,lasts;
    logic [3:0][15:0] ends;    // H1: each line's last byte offset
    logic [3:0][15:0] span_offs, span_ends;    // H2: the merged spans, in order
    logic [3:0][8:0] span_lens;
    logic [2:0] spans;                         // H2: spans in use
    logic [2:0] merge;                         // H2: merge stage, 0 idle
    logic [3:0] ov_q, ovl;                     // H2: spans the line shares a byte with, from its field 4
    logic [15:0] m_lo, m_hi;                   // H2: the union's first and last byte
    logic [15:0] p_lo0, p_lo1, p_hi0, p_hi1;   // H2: the union's bounds, pairwise
    logic [9:0] d_0, d_1, m_drop;              // H2: bytes of the spans the union absorbs
    logic [16:0] m_len, m_total;               // H2: the union's length and the new total
    logic [3:0] ov_now;
    wire [3:0] span_in = {spans>3'd3, spans>3'd2, spans>3'd1, spans>3'd0};    // H2: spans in use, one bit each
    logic [3:0][15:0] c_lo, c_hi;
    logic [3:0][9:0] c_len;
    logic [3:0][15:0] k_offs, k_ends;
    logic [3:0][8:0] k_lens;
    logic [2:0] k_n;
    wire [16:0] limit = board_id==3'd0 || board_id==3'd1 ? 17'h10000 : 17'h04000;    // HK: TP-024 and TP-033 64 KB, else 16 KB
    wire [16:0] limit_next = {1'b0,offset}+{1'b0,length};
    wire [16:0] final_byte = limit_next-17'd1;
    wire [16:0] bytes_next = {8'd0,score_bytes}+{1'b0,length};
    assign range_offset = offsets[query];
    assign range_length = lengths[query];
    assign range_first = firsts[query];
    assign range_last = lasts[query];
    assign line_lo = offsets;    // H1
    assign line_hi = ends;       // H1
    assign span_count = spans;              // H2
    assign span_offset = span_offs[query];  // H2
    assign span_length = span_lens[query];  // H2

    // H2: the spans the line shares a byte with (its offset and length are complete at its field 4)
    always_comb for (int i=0; i<4; i++)
        ov_now[i] = span_in[i] && offset<=span_ends[i] && span_offs[i]<=final_byte[15:0];

    // H2: each span's bounds and bytes if the union absorbs it, else the line's own bounds and none
    always_comb for (int i=0; i<4; i++) begin
        c_lo[i] = ovl[i] ? span_offs[i] : m_lo;
        c_hi[i] = ovl[i] ? span_ends[i] : m_hi;
        c_len[i] = ovl[i] ? {1'b0,span_lens[i]} : 10'd0;
    end

    // H2: the spans the union leaves, in order, then the union
    always_comb begin
        k_offs = span_offs;
        k_ends = span_ends;
        k_lens = span_lens;
        k_n = '0;
        for (int i=0; i<4; i++) if (span_in[i] && !ovl[i]) begin
            k_offs[k_n[1:0]] = span_offs[i];
            k_ends[k_n[1:0]] = span_ends[i];
            k_lens[k_n[1:0]] = span_lens[i];
            k_n = k_n+3'd1;
        end
        k_offs[k_n[1:0]] = m_lo;
        k_ends[k_n[1:0]] = m_hi;
        k_lens[k_n[1:0]] = m_len[8:0];
    end

    always_ff @(posedge clk) begin
        if (reset || invalidate || (download && !receiving)) begin
            receiving <= download && !reset && !invalidate;
            valid <= 1'b0;
            bad <= wr && download;
            next_address <= '0;
            title_id <= '0;
            range_count <= '0;
            score_bytes <= '0;
            first_word <= '1;
            last_word <= '0;
            field <= '0;
            records <= '0;
            spans <= '0;    // H2
            merge <= '0;    // H2
        end else if (download && wr) begin
            if (address!={21'd0,next_address} || next_address>=6'd32) bad <= 1'b1;
            else begin
                next_address <= next_address+1'b1;
                case (next_address)
                    6'd0: if (data!=8'd1) bad <= 1'b1;
                    6'd1: if (data>=8'd1 && data<=8'd4) range_count <= data[2:0];
                          else bad <= 1'b1;
                    6'd2: if (data!={5'd0,board_id} || board_id>3'd4) bad <= 1'b1;
                    6'd3: if (data!=0) bad <= 1'b1;
                    6'd4,6'd5,6'd6,6'd7: title_id <= {title_id[23:0],data};
                    default: begin
                        field <= field==3'd5 ? 3'd0 : field+1'b1;
                        case (field)
                            3'd0: offset[15:8] <= data;
                            3'd1: offset[7:0] <= data;
                            3'd2: length[15:8] <= data;
                            3'd3: length[7:0] <= data;
                            3'd4: begin
                                first <= data;
                                ov_q <= ov_now;                  // H2
                                if (merge!=3'd0) bad <= 1'b1;    // H2: a merge still running
                            end
                            3'd5: begin
                                if (records>=range_count || length==0 || limit_next>limit ||
                                    (bytes_next>17'd256 && ov_q==4'd0) || merge!=3'd0)    // H2: a merged total is checked after the merge
                                    bad <= 1'b1;
                                else begin
                                    offsets[records[1:0]] <= offset;
                                    lengths[records[1:0]] <= length[8:0];
                                    firsts[records[1:0]] <= first;
                                    lasts[records[1:0]] <= data;
                                    ends[records[1:0]] <= final_byte[15:0];    // H1
                                    if (ov_q==4'd0) begin    // H2: a line apart from the others is its own span
                                        score_bytes <= bytes_next[8:0];
                                        span_offs[spans[1:0]] <= offset;
                                        span_ends[spans[1:0]] <= final_byte[15:0];
                                        span_lens[spans[1:0]] <= length[8:0];
                                        spans <= spans+3'd1;
                                    end else begin    // H2: else merged in four more stages
                                        merge <= 3'd1;
                                        ovl <= ov_q;
                                        m_lo <= offset;
                                        m_hi <= final_byte[15:0];
                                    end
                                    if (offset[15:1]<first_word) first_word <= offset[15:1];
                                    if (final_byte[15:1]>last_word) last_word <= final_byte[15:1];
                                end
                                records <= records+1'b1;
                            end
                            default: bad <= 1'b1;
                        endcase
                    end
                endcase
            end
        end else if (!download && receiving && merge==3'd0) begin    // H2: after any merge
            receiving <= 1'b0;
            valid <= !bad && field==0 && records!=0 && records==range_count && title_id!=0 && score_bytes!=0;
        end
        // H2: the union's bounds pairwise, then whole, then its length and the total, then the new table
        if (!(reset || invalidate || (download && !receiving)) && merge!=3'd0) begin
            merge <= merge==3'd4 ? 3'd0 : merge+3'd1;
            case (merge)
                3'd1: begin
                    p_lo0 <= c_lo[0]<c_lo[1] ? c_lo[0] : c_lo[1];
                    p_lo1 <= c_lo[2]<c_lo[3] ? c_lo[2] : c_lo[3];
                    p_hi0 <= c_hi[0]>c_hi[1] ? c_hi[0] : c_hi[1];
                    p_hi1 <= c_hi[2]>c_hi[3] ? c_hi[2] : c_hi[3];
                    d_0 <= c_len[0]+c_len[1];
                    d_1 <= c_len[2]+c_len[3];
                end
                3'd2: begin
                    m_lo <= p_lo0<p_lo1 ? p_lo0 : p_lo1;
                    m_hi <= p_hi0>p_hi1 ? p_hi0 : p_hi1;
                    m_drop <= d_0+d_1;
                end
                3'd3: begin
                    m_len <= {1'b0,m_hi}-{1'b0,m_lo}+17'd1;
                    m_total <= {8'd0,score_bytes}-{7'd0,m_drop}+{1'b0,m_hi}-{1'b0,m_lo}+17'd1;
                end
                default: begin
                    if (m_total>17'd256 || m_len>17'd256) bad <= 1'b1;
                    else begin
                        span_offs <= k_offs;
                        span_ends <= k_ends;
                        span_lens <= k_lens;
                        spans <= k_n+3'd1;
                        score_bytes <= m_total[8:0];
                    end
                end
            endcase
        end
    end
endmodule
