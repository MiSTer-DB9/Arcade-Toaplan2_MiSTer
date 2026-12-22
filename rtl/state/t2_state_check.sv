// SPDX-License-Identifier: GPL-3.0-or-later
// A load's verify pass (S2): the slot's image CRC, board class, frame class, hold positions and, on the boards whose
// dividers run through a halt, their phase against the raster, each checked before any word is written.
`default_nettype none

module t2_state_check
    import t2_state_pkg::*;
(
    input  logic        clk,
    input  logic        rst,
    input  logic        dual,               // a board with a sound CPU: its dividers run through the halt
    input  logic [31:0] ld_crc,             // the loaded image's CRC
    input  logic [31:0] acc_fs,             // t2_clocken's word at the last frame start (dual boards)
    // the file's verify-pass tap: payload word index and its 64-bit word
    input  logic        chk_valid,
    input  logic [18:0] chk_index,
    input  logic [63:0] chk_word,
    output logic        chk_refuse,
    output logic [7:0]  chk_code
);
    // the payload's first words: 0 = halt words {1, 0}, 1 = halt words {3, 2}, 2 = {repay, clocken}
    always_ff @(posedge clk) begin
        if (rst) begin
            chk_refuse <= 1'b0;
            chk_code <= 8'd0;
        end else if (chk_valid) begin
            case (chk_index)
                19'd0: begin
                    chk_refuse <= 1'b0;
                    chk_code <= 8'd0;
                    if (chk_word[31:0] != ld_crc) begin
                        chk_refuse <= 1'b1;
                        chk_code <= INFO_OTHER_GAME;
                    end else if (chk_word[63] != dual || (dual && chk_word[62]) || !pos_ok(chk_word[53:32])) begin
                        chk_refuse <= 1'b1;
                        chk_code <= INFO_POSITION;
                    end
                end
                19'd1: if (!chk_refuse && (!pos_ok(chk_word[21:0]) || !pos_ok(chk_word[53:32]))) begin
                    chk_refuse <= 1'b1;
                    chk_code <= INFO_POSITION;
                end
                19'd2: if (!chk_refuse && dual && chk_word[31:0] != acc_fs) begin
                    chk_refuse <= 1'b1;
                    chk_code <= INFO_POSITION;
                end
                default: ;
            endcase
        end
    end
endmodule

`default_nettype wire
