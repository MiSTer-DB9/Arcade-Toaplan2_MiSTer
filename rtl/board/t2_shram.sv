// SPDX-License-Identifier: GPL-3.0-or-later
// The RAM the 68000 shares with the sound CPU: one single-port M10K behind a fixed-priority sequencer, so neither CPU waits.
`default_nettype none

module t2_shram #(
    parameter int AW = 11,                      // address bits of the RAM and of each port (2 KB)
    parameter int B_PERIOD = 24,                // clocks between the sound CPU's clock enables (fm_ce: 81 / 3.375 MHz)
    parameter int B_LEAD = 5                    // clocks from a sound-CPU read's issue to its b_ce (1 to B_PERIOD-1)
) (
    input  logic          clk,
    input  logic          rst,                  // the CPUs' reset: clears their requests, not the RAM
    input  logic          b_mcu,                // MCU mode (TP-021): B reads at b_rd's first clock, then re-read while b_rd
    // the 68000's port (t2_tp025_io): a request on one clock; a read's byte in a_q three clocks later, with a_done
    input  logic          a_req,
    input  logic          a_write,
    input  logic [AW-1:0] a_addr,
    input  logic [7:0]    a_wdata,
    input  logic          a_reread,             // read the request's address again on every free clock
    output logic [7:0]    a_q,                  // the byte of the 68000's latest read, the request's or a re-read's
    output logic          a_done,               // the request's byte is in a_q (one clock)
    // the sound CPU's port: a request on one clock (b_req: a write, or a read at once), or a read issued B_LEAD clocks
    // before each b_ce while b_rd is high (one request per b_ce period); a read's byte in b_q with b_done
    input  logic          b_ce,                 // the sound CPU's clock enable, the edge its read data is latched on
    input  logic          b_rd,                 // the sound CPU reads the RAM (its read strobe with the RAM selected)
    input  logic          b_req,
    input  logic          b_write,
    input  logic [AW-1:0] b_addr,
    input  logic [7:0]    b_wdata,
    output logic [7:0]    b_q,                  // the byte of the sound CPU's latest read, the request's or a re-read's
    output logic          b_done,               // the request's byte is in b_q (one clock)
    // state access: the RAM by address while st_en, only while both CPUs are held; a read's byte two clocks later
    input  logic          st_en,
    input  logic          st_we,
    input  logic [AW-1:0] st_addr,
    input  logic [7:0]    st_wdata,
    output logic [7:0]    st_q,
    output logic          st_done
);
    // the sound CPU's read instant: B_LEAD clocks before each b_ce while b_rd is high (b_ph is 0 on b_ce's clock)
    localparam int PW = $clog2(B_PERIOD);
    localparam logic [PW-1:0] B_LAST = PW'(B_PERIOD - 1);
    localparam logic [PW-1:0] B_ISSUE = PW'(B_PERIOD - B_LEAD);
    logic [PW-1:0] b_ph;                        // (a) clocks since the sound CPU's last b_ce, kept in step by b_ce
    logic          b_rd_l;                      // (a) b_rd one clock ago: the MCU mode's first read clock
    logic          b_go, b_new, b_rr;
    always_ff @(posedge clk) b_ph <= b_ce ? PW'(1) : (b_ph == B_LAST) ? '0 : b_ph + PW'(1);
    always_ff @(posedge clk) b_rd_l <= b_rd;
    assign b_go  = b_mcu ? b_rd && !b_rd_l : b_rd && b_ph == B_ISSUE;
    assign b_new = b_req || b_go;
    assign b_rr  = b_mcu && b_rd && b_rd_l;     // the MCU mode's re-read, after its first read clock

    // each CPU's request, registered on its own strobe and held until the sequencer takes it
    logic          a_pend, b_pend;              // (a) a request waiting
    logic          a_wr, b_wr;                  // (a) its write flag, address and byte
    logic [AW-1:0] a_ad, b_ad;
    logic [7:0]    a_wd, b_wd;
    always_ff @(posedge clk) if (a_req) {a_wr, a_ad, a_wd} <= {a_write, a_addr, a_wdata};
    always_ff @(posedge clk) if (b_new) {b_wr, b_ad, b_wd} <= {b_req && b_write, b_addr, b_wdata};

    // one access per clock, fixed priority: the 68000's request, the sound CPU's, the 68000's re-read, the MCU's, state
    typedef enum logic [2:0] { G_NONE, G_A, G_B, G_AR, G_BR, G_ST } grant_e;
    grant_e gnt;
    always_comb begin
        gnt = G_NONE;
        if (a_pend) gnt = G_A;
        else if (b_pend) gnt = G_B;
        else if (a_reread) gnt = G_AR;
        else if (b_rr) gnt = G_BR;
        else if (st_en) gnt = G_ST;
    end

    // a request waits from its strobe until its grant
    always_ff @(posedge clk) begin
        if (rst) a_pend <= 1'b0;
        else if (a_req) a_pend <= 1'b1;
        else if (gnt == G_A) a_pend <= 1'b0;
    end
    always_ff @(posedge clk) begin
        if (rst) b_pend <= 1'b0;
        else if (b_new) b_pend <= 1'b1;
        else if (gnt == G_B) b_pend <= 1'b0;
    end

    // the granted port's access to the RAM
    logic          m_we;
    logic [AW-1:0] m_ad;
    logic [7:0]    m_wd;
    always_comb begin
        m_we = 1'b0;
        m_ad = a_ad;
        m_wd = a_wd;
        case (gnt)
            G_A:     m_we = a_wr;
            G_B:     {m_we, m_ad, m_wd} = {b_wr, b_ad, b_wd};
            G_BR:    m_ad = b_ad;
            G_ST:    {m_we, m_ad, m_wd} = {st_we, st_addr, st_wdata};
            default: ;                          // a re-read reads the 68000's address; no grant reads it too, unused
        endcase
    end

    // the RAM: 2^AW x 8, single port, registered read; on a write clock it reads the old byte, which no port takes
    (* ramstyle = "M10K" *) logic [7:0] mem [0:(1 << AW) - 1];
    logic [7:0] q;
    always_ff @(posedge clk) begin
        if (m_we) mem[m_ad] <= m_wd;
        q <= mem[m_ad];
    end

    // whose read the RAM's byte is next clock
    logic rd_a, dn_a, rd_b, dn_b, rd_s;         // (d) the read in flight: each port's any read and its request's; state
    always_ff @(posedge clk) begin
        if (rst) {rd_a, dn_a, rd_b, dn_b} <= 4'b0000;
        else begin
            rd_a <= gnt == G_A && !a_wr || gnt == G_AR;
            dn_a <= gnt == G_A && !a_wr;
            rd_b <= gnt == G_B && !b_wr || gnt == G_BR;
            dn_b <= gnt == G_B && !b_wr;
        end
    end
    always_ff @(posedge clk) rd_s <= gnt == G_ST && !st_we;

    // each port's reply: its byte, with its done flag on the same clock
    always_ff @(posedge clk) if (rd_a) a_q <= q;
    always_ff @(posedge clk) if (rd_b) b_q <= q;
    always_ff @(posedge clk) if (rd_s) st_q <= q;
    always_ff @(posedge clk) begin
        if (rst) {a_done, b_done} <= 2'b00;
        else {a_done, b_done} <= {dn_a, dn_b};
    end
    always_ff @(posedge clk) st_done <= rd_s;
endmodule

`default_nettype wire
