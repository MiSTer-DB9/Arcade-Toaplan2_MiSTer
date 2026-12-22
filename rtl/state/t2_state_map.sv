// SPDX-License-Identifier: GPL-3.0-or-later
// The slot file's 64-bit word stream onto the state transport: two 32-bit owner words per file word, in owner order.
`default_nettype none

module t2_state_map
    import t2_state_pkg::*;
(
    input  logic        clk,
    input  logic        rst,
    input  t2_board_pkg::board_t board,              // the board, registered and static while it runs
    // the slot file's stream (toaplan_state_file's state_index, capture and restore ports)
    input  logic [18:0] file_index,
    input  logic        capture_request,
    output logic        capture_valid,
    output logic [63:0] capture_word,
    input  logic        restore_valid,
    input  logic [63:0] restore_word,
    output logic        restore_ready,
    // the transport's master side
    output logic        rq_valid,
    output logic        rq_write,
    output logic [7:0]  rq_dev,
    output logic [15:0] rq_word,
    output logic [31:0] rq_wdata,
    input  logic        rs_ack,
    input  logic        rs_fault,
    input  logic [31:0] rs_rdata,
    output logic        fault               // a transport fault or the file's index out of step; cleared between words
);
    typedef enum logic [2:0] { S_IDLE, S_ISSUE, S_WAIT, S_NEXT, S_SKIP, S_DONE, S_HOLD } state_e;
    state_e state, state_d;

    logic             req, write_q, half;      // (a) the file word in hand: a write, the half being moved
    logic [K_W-1:0]   k;                       // (a) the cursor: owner slot
    logic [15:0]      w;                       // (a) the cursor: word within the slot
    logic [15:0]      w_last;                  // (a) the slot's last word, held with k
    logic             at_end;                  // (a) past the last owner: halves are padding
    logic [18:0]      fidx;                    // (a) the file words served since word 0
    logic [63:0]      buf_q;                   // (a) the 64-bit word being assembled or split
    logic [K_W-1:0]   k_nx;                    // (d) the next slot to try
    logic [15:0]      nx_words;                // (d) its words, registered one clock ahead of S_SKIP's test

    assign req = capture_request || restore_valid;

    // ---- FSM: one state register, next state apart (H14) ----
    always_comb begin
        state_d = state;
        case (state)
            S_IDLE:  if (req) state_d = S_ISSUE;
            S_ISSUE: state_d = at_end ? S_NEXT : S_WAIT;
            S_WAIT:  if (rs_ack) state_d = S_NEXT;
            S_NEXT:  state_d = (w == w_last && !at_end) ? S_SKIP : (half ? S_DONE : S_ISSUE);
            S_SKIP:  if (nx_words != 16'd0 || k_nx == K_W'(N_SLOT)) state_d = half ? S_DONE : S_ISSUE;
            S_DONE:  state_d = S_HOLD;
            S_HOLD:  if (!req) state_d = S_IDLE;
            default: state_d = S_IDLE;
        endcase
    end
    always_ff @(posedge clk) begin
        if (rst) state <= S_IDLE;
        else     state <= state_d;
    end

    // ---- the cursor: reset at the file's word 0, advanced one owner word per transport answer ----
    always_ff @(posedge clk) begin
        if (rst) begin
            k <= '0; w <= '0; w_last <= 16'd3; at_end <= 1'b0; half <= 1'b0; fidx <= '0; fault <= 1'b0;
            k_nx <= '0; nx_words <= '0; write_q <= 1'b0; buf_q <= '0;
        end else begin
            case (state)
                S_IDLE: if (req) begin
                    write_q <= restore_valid;
                    half    <= 1'b0;
                    buf_q   <= restore_valid ? restore_word : 64'd0;
                    if (file_index == 19'd0) begin
                        k <= '0; w <= '0; w_last <= slot_words(board, '0) - 16'd1; at_end <= 1'b0;
                        fidx <= '0; fault <= 1'b0;
                    end else if (file_index != fidx) fault <= 1'b1;
                end else fault <= 1'b0;             // the file acted on it while it asked: not left for the next transfer
                S_WAIT: if (rs_ack) begin
                    if (rs_fault) fault <= 1'b1;
                    if (!write_q) buf_q[{half, 5'd0} +: 32] <= rs_rdata;
                end
                S_NEXT: begin
                    if (w != w_last || at_end) begin
                        w <= w + 16'd1;
                        half <= !half;
                    end else begin
                        k_nx <= k + K_W'(1);
                        nx_words <= slot_words(board, k + K_W'(1));
                    end
                end
                S_SKIP: begin
                    if (nx_words != 16'd0) begin
                        k <= k_nx; w <= '0; w_last <= nx_words - 16'd1; half <= !half;
                    end else if (k_nx == K_W'(N_SLOT)) begin
                        at_end <= 1'b1; w <= '0; half <= !half;
                    end else begin
                        k_nx <= k_nx + K_W'(1);
                        nx_words <= slot_words(board, k_nx + K_W'(1));
                    end
                end
                S_DONE: fidx <= fidx + 19'd1;
                default: ;
            endcase
        end
    end

    // ---- the transport request: registered, held until the answer ----
    always_ff @(posedge clk) begin
        if (rst) begin
            rq_valid <= 1'b0; rq_write <= 1'b0; rq_dev <= '0; rq_word <= '0; rq_wdata <= '0;
        end else if (state == S_ISSUE && !at_end) begin
            rq_valid <= 1'b1;
            rq_write <= write_q;
            rq_dev   <= slot_dev(k);
            rq_word  <= w;
            rq_wdata <= buf_q[{half, 5'd0} +: 32];
        end else if (rs_ack) rq_valid <= 1'b0;
    end

    // ---- the file's answer: one clock per file word ----
    always_ff @(posedge clk) begin
        if (rst) begin
            capture_valid <= 1'b0; restore_ready <= 1'b0; capture_word <= '0;
        end else begin
            capture_valid <= state == S_DONE && !write_q;
            restore_ready <= state == S_DONE && write_q;
            if (state == S_DONE) capture_word <= buf_q;
        end
    end
endmodule

`default_nettype wire
