// SPDX-License-Identifier: GPL-3.0-or-later
// The sound CPU's program ROM: one M10K memory written by the ROM download and read by the CPU a clock after its address.
`default_nettype none

module t2_snd_rom #(
    parameter int AW = 15                       // address bits: 32 KB (TP-025's Z80 program)
) (
    input  logic          clk,
    // the loader's sound-program bytes: one write a clock, only while the board is held in reset
    input  logic          we,
    input  logic [AW-1:0] wa,
    input  logic [7:0]    wd,
    // the CPU's read: the byte at ra on the next clock
    input  logic [AW-1:0] ra,
    output logic [7:0]    q
);
    // one port: the loader's address while it writes, else the CPU's
    logic [AW-1:0] a;
    assign a = we ? wa : ra;

    // the ROM: 2^AW x 8, single port, registered read; on a write clock it reads the old byte, which nothing takes
    (* ramstyle = "M10K" *) logic [7:0] mem [0:(1 << AW) - 1];
    always_ff @(posedge clk) begin
        if (we) mem[a] <= wd;
        q <= mem[a];
    end
endmodule

`default_nettype wire
