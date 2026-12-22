// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, classes D and G: the GP9001's state port regions 0-3 as devices DEV0 to DEV0 + 3, two
// transport words per 64-bit word, low half first; region 3 (the raster) writes only the interrupt latch.
`default_nettype none

module t2_ss_gp #(
    parameter logic [7:0] DEV0 = 8'h28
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
    // the GP9001 block's state port (t2_gp9001), answered only while quiesced
    output logic        st_valid,
    input  logic        st_ready,
    output logic        st_write,
    output logic [3:0]  st_region,
    output logic [15:0] st_index,
    output logic [63:0] st_wdata,
    input  logic        st_done,
    input  logic [63:0] st_rdata,
    input  logic [1:0]  st_err,
    // the raster's interrupt latch, loaded alone (the raster runs on)
    output logic        vint_load,
    output logic        vint_in
);
    localparam logic [3:0] REGION_RASTER = 4'd3;
    typedef enum logic [1:0] { G_IDLE, G_REQ, G_WAIT } gstate_e;
    gstate_e st;

    logic        hit, raster, cached;
    logic [1:0]  region;
    assign hit    = ss_go && ss_dev >= DEV0 && ss_dev <= DEV0 + 8'd3;
    assign region = 2'(ss_dev - DEV0);
    assign raster = {2'd0, region} == REGION_RASTER;

    logic        wr_q, hi_q;                    // (a) the request in hand: a write, its half
    logic [1:0]  reg_q;                         // (a) its region
    logic [14:0] idx_q;                         // (a) its 64-bit word
    logic [31:0] lo_q;                          // (a) a write's low half, waiting for the high half
    logic [63:0] word_q;                        // (a) the last 64-bit word read, and its tag
    logic        tag_ok;                        // (a)
    logic [16:0] tag_q;                         // (a) {region, index}
    assign cached = tag_ok && tag_q == {region, ss_word[15:1]} && !ss_write && ss_word[0];

    assign st_write  = st != G_IDLE && wr_q;
    assign st_region = st != G_IDLE ? {2'd0, reg_q} : 4'd0;
    assign st_index  = st != G_IDLE ? {1'b0, idx_q} : 16'd0;
    assign st_wdata  = (st != G_IDLE && wr_q) ? {ss_wdata, lo_q} : 64'd0;

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= G_IDLE; st_valid <= 1'b0; wr_q <= 1'b0; hi_q <= 1'b0; reg_q <= '0; idx_q <= '0; lo_q <= '0;
            word_q <= '0; tag_ok <= 1'b0; tag_q <= '0; ack <= 1'b0; rdata <= '0; vint_load <= 1'b0; vint_in <= 1'b0;
        end else begin
            ack <= 1'b0;
            rdata <= 32'd0;
            vint_load <= 1'b0;
            case (st)
                G_IDLE: if (hit) begin
                    {wr_q, hi_q, reg_q, idx_q} <= {ss_write, ss_word[0], region, ss_word[15:1]};
                    if (ss_write) tag_ok <= 1'b0;
                    if (ss_write && !ss_word[0]) begin                  // the low half: kept for the high half
                        lo_q <= ss_wdata;
                        ack <= 1'b1;
                    end else if (ss_write && raster) begin              // the raster's high half: vint only
                        vint_load <= 1'b1;
                        vint_in <= ss_wdata[17];
                        ack <= 1'b1;
                    end else if (cached) begin
                        ack <= 1'b1;
                        rdata <= ss_word[0] ? word_q[63:32] : word_q[31:0];
                    end else begin
                        tag_ok <= 1'b0;
                        st_valid <= 1'b1;
                        st <= G_REQ;
                    end
                end
                G_REQ: if (st_ready) begin
                    st_valid <= 1'b0;
                    st <= G_WAIT;
                end
                G_WAIT: if (st_done) begin
                    st <= G_IDLE;
                    if (st_err == 2'd0) begin
                        ack <= 1'b1;
                        if (!wr_q) begin
                            word_q <= st_rdata;
                            tag_ok <= 1'b1;
                            tag_q <= {reg_q, idx_q};
                            rdata <= hi_q ? st_rdata[63:32] : st_rdata[31:0];
                        end
                    end
                end
                default: st <= G_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
