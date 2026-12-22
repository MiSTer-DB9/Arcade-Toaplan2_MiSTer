// SPDX-License-Identifier: GPL-3.0-or-later
// GP9001 raster: 864 GP clocks x 263 lines, the 0x4200 stub, interrupt, status bit, board syncs and pixel timing.
`default_nettype none

module t2_raster (
    input  logic        clk,
    input  logic        reset,
    input  logic        gp_ce,
    input  logic        pix_ce,
    input  logic        frame_long,  // register 0x0E bit 9: 68 extra GP clocks at the start of VSYNC
    input  logic        irq_ack,     // interrupt acknowledge pulse
    input  logic        vint_clear,  // board reset: clears the interrupt latch
    input  logic        vint_hold,   // the board halt: no new interrupt (the raster runs on)
    input  logic        vint_load,   // a save state's load: the interrupt latch alone, the raster running
    input  logic        vint_in,
    input  logic        st_load,     // load the state word; only while the enables are held low
    input  logic [49:0] st_in,       // {vint, stub, stub count, pixel stage, line, gp clock}, as st_out
    output logic [49:0] st_out,
    output logic [9:0]  g,           // GP clock in the line, 0 at the HSYNC fall (held at 0 in the stub)
    output logic [8:0]  line,        // GP line, 0 the first active line
    output logic        stub,        // inside the 68-clock stub before L 242
    output logic [6:0]  stub_cnt,    // the clock count inside the stub (0 outside it)
    output logic        hs_n,        // board HSYNC, GP-clock resolution
    output logic        vs_n,        // board VSYNC
    output logic        fblank_n,    // board active-display window
    output logic        status0,     // status bit 0: vertical blank
    output logic        vint,        // vertical interrupt, held until acknowledged
    output logic        frame_start, // one clock at the start of the frame (line 0, g 0)
    output logic [8:0]  px,          // pixel-rate outputs, updated on pix_ce
    output logic [7:0]  py,
    output logic        pde,
    output logic        phs,         // positive syncs for the framework (no HSYNC pulse in the stub)
    output logic        pvs,
    output logic        phblank,
    output logic        pvblank
);
    localparam logic [9:0] LINE_G   = 10'd864;
    localparam logic [9:0] HS_END   = 10'd65;
    localparam logic [9:0] ACT_G0   = 10'd172;
    localparam logic [9:0] ACT_G1   = 10'd812;
    localparam logic [9:0] VB_G     = 10'd65;
    localparam logic [8:0] LINES    = 9'd263;
    localparam logic [8:0] ACT_L    = 9'd240;
    localparam logic [8:0] VS_L0    = 9'd242;
    localparam logic [8:0] VS_L1    = 9'd246;
    localparam logic [6:0] STUB_LEN = 7'd68;

    logic [6:0] sc;
    logic [9:0] g_nx;
    logic [8:0] l_nx;
    logic [6:0] sc_nx;
    logic       stub_nx;

    assign st_out = {vint, stub, sc, pvblank, phblank, pvs, phs, pde, py, px, line, g};
    assign stub_cnt = sc;

    // Next raster position.
    always_comb begin
        g_nx = g + 10'd1;
        l_nx = line;
        sc_nx = sc;
        stub_nx = stub;
        if (stub) begin
            g_nx = g;
            sc_nx = sc + 7'd1;
            if (sc == STUB_LEN - 7'd1) begin
                sc_nx = 7'd0;
                stub_nx = 1'b0;
            end
        end else if (g == LINE_G - 10'd1) begin
            g_nx = 10'd0;
            l_nx = (line == LINES - 9'd1) ? 9'd0 : line + 9'd1;
            if (line == VS_L0 - 9'd1 && frame_long) stub_nx = 1'b1;
        end
        if (st_load) begin
            g_nx = st_in[9:0];
            l_nx = st_in[18:10];
            sc_nx = st_in[47:41];
            stub_nx = st_in[48];
        end
    end

    // Raster counters.
    always_ff @(posedge clk) begin
        if (reset) begin
            g <= 10'd0;
            line <= 9'd0;
            sc <= 7'd0;
            stub <= 1'b0;
        end else if (gp_ce || st_load) begin
            g <= g_nx;
            line <= l_nx;
            sc <= sc_nx;
            stub <= stub_nx;
        end
    end

    // Board signals for the position the counters hold.
    always_ff @(posedge clk) begin
        if (reset) begin
            hs_n <= 1'b0;
            vs_n <= 1'b1;
            fblank_n <= 1'b0;
        end else if (gp_ce || st_load) begin
            hs_n <= !((stub_nx ? {3'd0, sc_nx} : g_nx) < HS_END);
            vs_n <= !(!stub_nx && l_nx >= VS_L0 && l_nx < VS_L1);
            fblank_n <= (l_nx < ACT_L) && (g_nx >= ACT_G0) && (g_nx < ACT_G1);
        end
    end

    // Status bit 0: from g 65 of L 240 to g 65 of L 0.
    always_ff @(posedge clk) begin
        if (reset) status0 <= 1'b1;
        else if (gp_ce || st_load)
            status0 <= (l_nx > ACT_L) || (l_nx == ACT_L && g_nx >= VB_G) || (l_nx == 9'd0 && g_nx < VB_G);
    end

    // Interrupt latch: set at g 65 of L 240, cleared by the acknowledge; a set wins.
    always_ff @(posedge clk) begin
        if (reset || vint_clear) vint <= 1'b0;
        else if (st_load) vint <= st_in[49];
        else if (vint_load) vint <= vint_in;
        else if (gp_ce && !vint_hold && l_nx == ACT_L && g_nx == VB_G) vint <= 1'b1;
        else if (irq_ack) vint <= 1'b0;
    end

    // Frame start strobe.
    always_ff @(posedge clk) begin
        if (reset) frame_start <= 1'b0;
        else frame_start <= gp_ce && g == LINE_G - 10'd1 && line == LINES - 9'd1;
    end

    // Pixel-rate timing, sampled on pix_ce (even GP clocks).
    always_ff @(posedge clk) begin
        if (reset) begin
            px <= 9'd0;
            py <= 8'd0;
            pde <= 1'b0;
            phs <= 1'b0;
            pvs <= 1'b0;
            phblank <= 1'b1;
            pvblank <= 1'b0;
        end else if (st_load) begin
            {pvblank, phblank, pvs, phs, pde, py, px} <= st_in[40:19];
        end else if (pix_ce) begin
            px <= 9'((g - ACT_G0) >> 1);
            py <= line[7:0];
            pde <= fblank_n;
            phs <= !hs_n && !stub;   // the stub's pulse not output: sys_top's sync_fix would invert the next line
            pvs <= !vs_n;
            phblank <= !(g >= ACT_G0 && g < ACT_G1);
            pvblank <= !(line < ACT_L);
        end
    end
endmodule

`default_nettype wire
