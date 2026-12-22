// SPDX-License-Identifier: GPL-3.0-or-later
// Phase 1 test pattern on the 320 x 240 window: border, 16-pixel grid, colour bars, frame counter, controllers.
`default_nettype none

module t2_pattern (
    input  logic        clk,
    input  logic        reset,        // board reset: black picture, frame count cleared
    input  logic        pix_ce,
    input  logic        frame_start,
    input  logic [8:0]  px,           // stage 0 from t2_raster, valid on pix_ce
    input  logic [7:0]  py,
    input  logic        pde,
    input  logic        phs,
    input  logic        pvs,
    input  logic        phblank,
    input  logic        pvblank,
    input  logic [9:0]  joy0,         // right, left, down, up, then the J1 buttons
    input  logic [9:0]  joy1,
    input  logic [9:0]  joy2,
    input  logic [9:0]  joy3,
    input  logic        st_load,      // load the state word while the enables are held low
    input  logic [44:0] st_in,        // {frame_count, rgb, de, hs, vs, hblank, vblank}, as st_out
    output logic [44:0] st_out,
    output logic [23:0] rgb,          // stage 1, registered on pix_ce with its timing
    output logic        de,
    output logic        hs,
    output logic        vs,
    output logic        hblank,
    output logic        vblank,
    output logic [15:0] frame_count
);
    localparam logic [23:0] BLACK = 24'h000000;
    localparam logic [23:0] WHITE = 24'hFFFFFF;
    localparam logic [23:0] BACK  = 24'h202020;
    localparam logic [23:0] GRID  = 24'h606060;
    localparam logic [23:0] OFF   = 24'h404040;
    localparam logic [23:0] LIT   = 24'h00FF00;

    logic [23:0] colour;
    logic [2:0]  bar;
    logic [7:0]  level;
    logic [3:0]  block;
    logic [9:0]  joy;
    logic        inner;

    assign st_out = {frame_count, rgb, de, hs, vs, hblank, vblank};

    // Frame counter for the binary blocks.
    always_ff @(posedge clk) begin
        if (reset) frame_count <= 16'd0;
        else if (st_load) frame_count <= st_in[44:29];
        else if (frame_start) frame_count <= frame_count + 16'd1;
    end

    // Pattern colour for the stage-0 position.
    always_comb begin
        colour = BACK;
        bar = 3'(px[8:5] - 4'd1);
        level = py[5] ? 8'h80 : 8'hFF;
        block = 4'(px[8:4] - 5'd2);
        inner = px[3:0] != 4'd0 && py[3:0] != 4'd0;
        case (py[7:4])
            4'd9:    joy = joy0;
            4'd10:   joy = joy1;
            4'd11:   joy = joy2;
            default: joy = joy3;
        endcase
        if (px[3:0] == 4'd0 || py[3:0] == 4'd0) colour = GRID;
        if (py >= 8'd32 && py < 8'd96 && px >= 9'd32 && px < 9'd288)
            colour = {bar[1] ? 8'd0 : level, bar[2] ? 8'd0 : level, bar[0] ? 8'd0 : level};
        if (py >= 8'd112 && py < 8'd128 && px >= 9'd32 && px < 9'd288 && inner)
            colour = frame_count[4'd15 - block] ? WHITE : OFF;
        if (py >= 8'd144 && py < 8'd208 && px >= 9'd32 && px < 9'd192 && inner)
            colour = joy[block] ? LIT : OFF;
        if (px == 9'd0 || px == 9'd319 || py == 8'd0 || py == 8'd239) colour = WHITE;
        if (!pde || reset) colour = BLACK;
    end

    // Stage 1: the colour and its timing leave together on the same pix_ce.
    always_ff @(posedge clk) begin
        if (st_load) begin
            {rgb, de, hs, vs, hblank, vblank} <= st_in[28:0];
        end else if (pix_ce) begin
            rgb <= colour;
            de <= pde;
            hs <= phs;
            vs <= pvs;
            hblank <= phblank;
            vblank <= pvblank;
        end
    end
endmodule

`default_nettype wire
