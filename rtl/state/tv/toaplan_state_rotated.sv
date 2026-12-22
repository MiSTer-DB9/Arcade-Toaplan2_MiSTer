// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_state_rotated.sv lines 1-27, TheJesusFish, GPL-3.0-or-later.
// Unmodified.
// SPDX-License-Identifier: GPL-3.0-or-later
// A fresh native frame is not visible until screen_rotate publishes its bank.
module toaplan_state_rotated (
    input  logic clk, rst, restore_blank, video_vs,
    input  logic video_write, video_drained, video_overflow,
    input  logic [1:0] writer_bank, display_bank,
    output logic blank
);
    logic [2:0] fresh;
    logic last_vs, saw_pixels;
    logic [1:0] completed_bank;
    wire end_frame = video_vs && !last_vs;
    assign blank = restore_blank || (display_bank<3 && !fresh[display_bank]);

    always_ff @(posedge clk) begin
        last_vs <= video_vs;
        if (rst || restore_blank || end_frame) saw_pixels <= 0;
        else if (video_write) begin
            saw_pixels <= 1;
            completed_bank <= writer_bank;
        end
        if (rst) fresh <= '1;
        else if (restore_blank) fresh <= '0;
        else if (end_frame && saw_pixels && video_drained && !video_overflow && completed_bank<3)
            fresh[completed_bank] <= 1;
    end
endmodule
