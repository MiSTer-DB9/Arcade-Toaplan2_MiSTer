// SPDX-License-Identifier: GPL-3.0-or-later
// Every clock enable of the core from the 81 MHz system clock.
`default_nettype none

module t2_clocken #(
    parameter int OKI33_TAP = 4      // TP-033's M6295 clock: 16 MHz divided by 4, 8 or 16 (t2_board_pkg::OKI33.tap)
) (
    input  logic        clk,
    input  logic        reset,
    input  logic        hold,        // freeze every divider and accumulator, enables low
    input  logic        acc_freeze,  // the board halt (boards 0-1): the CPU and sound dividers frozen, the GP chain runs
    input  logic [2:0]  ce_mask,     // the board halt (boards 2-4): {mcu_ce, fm_ce, oki_ce} low, dividers running
    input  logic        st_load,     // load the state word while hold (all) or acc_freeze (all but the GP chain) is high
    input  logic [31:0] st_in,
    output logic [31:0] st_out,      // state word, 28 bits padded to one 32-bit save-state word
    output logic        gp_ce,       // 13.5 MHz GP9001 clock
    output logic        pix_ce,      // 6.75 MHz pixel, on every second gp_ce
    output logic        fm_ce,       // 3.375 MHz FM chips and Z80, on every second pix_ce
    output logic        fm_svc,      // fm_ce without the halt's mask: the YM2151's service phiM during a load
    output logic        c10_phi1,    // 10 MHz 68000 phases
    output logic        c10_phi2,
    output logic        c16_phi1,    // 16 MHz 68000 phases
    output logic        c16_phi2,
    output logic        c10_next,    // a 10 MHz phase next clock
    output logic        c16_next,    // a 16 MHz phase next clock
    output logic        mcu_ce,      // 5 MHz HD647180, every second 10 MHz cycle
    output logic        oki_ce,      // 4 MHz M6295, every fourth 16 MHz cycle
    output logic        oki33_ce     // TP-033 M6295 clock, every OKI33_TAP-th 16 MHz cycle
);
    // QA (8 MHz) is above the M6295's 1-5 MHz; the 74F163's other outputs are 4, 8 and 16
    // a bad tap instantiates a module that does not exist: Quartus 17.0 and Verilator both stop
    generate if (OKI33_TAP == 2) begin : g_tap_qa
        t2_clocken_OKI33_TAP_2_is_above_the_M6295_range u_refuse ();
    end else if (OKI33_TAP != 4 && OKI33_TAP != 8 && OKI33_TAP != 16) begin : g_tap_bad
        t2_clocken_OKI33_TAP_must_be_4_8_or_16 u_refuse ();
    end endgenerate
    localparam logic [1:0] OKI33_HI = (OKI33_TAP == 16) ? 2'd3 : (OKI33_TAP == 8) ? 2'd1 : 2'd0;

    logic [2:0] div6;
    logic       gp_half, pix_half;
    logic [6:0] acc10, acc16;
    logic       ph10, ph16;            // 0: next 10 / 16 MHz phase is phi1, 1: phi2
    logic       mcu_half;
    logic [1:0] oki_div, oki33_div;
    logic [1:0] oki33_hi;              // TP-033's divider above its low two bits (taps 8 and 16)
    logic [7:0] sum10, sum16;
    logic       hit10, hit16, gp_next;
    logic       hold_acc;              // the CPU and sound dividers stand

    assign sum10   = {1'b0, acc10} + 8'd20;
    assign sum16   = {1'b0, acc16} + 8'd32;
    assign hit10   = sum10 >= 8'd81;
    assign hit16   = sum16 >= 8'd81;
    assign gp_next = div6 == 3'd5;
    assign hold_acc = hold || acc_freeze;
    assign c10_next = !reset && !hold_acc && hit10;
    assign c16_next = !reset && !hold_acc && hit16;
    assign st_out  = {4'd0, oki33_hi, oki33_div, oki_div, mcu_half, ph16, acc16, ph10, acc10, pix_half, gp_half, div6};

    // Divider chain for the GP, pixel and FM enables.
    always_ff @(posedge clk) begin
        if (reset) begin
            div6 <= 3'd0;
            gp_half <= 1'b0;
            pix_half <= 1'b0;
        end else if (st_load && hold) begin
            {pix_half, gp_half, div6} <= st_in[4:0];
        end else if (!hold) begin
            div6 <= gp_next ? 3'd0 : div6 + 3'd1;
            if (gp_next) gp_half <= ~gp_half;
            if (gp_next && !gp_half) pix_half <= ~pix_half;
        end
    end

    // GP, pixel and FM enables, registered.
    always_ff @(posedge clk) begin
        if (reset || hold) begin
            gp_ce <= 1'b0;
            pix_ce <= 1'b0;
            fm_ce <= 1'b0;
            fm_svc <= 1'b0;
        end else begin
            gp_ce <= gp_next;
            pix_ce <= gp_next && !gp_half;
            fm_ce <= gp_next && !gp_half && !pix_half && !ce_mask[1];
            fm_svc <= gp_next && !gp_half && !pix_half;
        end
    end

    // 10 MHz phase accumulator: +20 per clock, mod 81.
    always_ff @(posedge clk) begin
        if (reset) begin
            acc10 <= 7'd0;
            ph10 <= 1'b0;
        end else if (st_load) begin
            {ph10, acc10} <= st_in[12:5];
        end else if (!hold_acc) begin
            acc10 <= hit10 ? 7'(sum10 - 8'd81) : sum10[6:0];
            if (hit10) ph10 <= ~ph10;
        end
    end

    // 16 MHz phase accumulator: +32 per clock, mod 81.
    always_ff @(posedge clk) begin
        if (reset) begin
            acc16 <= 7'd0;
            ph16 <= 1'b0;
        end else if (st_load) begin
            {ph16, acc16} <= st_in[20:13];
        end else if (!hold_acc) begin
            acc16 <= hit16 ? 7'(sum16 - 8'd81) : sum16[6:0];
            if (hit16) ph16 <= ~ph16;
        end
    end

    // MCU divider: every second 10 MHz phi2.
    always_ff @(posedge clk) begin
        if (reset) begin
            mcu_half <= 1'b0;
        end else if (st_load) begin
            mcu_half <= st_in[21];
        end else if (!hold_acc) begin
            if (hit10 && ph10) mcu_half <= ~mcu_half;
        end
    end

    // M6295 divider: 16 MHz phi2 count, mod 4.
    always_ff @(posedge clk) begin
        if (reset) begin
            oki_div <= 2'd0;
        end else if (st_load) begin
            oki_div <= st_in[23:22];
        end else if (!hold_acc) begin
            if (hit16 && ph16) oki_div <= oki_div + 2'd1;
        end
    end

    // TP-033 M6295 divider, low two bits: 16 MHz phi2 count, mod 4.
    always_ff @(posedge clk) begin
        if (reset) begin
            oki33_div <= 2'd0;
        end else if (st_load) begin
            oki33_div <= st_in[25:24];
        end else if (!hold_acc) begin
            if (hit16 && ph16) oki33_div <= oki33_div + 2'd1;
        end
    end

    // TP-033 M6295 divider, bits above the low two: steps when they wrap, masked to the tap.
    always_ff @(posedge clk) begin
        if (reset) begin
            oki33_hi <= 2'd0;
        end else if (st_load) begin
            oki33_hi <= st_in[27:26] & OKI33_HI;
        end else if (!hold_acc) begin
            if (hit16 && ph16 && oki33_div == 2'd3) oki33_hi <= (oki33_hi + 2'd1) & OKI33_HI;
        end
    end

    // CPU, MCU and M6295 enables, registered.
    always_ff @(posedge clk) begin
        if (reset || hold_acc) begin
            c10_phi1 <= 1'b0;
            c10_phi2 <= 1'b0;
            c16_phi1 <= 1'b0;
            c16_phi2 <= 1'b0;
            mcu_ce <= 1'b0;
            oki_ce <= 1'b0;
            oki33_ce <= 1'b0;
        end else begin
            c10_phi1 <= hit10 && !ph10;
            c10_phi2 <= hit10 && ph10;
            c16_phi1 <= hit16 && !ph16;
            c16_phi2 <= hit16 && ph16;
            mcu_ce <= hit10 && ph10 && mcu_half && !ce_mask[2];
            oki_ce <= hit16 && ph16 && oki_div == 2'd3 && !ce_mask[0];
            oki33_ce <= hit16 && ph16 && oki33_div == 2'd3 && oki33_hi == OKI33_HI && !ce_mask[0];
        end
    end
endmodule

`default_nettype wire
