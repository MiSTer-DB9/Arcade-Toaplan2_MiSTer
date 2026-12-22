// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, class F: opl2_fpga's M2 port (words 0x000-0x16D; a read three clocks after the address, a
// write one clock); word 0x169, the sample divider's count, is read-only and its write is not issued.
`default_nettype none

module t2_ss_m2 #(
    parameter logic [7:0] DEV = 8'h32
) (
    input  logic        clk,
    input  logic        rst,
    // the transport's adapter bus (t2_state_xport)
    input  logic        ss_go,
    input  logic        ss_write,
    input  logic [7:0]  ss_dev,
    input  logic [15:0] ss_word,
    input  logic [31:0] ss_wdata,
    output logic        ack,
    output logic [31:0] rdata,
    // M2 (answered by the chip only while ss_frozen)
    output logic [8:0]  ss_a,
    output logic        ss_we,
    output logic [31:0] ss_d,
    input  logic [31:0] ss_q
);
    localparam logic [15:0] WORDS = 16'h016E;
    localparam logic [8:0]  RO_DIV = 9'h169;
    logic       hit;
    logic       busy;                           // (a) a read waiting for its data
    logic [1:0] cnt;                            // (a) clocks since the address
    logic [8:0] a_q;                            // (a) the word
    assign hit   = ss_go && ss_dev == DEV && ss_word < WORDS;
    assign ss_a  = (busy || ss_we) ? a_q : 9'd0;

    always_ff @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; cnt <= 2'd0; a_q <= '0; ss_we <= 1'b0; ss_d <= '0; ack <= 1'b0; rdata <= '0;
        end else begin
            ack <= 1'b0;
            rdata <= 32'd0;
            ss_we <= 1'b0;
            ss_d <= 32'd0;
            if (hit && ss_write) begin
                ack <= 1'b1;
                if (ss_word[8:0] != RO_DIV) begin
                    ss_we <= 1'b1;
                    ss_d <= ss_wdata;
                    a_q <= ss_word[8:0];
                end
            end else if (hit) begin
                busy <= 1'b1;
                cnt <= 2'd0;
                a_q <= ss_word[8:0];
            end else if (busy) begin
                cnt <= cnt + 2'd1;
                if (cnt == 2'd3) begin
                    busy <= 1'b0;
                    ack <= 1'b1;
                    rdata <= ss_q;
                end
            end
        end
    end
endmodule

`default_nettype wire
