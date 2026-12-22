// SPDX-License-Identifier: GPL-3.0-or-later
// State transport adapter, class E: the sound CPU's 256-bit register image (raizing_z80) as 8 words; the restore after
// the last word runs on service enables (one every second clock) until raizing_z80 reports it done.
`default_nettype none

module t2_ss_t80 #(
    parameter logic [7:0] DEV = 8'h2F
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
    output logic          step,                 // the restore is running
    // raizing_z80's canonical capture and restore (through t2_snd_z80)
    input  logic          z_canon_ready,
    input  logic [255:0]  z_capture_state,
    output logic          z_restore,            // one clock
    output logic [255:0]  z_restore_state,
    input  logic          z_restore_done,
    input  logic          z_canon_fault,
    output logic          svc_ce                // the CPU's service enables during the restore
);
    logic         hit;
    logic [223:0] stage;                        // (a) words 0-6 of a restore
    logic [255:0] img_q;                        // (a) the image at the restore pulse
    logic         run;                          // (a) the restore is running
    logic         tgl;                          // (a) the service enables' every-second-clock toggle
    assign hit = ss_go && ss_dev == DEV && ss_word < 16'd8;
    assign step = run;
    assign svc_ce = run && tgl;
    assign z_restore_state = z_restore ? img_q : 256'd0;

    always_ff @(posedge clk) begin
        if (rst) begin
            stage <= '0; img_q <= '0; run <= 1'b0; tgl <= 1'b0; z_restore <= 1'b0; ack <= 1'b0; rdata <= '0;
        end else begin
            ack <= 1'b0;
            rdata <= 32'd0;
            z_restore <= 1'b0;
            tgl <= run && !tgl;
            if (hit && !ss_write && z_canon_ready) begin
                ack <= 1'b1;
                rdata <= z_capture_state[32 * ss_word[2:0] +: 32];
            end
            if (hit && ss_write) begin
                if (ss_word[2:0] != 3'd7) begin
                    stage[32 * ss_word[2:0] +: 32] <= ss_wdata;
                    ack <= 1'b1;
                end else begin
                    img_q <= {ss_wdata, stage};
                    z_restore <= 1'b1;
                    run <= 1'b1;
                end
            end
            if (run && !z_restore && (z_restore_done || z_canon_fault)) begin
                run <= 1'b0;
                ack <= z_restore_done;
            end
        end
    end
endmodule

`default_nettype wire
