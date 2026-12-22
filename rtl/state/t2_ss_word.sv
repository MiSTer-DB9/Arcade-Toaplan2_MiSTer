// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, class B: an owner's st_load / st_in / st_out word as NW transport words from word WBASE.
`default_nettype none

module t2_ss_word #(
    parameter logic [7:0]  DEV   = 8'h00,
    parameter int          NW    = 1,           // 32-bit words in the owner's state word (1 to 4)
    parameter logic [15:0] WBASE = 16'd0        // the first transport word this adapter answers
) (
    input  logic             clk,
    input  logic             rst,
    // the transport's adapter bus (t2_state_xport)
    input  logic             ss_go,
    input  logic             ss_write,
    input  logic [7:0]       ss_dev,
    input  logic [15:0]      ss_word,
    input  logic [31:0]      ss_wdata,
    output logic             ack,
    output logic [31:0]      rdata,
    // the owner
    output logic             st_load,           // one clock, after the last word's write
    output logic [32*NW-1:0] st_in,
    input  logic [32*NW-1:0] st_out
);
    localparam int IW = (NW > 1) ? $clog2(NW) : 1;
    logic             hit;
    logic [16:0]      rel;                      // the word's index from WBASE; bit 16 a borrow
    logic [IW-1:0]    wi;
    logic [32*NW-1:0] st_q;                     // (a) the words written so far
    assign rel = {1'b0, ss_word} - {1'b0, WBASE};
    assign wi  = IW'(rel);
    assign hit = ss_go && ss_dev == DEV && rel < 17'(NW);
    assign st_in = st_load ? st_q : '0;

    always_ff @(posedge clk) begin
        if (rst) begin
            ack <= 1'b0; rdata <= '0; st_load <= 1'b0; st_q <= '0;
        end else begin
            ack     <= hit;
            st_load <= hit && ss_write && wi == IW'(NW - 1);
            rdata   <= (hit && !ss_write) ? st_out[32 * wi +: 32] : 32'd0;
            if (hit && ss_write) st_q[32 * wi +: 32] <= ss_wdata;
        end
    end
endmodule

`default_nettype wire
