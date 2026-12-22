// SPDX-License-Identifier: GPL-3.0-or-later
// The one state transport: a registered request onto every owner's adapter, their answers ORed in two registered levels.
`default_nettype none

module t2_state_xport #(
    parameter int NA = 32                       // adapter answer lanes (a multiple of 8, at most 64)
) (
    input  logic                 clk,
    input  logic                 rst,
    // master (t2_state_map): held until rs_ack
    input  logic                 rq_valid,
    input  logic                 rq_write,
    input  logic [7:0]           rq_dev,
    input  logic [15:0]          rq_word,
    input  logic [31:0]          rq_wdata,
    output logic                 rs_ack,
    output logic                 rs_fault,      // no answer within the bound, or a write to a device not frozen
    output logic [31:0]          rs_rdata,
    // the owners' frozen acknowledgements by device number (t2_halt): writes are issued only to a frozen device
    input  logic [63:0]          frozen,
    // the bus to the adapters: a one-clock start, the request held until the answer
    output logic                 ss_go,
    output logic                 ss_rd,         // a read, high from the start to the answer
    output logic                 ss_write,
    output logic [7:0]           ss_dev,
    output logic [15:0]          ss_word,
    output logic [31:0]          ss_wdata,
    // the adapters' answers: one lane each, zero data unless that lane answers
    input  logic [NA-1:0]        a_ack,
    input  logic [NA-1:0][31:0]  a_rdata,
    input  logic [NA-1:0]        a_step         // the lane runs an internal step (replay, restore, private exit)
);
    localparam int NG = NA / 8;
    localparam int unsigned SHORT_BOUND = t2_state_pkg::ADAPTER_BOUND;
    localparam logic [23:0] LONG_BOUND  = 24'hFFFFFF;          // an internal step: about 0.2 s

    typedef enum logic [1:0] { X_IDLE, X_BUSY, X_ANSWER, X_DROP } xstate_e;
    xstate_e st;

    // ---- the answer tree: groups of eight, then the groups, each level registered (H16: no mux wider than 8:1) ----
    logic [NG-1:0]        g_ack, g_ack_d;        // (b) level 1
    logic [NG-1:0][31:0]  g_data, g_data_d;      // (b) level 1
    logic                 t_ack, t_ack_d;        // (b) level 2
    logic [31:0]          t_data, t_data_d;      // (b) level 2
    always_comb begin
        g_ack_d  = '0;
        g_data_d = '0;
        for (int g = 0; g < NG; g++)
            for (int i = 0; i < 8; i++) begin
                g_ack_d[g]  = g_ack_d[g] | a_ack[g * 8 + i];
                g_data_d[g] = g_data_d[g] | a_rdata[g * 8 + i];
            end
        t_ack_d  = |g_ack;
        t_data_d = '0;
        for (int g = 0; g < NG; g++) t_data_d = t_data_d | g_data[g];
    end
    always_ff @(posedge clk) begin
        g_ack  <= st == X_BUSY ? g_ack_d : '0;
        g_data <= g_data_d;
        t_ack  <= st == X_BUSY && t_ack_d;
        t_data <= t_data_d;
    end

    // ---- the bound: short for a plain owner, long while a lane runs an internal step ----
    logic [23:0] timer;                          // (a) clocks since the start
    logic        stepping;                       // (b) any lane in an internal step, registered
    logic [2:0]  step_q;                         // (a) stepping in the last three clocks: a step's answer still in the tree
    always_ff @(posedge clk) stepping <= |a_step;
    always_ff @(posedge clk) step_q <= {step_q[1:0], stepping};
    wire timeout = (stepping || |step_q) ? (timer == LONG_BOUND) : (timer >= 24'(SHORT_BOUND));

    // ---- the request's life: start, wait for the tree's answer or the bound, answer, wait for the drop ----
    wire write_refused = rq_write && (rq_dev[7:6] != 2'b00 || !frozen[rq_dev[5:0]]);
    always_ff @(posedge clk) begin
        if (rst) begin
            st <= X_IDLE; ss_go <= 1'b0; ss_rd <= 1'b0; ss_write <= 1'b0; ss_dev <= '0; ss_word <= '0;
            ss_wdata <= '0; rs_ack <= 1'b0; rs_fault <= 1'b0; rs_rdata <= '0; timer <= '0;
        end else begin
            ss_go  <= 1'b0;
            rs_ack <= 1'b0;
            case (st)
                X_IDLE: if (rq_valid) begin
                    if (write_refused) begin
                        rs_ack <= 1'b1; rs_fault <= 1'b1; rs_rdata <= '0;
                        st <= X_DROP;
                    end else begin
                        ss_go <= 1'b1; ss_rd <= !rq_write; ss_write <= rq_write;
                        ss_dev <= rq_dev; ss_word <= rq_word; ss_wdata <= rq_wdata;
                        timer <= '0;
                        st <= X_BUSY;
                    end
                end
                X_BUSY: begin
                    timer <= timer + 24'd1;
                    if (t_ack) begin
                        rs_ack <= 1'b1; rs_fault <= 1'b0; rs_rdata <= t_data; ss_rd <= 1'b0;
                        st <= X_DROP;
                    end else if (timeout) begin
                        rs_ack <= 1'b1; rs_fault <= 1'b1; rs_rdata <= '0; ss_rd <= 1'b0;
                        st <= X_ANSWER;
                    end
                end
                X_ANSWER: st <= X_DROP;              // a late lane answer after the bound is discarded here
                X_DROP: if (!rq_valid) st <= X_IDLE;
                default: st <= X_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
