// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, class D: the 68000's register image (toaplan_fx68k_state's ten 64-bit words) as 20 words,
// low half first; answered only while the engine holds the CPU parked.
`default_nettype none

module t2_ss_cpu #(
    parameter logic [7:0] DEV = 8'h20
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
    // the engine's slot port (toaplan_main_bus with B14)
    output logic [3:0]  state_index,
    output logic        capture_request,
    output logic        restore_valid,
    output logic [63:0] restore_word,
    input  logic        capture_valid,
    input  logic        restore_ready,
    input  logic [63:0] capture_word
);
    logic        hit;
    logic        rd_q, wr_q;                    // (a) the one-clock access to the engine
    logic        hi_q;                          // (a) the word's half
    logic [31:0] lo_q;                          // (a) a write's low half, waiting for the high half
    logic [3:0]  idx_q;                         // (a) the 64-bit word
    logic [31:0] hi_d;                          // (a) the high half on its access clock
    assign hit = ss_go && ss_dev == DEV && ss_word < 16'd20;
    assign state_index     = (rd_q || wr_q) ? idx_q : 4'd0;
    assign capture_request = rd_q;
    assign restore_valid   = wr_q;
    assign restore_word    = wr_q ? {hi_d, lo_q} : 64'd0;

    always_ff @(posedge clk) begin
        if (rst) begin
            rd_q <= 1'b0; wr_q <= 1'b0; hi_q <= 1'b0; lo_q <= '0; idx_q <= '0; hi_d <= '0; ack <= 1'b0; rdata <= '0;
        end else begin
            rd_q <= hit && !ss_write;
            wr_q <= hit && ss_write && ss_word[0];
            if (hit) begin
                hi_q <= ss_word[0];
                idx_q <= ss_word[4:1];
                if (ss_write && !ss_word[0]) lo_q <= ss_wdata;
                if (ss_write && ss_word[0]) hi_d <= ss_wdata;
            end
            ack   <= (hit && ss_write && !ss_word[0]) || (rd_q && capture_valid) || (wr_q && restore_ready);
            rdata <= (rd_q && capture_valid) ? (hi_q ? capture_word[63:32] : capture_word[31:0]) : 32'd0;
        end
    end
endmodule

`default_nettype wire
