// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, class A: RaizingMD's auto_ss bus for devices LO to HI; every owner input 0 while idle.
`default_nettype none

module t2_ss_auto #(
    parameter logic [7:0] LO = 8'h01,
    parameter logic [7:0] HI = 8'h11
) (
    input  logic        clk,
    input  logic        rst,
    // the transport's adapter bus (t2_state_xport)
    input  logic        ss_go,
    input  logic        ss_rd,
    input  logic        ss_write,
    input  logic [7:0]  ss_dev,
    input  logic [15:0] ss_word,
    input  logic [31:0] ss_wdata,
    output logic        ack,
    output logic [31:0] rdata,
    output logic        step,               // an owner's internal step after a write (the replay)
    // the owners' auto_ss bus: reads answered combinationally, writes one clock
    output logic        auto_rd,
    output logic        auto_wr,
    output logic [31:0] auto_wdata,
    output logic [7:0]  auto_dev,
    output logic [15:0] auto_idx,
    input  logic [31:0] auto_q,
    input  logic        auto_ack,
    input  logic        auto_step           // high from the clock after a write until its internal step ends
);
    logic active;                           // (a) a request for this group is out
    logic wr_q;                             // (a) the write's clock
    logic [1:0] wr_age;                     // (a) clocks since the write: the owner's step shows within one
    logic rd_ans, wr_ans;
    assign auto_rd    = active && ss_rd;
    assign auto_wr    = wr_q;
    assign auto_wdata = active ? ss_wdata : 32'd0;
    assign auto_dev   = active ? ss_dev : 8'd0;
    assign auto_idx   = active ? ss_word : 16'd0;
    assign rd_ans     = auto_rd && auto_ack;
    assign wr_ans     = active && !ss_rd && wr_age == 2'd2 && !auto_step;
    assign step       = active && auto_step;

    always_ff @(posedge clk) begin
        if (rst) begin
            active <= 1'b0; wr_q <= 1'b0; wr_age <= 2'd0; ack <= 1'b0; rdata <= '0;
        end else begin
            wr_q  <= ss_go && ss_write && ss_dev >= LO && ss_dev <= HI;
            ack   <= rd_ans || wr_ans;
            rdata <= rd_ans ? auto_q : 32'd0;
            if (ss_go) begin
                active <= ss_dev >= LO && ss_dev <= HI;
                wr_age <= 2'd0;
            end else if (rd_ans || wr_ans) active <= 1'b0;
            else if (wr_age != 2'd2 && (wr_q || wr_age != 2'd0)) wr_age <= wr_age + 2'd1;
        end
    end
endmodule

`default_nettype wire
