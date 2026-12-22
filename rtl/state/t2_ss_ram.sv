// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, class C: a RAM by address, 32 / DW accesses per transport word in address order, each
// held LAT clocks and its read taken at the last; every owner input 0 while idle.
`default_nettype none

module t2_ss_ram #(
    parameter logic [7:0]  DEV   = 8'h00,
    parameter int          DW    = 16,          // the RAM's word: 8, 16 or 32 bits
    parameter int          AW    = 16,          // the linear access index's bits
    parameter int          LAT   = 2,           // clocks from an access's address to its read data (1 to 3)
    parameter logic [15:0] WBASE = 16'd0,       // the first transport word this adapter answers
    parameter logic [15:0] WORDS = 16'd1        // transport words it answers
) (
    input  logic          clk,
    input  logic          rst,
    // the transport's adapter bus (t2_state_xport)
    input  logic          ss_go,
    input  logic          ss_write,
    input  logic [7:0]    ss_dev,
    input  logic [15:0]   ss_word,
    input  logic [31:0]   ss_wdata,
    output logic          ack,
    output logic [31:0]   rdata,
    // the RAM: the linear access index (transport word x 32 / DW + access), held with the enable
    output logic          m_own,                // a transfer is in progress
    output logic          m_en,
    output logic          m_we,
    output logic [AW-1:0] m_addr,
    output logic [DW-1:0] m_wdata,
    input  logic [DW-1:0] m_q
);
    localparam int N  = 32 / DW;                // accesses per transport word
    localparam int NB = (N > 1) ? $clog2(N) : 1;
    typedef enum logic [1:0] { R_IDLE, R_ACC, R_ACK } rstate_e;
    rstate_e st;

    logic [NB-1:0]   i;                         // (a) the access within the word
    logic [1:0]      cnt;                       // (a) clocks the access has been held
    logic            wr;                        // (a) the word is a write
    logic [15:0]     rel;                       // (a) the word's index from WBASE
    logic [31:0]     wd, buf_q;                 // (a) the write data, the read data assembled
    logic            hit;
    logic [16:0]     rel_d;                     // the offered word's index from WBASE; bit 16 a borrow
    assign rel_d = {1'b0, ss_word} - {1'b0, WBASE};
    assign hit = ss_go && ss_dev == DEV && rel_d < {1'b0, WORDS};

    assign m_own   = st != R_IDLE;
    assign m_en    = st == R_ACC;
    assign m_we    = st == R_ACC && wr;
    assign m_addr  = st == R_ACC ? AW'(32'(rel) * 32'(N) + 32'(i)) : '0;
    assign m_wdata = (st == R_ACC && wr) ? wd[DW * i +: DW] : '0;

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= R_IDLE; i <= '0; cnt <= 2'd0; wr <= 1'b0; rel <= '0; wd <= '0; buf_q <= '0;
            ack <= 1'b0; rdata <= '0;
        end else begin
            ack <= 1'b0;
            rdata <= 32'd0;
            case (st)
                R_IDLE: if (hit) begin
                    st <= R_ACC; i <= '0; cnt <= 2'd0; wr <= ss_write; rel <= rel_d[15:0]; wd <= ss_wdata;
                end
                R_ACC: if (cnt == 2'(LAT)) begin
                    if (!wr) buf_q[DW * i +: DW] <= m_q;
                    cnt <= 2'd0;
                    if (i == NB'(N - 1)) st <= R_ACK;
                    else i <= i + NB'(1);
                end else cnt <= cnt + 2'd1;
                R_ACK: begin
                    ack <= 1'b1;
                    rdata <= wr ? 32'd0 : buf_q;
                    st <= R_IDLE;
                end
                default: st <= R_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
