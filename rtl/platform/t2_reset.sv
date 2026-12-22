// SPDX-License-Identifier: GPL-3.0-or-later
// Reset chain: platform reset (asynchronous assert, synchronous release) and the registered board reset, which is
// released only at a raster frame start so that every release falls at the same enable phase (PLAN 4.2 B.1).
`default_nettype none

module t2_reset (
    input  logic clk,
    input  logic reset_in,     // the framework's RESET port
    input  logic pll_locked,
    input  logic osd_reset,    // status[0]
    input  logic user_button,  // buttons[1]
    input  logic board_hold,   // the loader: download running, no valid image, or an unknown board id
    input  logic frame_start,  // the raster's frame start strobe: the only clock the board reset may release on
    output logic rst_plat,     // loader, SDRAM controller, video timing, recorder
    output logic rst_board,    // the board
    output logic [3:0] st_out  // read-only state {sync, rst_board}; a reset chain is never loaded
);
    logic       arst;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) logic [2:0] sync;   // kept as a synchroniser (no retiming)

    assign arst = reset_in || !pll_locked;
    assign rst_plat = sync[2];
    assign st_out = {sync, rst_board};

    // Platform reset synchroniser: set at once by arst, released three clocks after it ends.
    always_ff @(posedge clk or posedge arst) begin
        if (arst) sync <= 3'b111;
        else sync <= {sync[1:0], 1'b0};
    end

    // Board reset: one register, set at once by any source, released at the first frame start with none left.
    always_ff @(posedge clk) begin
        if (rst_plat || osd_reset || user_button || board_hold) rst_board <= 1'b1;
        else if (frame_start) rst_board <= 1'b0;
    end
endmodule

`default_nettype wire
