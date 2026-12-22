// SPDX-License-Identifier: GPL-3.0-or-later
// The sound CPU (T80 in raizing_z80): TP-025's Z80 on fm_ce with its memory map, or TP-020's / TP-021's HD647180 core.
`default_nettype none

module t2_snd_z80 (
    input  logic         clk,
    input  logic         rst,                // hold the Z80 in reset (registered here: T80's reset input is asynchronous)
    input  logic         cen,                // the Z80's clock enable: fm_ce, one T-state every 24 clocks (3.375 MHz)
    input  logic         int_n,              // /INT, level, sampled by T80 at the end of each instruction
    // TP-020's and TP-021's MCU (z180 = 1): the HD64180 states, the bus helper's enable and WAIT, the wrapper's byte
    input  logic         z180,               // HD64180 mode: a registered board flag, 0 on TP-025
    input  logic         mcu_cen,            // the CPU's enable on TP-020 / TP-021: mcu_ce, withheld in refresh states
    input  logic         mcu_wait_n,         // the bus helper's WAIT
    input  logic [7:0]   mcu_di,             // the wrapper's registered read byte
    output logic         z_mce,              // HD64180: the current state ends a machine cycle (T80's Z_MCE)
    output logic [15:0]  bus_a,              // the CPU's pins for the wrapper: address, data out and strobes
    output logic [7:0]   bus_do,
    output logic         bus_rd_n,
    output logic         bus_wr_n,
    output logic         bus_mreq_n,
    output logic         bus_iorq_n,
    output logic         bus_m1_n,
    // the program ROM (t2_snd_rom): the address from a register, the byte one clock later
    output logic [14:0]  rom_a,
    input  logic [7:0]   rom_q,
    // the shared RAM's sound port (t2_shram): a write on the first clock of WR; a read while RD is low, timed by the RAM
    output logic         sh_req,
    output logic         sh_write,
    output logic         sh_rd,
    output logic [10:0]  sh_addr,
    output logic [7:0]   sh_wdata,
    input  logic [7:0]   sh_q,
    // the YM3812's host pins (opl2_fpga): /CS on the decode with MREQ, /RD, /WR, A0, D7-D0 and the status byte
    output logic         ym_cs_n,
    output logic         ym_rd_n,
    output logic         ym_wr_n,
    output logic         ym_a0,
    output logic [7:0]   ym_din,
    input  logic [7:0]   ym_dout,
    output logic         ym_ev,              // a YM3812 write: one clock, the first clock of WR (the recorder's chip event)
    // the wrapper's state access: hold at an instruction boundary, register image capture and restore
    input  logic         z_hold,
    input  logic         z_canon,
    input  logic         z_restore,
    input  logic [255:0] z_restore_state,
    input  logic         svc_cen,            // the T80's enable while the restore runs (the halt's service strobe)
    input  logic         plant_canon,        // debug plant 26: no new canonical arm
    output logic [255:0] z_capture_state,
    output logic         z_held,
    output logic         z_hold_base,        // the T80's enable withheld by a hold (the MCU helper stops with it)
    output logic         z_canon_ready,
    output logic         z_restore_done,
    output logic         z_restore_busy,
    output logic         z_canon_fault,
    // state access: {reset, WR one clock ago, decode, read data, address}
    input  logic         st_load,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [31:0]  st_in,              // bits 31-27 unused: the reset follows rst
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0]  st_out,
    // the recorder's tap (debug build; the release leaves it open): t2_probe_pkg::z80_probe_t's layout
    output logic [39:0]  probe
);
    // the map (MAME's addresses at the local core's granularity): A15 = 0 ROM, 0x8000-0x87FF RAM, 0xE000-0xE001 YM3812
    typedef enum logic [1:0] { R_ROM, R_RAM, R_YM, R_NONE } region_e;
    localparam logic [4:0]  A_RAM = 5'b10000;   // A15-A11
    localparam logic [14:0] A_YM  = 15'h7000;   // A15-A1
    localparam logic [7:0]  NONE  = 8'hFF;      // an unmapped read, an I/O read and the interrupt acknowledge

    // the region of a Z80 address (A15-A1: no region is one byte wide)
    function automatic region_e region(input logic [15:1] a);
        if (!a[15]) return R_ROM;
        if (a[15:11] == A_RAM) return R_RAM;
        if (a[15:1] == A_YM) return R_YM;
        return R_NONE;
    endfunction

    // the Z80's reset, from a register so T80's asynchronous reset input is glitch-free and released on clk
    logic z_rst;                                // (d) the reset stage
    always_ff @(posedge clk) z_rst <= rst;

    // the HD64180 mode, taken only while the CPU is held in reset, so it is static while the CPU runs
    logic z180_q;                               // (a) the mode, held from reset
    always_ff @(posedge clk) if (rst && z_rst) z180_q <= z180;

    // the CPU, T80 in raizing_z80: NMI and BUSRQ inactive; WAIT inactive, or on TP-020 the bus helper's enable and WAIT
    logic [15:0] za;
    logic [7:0]  zdo, zdi;
    logic        rd_n, wr_n, mreq_n, iorq_n, m1_n, halt_n, z_wait_n;
    assign z_wait_n = z180_q ? mcu_wait_n : 1'b1;

    // the canonical arm, taken outside an M1's T2 and its waits; plant 26 withholds a new arm, never a taken one
    logic canon_q;                              // (a) the arm raizing_z80 sees
    always_ff @(posedge clk) canon_q <= !z_rst && z_canon && (canon_q || (!plant_canon && (m1_n || mreq_n)));

    // the T80's enable: the service strobe while raizing_z80 restores, else the board's
    logic z_cen;
    assign z_cen = z_restore_busy ? svc_cen : z180_q ? mcu_cen : cen;
    /* verilator lint_off PINCONNECTEMPTY */
    raizing_z80 z80 (.clk(clk), .reset(z_rst), .cen(z_cen), .wait_n(z_wait_n), .int_n(int_n),
        .hold_request(z_hold), .Z180(z180_q),
        .nmi_n(1'b1), .busrq_n(1'b1), .busak_n(), .canonical_hold(canon_q), .held(z_held), .held_base(z_hold_base),
        .stop_ready(), .canonical_ready(z_canon_ready), .canonical_service(), .restore_busy(z_restore_busy),
        .canonical_fault(z_canon_fault), .restore(z_restore), .restore_state(z_restore_state),
        .capture_state(z_capture_state), .restore_done(z_restore_done), .address(za), .data_in(zdi), .data_out(zdo),
        .rd_n(rd_n), .wr_n(wr_n), .mreq_n(mreq_n), .iorq_n(iorq_n), .m1_n(m1_n), .halt_n(halt_n), .Z_MCE(z_mce));
    /* verilator lint_on PINCONNECTEMPTY */
    assign {bus_a, bus_do, bus_rd_n, bus_wr_n, bus_mreq_n, bus_iorq_n, bus_m1_n} = {za, zdo, rd_n, wr_n, mreq_n, iorq_n, m1_n};

    // the decode: the address and its region, registered one clock after T80's address
    logic [15:0] za_q;                          // (d) the address for the ROM and the RAM
    region_e     rg_q;                          // (d) its region
    always_ff @(posedge clk) begin
        if (st_load) {rg_q, za_q} <= {region_e'(st_in[25:24]), st_in[15:0]};
        else {rg_q, za_q} <= {region(za[15:1]), za};
    end

    // the read data: the region's byte, registered every clock; the wrapper latches it at the cen that ends T2
    logic [7:0] dq;                             // (d) the read mux
    always_ff @(posedge clk) begin
        if (st_load) dq <= st_in[23:16];
        else if (!iorq_n) dq <= NONE;           // an I/O read or the interrupt acknowledge
        else begin
            case (rg_q)
                R_ROM:   dq <= rom_q;
                R_RAM:   dq <= sh_q;
                R_YM:    dq <= ym_dout;
                default: dq <= NONE;
            endcase
        end
    end
    assign zdi = z180_q ? mcu_di : dq;

    // WR one clock ago, for a write's first clock
    logic wr_d;                                 // (a) the last clock's WR
    always_ff @(posedge clk) wr_d <= st_load ? st_in[26] : wr_n;

    // the ROM's address
    assign rom_a = za_q[14:0];

    // the shared RAM: a write requested on WR's first clock; a read held while RD is low (t2_shram issues it late)
    assign sh_req   = !mreq_n && !wr_n && wr_d && rg_q == R_RAM;
    assign sh_write = !wr_n;
    assign sh_rd    = !mreq_n && !rd_n && rg_q == R_RAM;
    assign sh_addr  = za_q[10:0];
    assign sh_wdata = zdo;

    // the YM3812: /CS while MREQ is low on its two addresses; the other pins as the Z80 drives them
    assign ym_cs_n = !(!mreq_n && rg_q == R_YM);
    assign ym_rd_n = rd_n;
    assign ym_wr_n = wr_n;
    assign ym_a0   = za_q[0];
    assign ym_din  = zdo;
    assign ym_ev   = !mreq_n && !wr_n && wr_d && rg_q == R_YM;

    assign st_out = {z_rst, 4'd0, wr_d, rg_q, dq, za_q};

    // the CPU's pins for the recorder: {MREQ, IORQ, RD, WR, M1, WAIT (high on TP-025), INT, HALT, A, D out, D in}
    assign probe = {mreq_n, iorq_n, rd_n, wr_n, m1_n, z_wait_n, int_n, halt_n, za, zdo, zdi};
endmodule

`default_nettype wire
