// SPDX-License-Identifier: GPL-3.0-or-later
// Ghox's joystick option: on the spinner set at Joystick, each player's Left / Right as spinner words at MAME's dial rate.
`default_nettype none

module t2_ghox_joy #(
    parameter int QSTEP = 15                // dial quarter counts per held frame
) (
    input  logic        clk,
    input  logic        rst,                // platform reset
    input  logic        spin_set,           // the spinner set: board 4, not the joystick variant
    input  logic        joy_mode,           // OSD "Ghox control": 0 Spinner, 1 Joystick
    input  logic        fo_gj,              // force-off: the pads' spinners pass straight through
    input  logic        hold,               // the board halt's hold: no count, every word kept
    input  logic        vblank,             // the raster's vertical blank; its rise is the frame strobe
    input  logic [1:0]  lr1,                // player 1 {left, right}, J order
    input  logic [1:0]  lr2,                // player 2 {left, right}
    input  logic [8:0]  pad1,               // the pads' spinners {toggle per update, signed delta}
    input  logic [8:0]  pad2,
    output logic [8:0]  spin1,              // players 1 and 2's spinners for t2_board
    output logic [8:0]  spin2,
    input  logic        st_load,            // load the state words while the board is held
    input  logic [63:0] st_in,
    output logic [63:0] st_out              // {player 2, player 1}, each {toggle, delta, position}
);
    localparam int QW = 23;                         // MAME's s32 accumulator in quarter counts (512 to one)
    localparam logic [7:0] STEP_R = 8'(QSTEP);      // a held Right's step
    localparam logic [7:0] STEP_L = 8'(-QSTEP);     // a held Left's step

    logic               vb_q;               // (a) the vertical blank on the last clock
    logic               use_q;              // (a) the spinner set at Joystick, kept through a halt
    logic               set_q;              // (a) the spinner set, kept through a halt: its words come from w
    logic [1:0]         ptog;               // (a) each pad's toggle on the last clock
    logic [1:0][QW-1:0] q;                  // (a) each player's dial position in quarter counts
    logic [1:0][8:0]    w;                  // (a) each player's last spinner word

    logic               act, own, strobe;
    logic [1:0][1:0]    lr;
    logic [1:0][8:0]    pad;
    logic [1:0]         stepping;
    logic [1:0][QW-1:0] q_n;
    logic [1:0][7:0]    dlt;
    logic [7:0]         stp, base;          // the loop's step and floor difference
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0]         sum;                // the loop's low-bit sum; bits 1-0 unread
    /* verilator lint_on UNUSEDSIGNAL */
    logic               c0, c1;             // the loop's rounding carries before and after the step

    assign act    = use_q && !fo_gj;
    assign own    = set_q && !fo_gj;            // w's toggle is the board's in both modes: a switch counts nothing
    assign strobe = vblank && !vb_q;
    assign lr     = {lr2, lr1};
    assign pad    = {pad2, pad1};

    // per player: the next position and the change of the position rounded half away from zero
    always_comb begin
        stp      = 8'd0;
        sum      = 8'd0;
        base     = 8'd0;
        c0       = 1'b0;
        c1       = 1'b0;
        q_n      = q;
        dlt      = '0;
        stepping = '0;
        for (int i = 0; i < 2; i++) begin
            stp         = lr[i][0] ? STEP_R : STEP_L;
            q_n[i]      = q[i] + {{(QW-8){stp[7]}}, stp};
            sum         = {6'd0, q[i][1:0]} + stp;
            base        = {sum[7], sum[7], sum[7:2]};
            c0          = q[i][QW-1] ? &q[i][1:0] : q[i][1];
            c1          = q_n[i][QW-1] ? &q_n[i][1:0] : q_n[i][1];
            dlt[i]      = base + {7'd0, c1} - {7'd0, c0};
            stepping[i] = strobe && (lr[i][0] ^ lr[i][1]);
        end
    end

    // the strobe's edge register samples on every clock, held or not
    always_ff @(posedge clk) begin
        if (rst) vb_q <= 1'b1;
        else vb_q <= vblank;
    end

    // the option on the spinner set, frozen while the board is held
    always_ff @(posedge clk) begin
        if (rst) begin use_q <= 1'b0; set_q <= 1'b0; end
        else if (!hold) begin use_q <= spin_set && joy_mode; set_q <= spin_set; end
    end

    // the pads' toggles on every clock: a change while held is dropped, as the board's own resync drops it
    always_ff @(posedge clk) ptog <= {pad2[8], pad1[8]};

    // each player's position and word: a load, a step at the strobe, or the pad's change re-toggled at Spinner
    always_ff @(posedge clk) begin
        if (rst) begin
            q <= '0;
            w <= '0;
        end else if (st_load) begin
            q <= {st_in[54:32], st_in[22:0]};
            w <= {st_in[63:55], st_in[31:23]};
        end else if (!hold) begin
            for (int i = 0; i < 2; i++) begin
                if (!act) begin
                    if (pad[i][8] != ptog[i]) w[i] <= {~w[i][8], pad[i][7:0]};
                end else if (stepping[i]) begin
                    q[i] <= q_n[i];
                    w[i] <= {~w[i][8], dlt[i]};
                end
            end
        end
    end

    assign spin1  = own ? w[0] : pad1;
    assign spin2  = own ? w[1] : pad2;
    assign st_out = {w[1], q[1], w[0], q[0]};
endmodule

`default_nettype wire
