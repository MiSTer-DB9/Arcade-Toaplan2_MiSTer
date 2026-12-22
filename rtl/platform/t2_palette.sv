// SPDX-License-Identifier: GPL-3.0-or-later
// TP-023 palette: the RAM with the CPU's port and the pixel's own read port, and the colour latches with the ladder levels.
// No CPU access reaches the picture (RGB-04 not shown: real Truxton II PCB footage has no sparkle, 2026-12-12).
`default_nettype none

module t2_palette (
    input  logic        clk,
    input  logic        rst_plat,    // platform reset: the pixel-rate controls, so the syncs run through a board reset
    input  logic        reset,       // board reset: clears the colour outputs, not the RAM
    input  logic        pix_ce,
    input  logic [10:0] pix_index,   // GP9001 pixel index, registered the clock after pix_ce
    input  logic [10:0] tx_index,    // text layer index for the same pixel; bit 10 set when opaque, 0 transparent
    input  logic        pde,         // pixel-rate display enable (FBLANKZ), registered on pix_ce
    input  logic        phs,         // pixel-rate syncs, positive
    input  logic        pvs,
    input  logic        phblank,     // pixel-rate blanks, registered with pde
    input  logic        pvblank,
    input  logic        cpu_sel,     // SEL-LTABLE for the whole bus cycle
    input  logic        cpu_rw,      // 1 read, 0 write
    input  logic        cpu_lds,
    input  logic [10:0] cpu_addr,
    input  logic [15:0] cpu_wdata,
    output logic [15:0] cpu_rdata,
    input  logic        st_en,       // state access owns the RAM, only while the enables are held
    input  logic        st_we,
    input  logic [10:0] st_addr,
    input  logic [15:0] st_wdata,
    output logic [15:0] st_rdata,
    output logic [7:0]  r,
    output logic [7:0]  g,
    output logic [7:0]  b,
    output logic        de,
    output logic        hs,
    output logic        vs,
    output logic        hblank,      // blanks delayed with de, so de = not (hblank or vblank)
    output logic        vblank
);
    // Ladder level of one 5-bit gun, 4.7K for bit 0 to 220 ohm for bit 4.
    function automatic logic [7:0] level(input logic [4:0] v);
        case (v)
            5'd0:  return 8'd0;    5'd1:  return 8'd7;    5'd2:  return 8'd14;   5'd3:  return 8'd20;
            5'd4:  return 8'd31;   5'd5:  return 8'd37;   5'd6:  return 8'd44;   5'd7:  return 8'd51;
            5'd8:  return 8'd65;   5'd9:  return 8'd72;   5'd10: return 8'd79;   5'd11: return 8'd85;
            5'd12: return 8'd96;   5'd13: return 8'd102;  5'd14: return 8'd110;  5'd15: return 8'd116;
            5'd16: return 8'd139;  5'd17: return 8'd145;  5'd18: return 8'd153;  5'd19: return 8'd159;
            5'd20: return 8'd170;  5'd21: return 8'd176;  5'd22: return 8'd183;  5'd23: return 8'd190;
            5'd24: return 8'd204;  5'd25: return 8'd211;  5'd26: return 8'd218;  5'd27: return 8'd224;
            5'd28: return 8'd235;  5'd29: return 8'd241;  5'd30: return 8'd248;  default: return 8'd255;
        endcase
    endfunction

    // Port A, registered every clock: the state access, else the CPU (its timing as the board mux's).
    logic [10:0] a_q;
    logic        we_q;
    logic [15:0] wd_q;
    always_ff @(posedge clk) begin
        if (st_en) begin
            a_q  <= st_addr;
            we_q <= st_we;
            wd_q <= st_wdata;
        end else begin
            a_q  <= cpu_addr;
            we_q <= !reset && cpu_sel && !cpu_rw && cpu_lds;
            wd_q <= cpu_wdata;
        end
    end
    // Port B, registered every clock: an opaque text pixel, else the GP9001's.
    logic [10:0] b_q;
    always_ff @(posedge clk) b_q <= tx_index[10] ? tx_index : pix_index;

    // Palette RAM, 2,048 x 16, true dual port (A read / write, B read), registered reads.
    (* ramstyle = "M10K" *) logic [15:0] mem [0:2047];
    logic [15:0] q;
    logic [14:0] qb;                             // bit 15 has no latch
    always_ff @(posedge clk) begin
        if (we_q) mem[a_q] <= wd_q;
        q <= mem[a_q];
    end
    always_ff @(posedge clk) qb <= mem[b_q][14:0];
    assign cpu_rdata = q;
    assign st_rdata  = q;

    // pix_ce delayed one to five clocks: the hold point is clock 5.
    logic [5:1] pce;
    always_ff @(posedge clk) pce <= {pce[4:1], pix_ce};

    // The latch input of this pixel (bit 15 has no latch), as levels {red, green, blue}.
    logic [14:0] word;
    logic [23:0] hold;
    always_comb word = qb;
    always_ff @(posedge clk) if (pce[5]) hold <= {level(word[4:0]), level(word[9:5]), level(word[14:10])};

    // Pixel-rate controls on the next pixel enable.
    always_ff @(posedge clk) begin
        if (rst_plat) begin
            de <= 1'b0;
            hs <= 1'b0;
            vs <= 1'b0;
            hblank <= 1'b1;
            vblank <= 1'b0;
        end else if (pix_ce) begin
            de <= pde;
            hs <= phs;
            vs <= pvs;
            hblank <= phblank;
            vblank <= pvblank;
        end
    end

    // Colour latches on the next pixel enable, cleared outside BLANKZ (FBLANKZ of this pixel or, held in de, the last).
    always_ff @(posedge clk) begin
        if (reset) {r, g, b} <= 24'd0;
        else if (pix_ce) {r, g, b} <= (pde || de) ? hold : 24'd0;
    end
endmodule

`default_nettype wire
