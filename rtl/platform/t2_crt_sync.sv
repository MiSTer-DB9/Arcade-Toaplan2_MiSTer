// SPDX-License-Identifier: GPL-3.0-or-later
// Output-only sync positioning on the GP raster (g 0 at the HSYNC fall).
`default_nettype none

module t2_crt_sync (
    input  logic       clk,
    input  logic       rst,
    input  logic       pix_ce,
    input  logic [9:0] g,           // the raster's GP clock, 0 at the HSYNC fall, held in the stub
    input  logic [8:0] line,
    input  logic       stub,        // inside the long frame's 68-clock stub
    input  logic       phs,         // the board's syncs at the pixel rate, positive
    input  logic       pvs,
    input  logic       dv,          // Direct Video: reserve a blank DE line below the picture
    input  logic       long_frame,  // the long frame: VSYNC two lines after the long one (csync), never up
    input  logic       en,          // the offsets apply (the framebuffer not in use)
    input  logic       dbl,         // any line doubling on
    input  logic [4:0] h_code,      // 0-14 later by 0-14 pixels, 15-28 earlier by 14-1
    input  logic [4:0] v_code,      // 0-14 later by 0-14 lines, 15 earlier by 2, 16 earlier by 1
    output logic       hs,
    output logic       vs,
    output logic       vmode        // toggles on a new frame timing or DV, or a new position on DV
);
    localparam logic signed [11:0] LINE_G = 12'sd864;
    localparam logic [5:0]         HS_PIXELS = 6'd33;
    localparam logic [8:0]         VS_L0  = 9'd242;

    function automatic logic signed [5:0] h_off(input logic [4:0] c);
        if (c <= 5'd14) return $signed({1'b0, c});
        if (c <= 5'd28) return $signed({1'b0, c}) - 6'sd29;
        return 6'sd0;
    endfunction
    function automatic logic signed [5:0] v_off(input logic [4:0] c);
        if (c <= 5'd14) return $signed({1'b0, c});
        if (c == 5'd15) return -6'sd2;
        if (c == 5'd16) return -6'sd1;
        return 6'sd0;
    endfunction

    // Undoubled DV has fourteen spare lines; keep one at each edge.
    logic signed [5:0] h_sh, v_eff;
    logic signed [5:0] h_n, v_r, v_n, v_target;
    logic              late_n, early_h, guard_n;
    assign h_n = en ? h_off(h_code) : 6'sd0;
    assign v_r = en ? v_off(v_code) : 6'sd0;
    assign late_n = dv || long_frame;
    assign early_h = long_frame && h_n < 6'sd0;
    assign guard_n = (dv && !dbl) || early_h;
    always_comb begin
        if (late_n && v_r < 6'sd0) v_target = 6'sd0;
        else if (dbl && v_r == -6'sd2) v_target = -6'sd1;
        else if (dv && !dbl && v_r > 6'sd12) v_target = 6'sd12;
        else if (dv && dbl && early_h && v_r == 6'sd14) v_target = 6'sd13;
        else v_target = v_r;

        // Limit each earlier VS step to the new bottom margin while DV relearns the frame length.
        if (dv && v_target < (v_eff >>> 1)) v_n = v_eff >>> 1;
        else v_n = v_target;
    end

    // the frame's settings and timing, taken mid-line at L 220 (outside every pulse either way)
    logic              late, guard_line, dv_q, lf_q, vm;
    always_ff @(posedge clk) begin
        if (rst) begin
            {h_sh, v_eff} <= '0;
            {late, guard_line, dv_q, lf_q, vm} <= '0;
        end else if (pix_ce && line == 9'd220 && g[9:1] == 9'd200) begin
            h_sh <= h_n;
            v_eff <= v_n;
            late <= late_n;
            guard_line <= guard_n;
            {dv_q, lf_q} <= {dv, long_frame};
            if ({dv, long_frame} != {dv_q, lf_q} ||
                (dv && {h_n, v_n, guard_n} != {h_sh, v_eff, guard_line})) vm <= !vm;
        end
    end
    assign vmode = vm;

    // the position in the moved line: u its pixel clock from the moved HSYNC fall, lp its line
    logic signed [11:0] h2, s;
    logic signed [10:0] lp;
    logic [9:0]         u;
    assign h2 = 12'(h_sh) <<< 1;
    always_comb begin
        s = $signed({2'b00, g}) - h2;
        if (s < 12'sd0) begin
            u  = 10'(s + LINE_G);
            lp = $signed({2'b00, line}) - 11'sd1;
        end else if (s >= LINE_G) begin
            u  = 10'(s - LINE_G);
            lp = $signed({2'b00, line}) + 11'sd1;
        end else begin
            u  = s[9:0];
            lp = $signed({2'b00, line});
        end
    end

    // An early HS in a long frame already requires the same extra line as undoubled DV.
    logic signed [10:0] vs0, vs1;
    assign vs0 = $signed({2'b00, VS_L0}) + $signed(11'(late)) + $signed(11'(guard_line)) + 11'(v_eff);
    assign vs1 = vs0 + 11'sd4;

    // Count pixels, not g, since the 68-clock stub can begin in the middle of a moved pulse.
    logic [5:0] hs_left;
    logic hs_s, vs_s;
    always_ff @(posedge clk) begin
        if (rst) begin
            hs_left <= '0;
            hs_s <= 1'b0;
            vs_s <= 1'b0;
        end else if (pix_ce) begin
            if (!stub && u[9:1] == 9'd0) begin
                hs_left <= HS_PIXELS - 6'd1;
                hs_s <= 1'b1;
                vs_s <= lp >= vs0 && lp < vs1;
            end else begin
                hs_s <= hs_left != 0;
                if (hs_left != 0) hs_left <= hs_left - 6'd1;
            end
        end
    end

    assign hs = h_sh == 6'sd0 ? phs : hs_s;
    assign vs = h_sh == 6'sd0 && v_eff == 6'sd0 && !late ? pvs : vs_s;
endmodule

`default_nettype wire
