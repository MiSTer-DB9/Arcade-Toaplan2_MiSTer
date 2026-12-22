// SPDX-License-Identifier: GPL-3.0-or-later
// The four MiSTer controllers as the players' words, with Service and Test from any controller, registered once; while
// controller 1 holds L its directions go to the save-state controls instead of player 1; any controller's Pause.
`default_nettype none

module t2_controls
    import t2_board_pkg::*;
(
    input  logic        clk,
    input  logic        rst,                // platform reset
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [15:0] joy1,               // controller 1, J order: 0 right, 1 left, 2 down, 3 up, 4-6 buttons 1-3,
    input  logic [15:0] joy2,               // 7 Start, 8 Coin, 9 Pause, 14 Service, 15 Test; controllers 2-4 alike
    input  logic [15:0] joy3,
    input  logic [15:0] joy4,
    /* verilator lint_on UNUSEDSIGNAL */
    output player_t     p1,                 // controller 1's controls
    output player_t     p2,                 // controller 2's controls
    output player_t     p3,                 // controller 3's controls
    output player_t     p4,                 // controller 4's controls
    output logic        service,            // any controller's Service
    output logic        test,               // any controller's Test
    input  logic        fo_ct,              // force-off: the key layer off, every word as without it
    output logic [31:0] ui_word,            // the save-state controls' buttons: {L at bit 13, controller 1's directions [3:0]}
    output logic        pause_key,          // any controller's Pause (level)
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic        st_load,            // accepted and ignored
    input  logic [63:0] st_in,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [63:0] st_out              // {14'd0, p4, p3, 12'd0, test, service, p2, p1}
);
    // one controller's word from its J-order bits
    function automatic player_t to_player(input logic [8:0] j);
        player_t w;
        w.up    = j[3];
        w.down  = j[2];
        w.left  = j[1];
        w.right = j[0];
        w.b1    = j[4];
        w.b2    = j[5];
        w.b3    = j[6];
        w.start = j[7];
        w.coin  = j[8];
        return w;
    endfunction

    // the next words
    player_t p1_d, p2_d, p3_d, p4_d;
    logic    service_d, test_d, layer;
    always_comb begin
        layer     = joy1[13] && !fo_ct;
        p1_d      = to_player({joy1[8:4], layer ? 4'd0 : joy1[3:0]});
        p2_d      = to_player(joy2[8:0]);
        p3_d      = to_player(joy3[8:0]);
        p4_d      = to_player(joy4[8:0]);
        service_d = joy1[14] || joy2[14] || joy3[14] || joy4[14];
        test_d    = joy1[15] || joy2[15] || joy3[15] || joy4[15];
    end

    // one register stage
    always_ff @(posedge clk) begin
        if (rst) begin
            p1      <= 9'd0;
            p2      <= 9'd0;
            p3      <= 9'd0;
            p4      <= 9'd0;
            service <= 1'b0;
            test    <= 1'b0;
            ui_word <= 32'd0;
            pause_key <= 1'b0;
        end else begin
            ui_word <= {18'd0, layer, 9'd0, fo_ct ? 4'd0 : joy1[3:0]};   // directions always: a held one is no press
            pause_key <= joy1[9] || joy2[9] || joy3[9] || joy4[9];
            p1      <= p1_d;
            p2      <= p2_d;
            p3      <= p3_d;
            p4      <= p4_d;
            service <= service_d;
            test    <= test_d;
        end
    end

    assign st_out = {14'd0, p4, p3, 12'd0, test, service, p2, p1};
endmodule

`default_nettype wire
