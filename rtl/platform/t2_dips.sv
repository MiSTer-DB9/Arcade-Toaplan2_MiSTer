// SPDX-License-Identifier: GPL-3.0-or-later
// DIP switch word from MRA index 254, written without any reset of the board.
`default_nettype none

module t2_dips (
    input  logic        clk,
    input  logic        reset,      // platform reset
    input  logic        download,
    input  logic        wr,
    input  logic [15:0] index,
    input  logic [26:0] address,
    input  logic [7:0]  data,
    input  logic        st_load,    // load the state word while the board is held
    input  logic [31:0] st_in,
    output logic [31:0] st_out,
    output logic [31:0] dsw         // index 254 bytes 0 to 3, byte 0 in bits 7:0
);
    assign st_out = dsw;

    // DIP bytes as they arrive on index 254; other indexes never reach them.
    always_ff @(posedge clk) begin
        if (reset) dsw <= 32'd0;
        else if (st_load) dsw <= st_in;
        else if (download && wr && index == 16'd254 && address[26:2] == 25'd0) dsw[{address[1:0], 3'b000} +: 8] <= data;
    end
endmodule

`default_nettype wire
