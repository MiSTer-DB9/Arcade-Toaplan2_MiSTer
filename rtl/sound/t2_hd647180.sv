// SPDX-License-Identifier: GPL-3.0-or-later
// TP-020's and TP-021's HD647180X on the shared T80: internal I/O, registers, MMU, RAM, ports, INT0, reset, bus helper.
`default_nettype none

module t2_hd647180 (
    input  logic         clk,
    input  logic         rst,                // the MCU's reset (registered here): the CPU, the images and the helper
    input  logic         en,                 // TP-020: the helper's waits and refresh
    input  logic         mcu_ce,             // one phi state (5 MHz)
    input  logic         cpu_hold,           // the CPU held by its wrapper: the helper and the refresh flag stop with it
    // the CPU's pins (t2_snd_z80's bus) and its enable, WAIT, read byte and INT0
    input  logic [15:0]  cpu_a,
    input  logic [7:0]   cpu_do,
    input  logic         cpu_rd_n,
    input  logic         cpu_wr_n,
    input  logic         cpu_mreq_n,
    input  logic         cpu_iorq_n,
    input  logic         cpu_m1_n,
    input  logic         cpu_mce,            // T80's Z_MCE: the current state ends a machine cycle
    output logic         cpu_cen,            // the T80's enable: mcu_ce, withheld in refresh states
    output logic         cpu_wait_n,
    output logic [7:0]   cpu_di,             // the read byte, registered every clock
    output logic         cpu_int_n,          // INT0 through ITE0
    // the PROM: t2_snd_rom's low 16 KB, physical 00000-03FFF
    output logic [13:0]  rom_a,
    input  logic [7:0]   rom_q,
    // pins: INT0 (level), port A's inputs
    input  logic         int0_n,
    input  logic [7:0]   pa_in,
    // the external bus: the physical address (I/O: A19-A16 = 0), data, strobes, the board's read byte
    output logic [19:0]  ext_a,
    output logic [19:0]  ext_pa,             // mode 2's pins: A8-A15 by DDRD, A16-A19 by DDRE (as inputs: 1)
    output logic [7:0]   ext_do,
    output logic         ext_rd_n,
    output logic         ext_wr_n,
    output logic         ext_me_n,
    output logic         ext_ioe_n,
    output logic         ext_lir_n,
    output logic         ext_ref,            // a refresh state
    output logic         ext_cyc,            // this cycle reaches the external bus (an internal I/O duplicate included)
    input  logic [7:0]   ext_di,
    // state access while held, bytes: images 0x000-0x07F (ODR A-F at 0x60-0x65), the helper's word 0x080-0x083, RAM 0x200-0x3FF
    input  logic         st_en,
    input  logic         st_we,
    input  logic [9:0]   st_addr,
    input  logic [7:0]   st_wdata,
    output logic [7:0]   st_q,
    output logic [15:0]  st_hd_q             // the helper's word as it stands
);
    // ---- Appendix F (U94 p259-268): each internal I/O address's reset value and writable bits ----
    localparam logic [6:0] A_DCNTL = 7'h32, A_ITC = 7'h34, A_RCR = 7'h36, A_CBR = 7'h38, A_BBR = 7'h39, A_CBAR = 7'h3A,
                           A_ICR = 7'h3F, A_DSTAT = 7'h30, A_RMCR = 7'h51, A_IDR = 7'h60, A_IDRG = 7'h66, A_DDR = 7'h70;
    localparam logic [7:0] PIN_IDLE = 8'hFF;   // ports B-G's input pins: not wired on TP-020
    localparam logic [6:0] RAM_PAGE = 7'h7F;   // internal RAM: physical A15-A9 of FE00-FFFF
    localparam logic [6:0] A_DDRD = 7'h73, A_DDRE = 7'h74;

    // {reset value, writable bits}; reserved addresses read FF and take no write
    function automatic logic [15:0] spec(input logic [6:0] a);
        case (a)
            7'h00, 7'h01:                 return {8'h10, 8'hFF};   // CNTLA0/1 (MPBR/EFR invalid at reset: 0)
            7'h02, 7'h03:                 return {8'h07, 8'hFF};   // CNTLB0/1 (MPBT invalid, CTS pin: 0)
            7'h04:                        return {8'h02, 8'h09};   // STAT0 (DCD0 pin 0, CTS0 low: TDRE 1)
            7'h05:                        return {8'h02, 8'h0D};   // STAT1
            7'h06, 7'h07, 7'h0B:          return {8'h00, 8'hFF};   // TDR0/1, TRDR
            7'h08, 7'h09:                 return {8'h00, 8'h00};   // TSR0/1 (read only)
            7'h0A:                        return {8'h0F, 8'h77};   // CNTR
            7'h0C, 7'h0D, 7'h0E, 7'h0F,
            7'h14, 7'h15, 7'h16, 7'h17:   return {8'hFF, 8'hFF};   // TMDR0/1, RLDR0/1
            7'h10:                        return {8'h00, 8'h3F};   // TCR
            7'h18:                        return {8'hFF, 8'h00};   // FRC (read only; not counting)
            7'h20, 7'h21, 7'h23, 7'h24, 7'h26, 7'h27,
            7'h28, 7'h29, 7'h2B, 7'h2C, 7'h2E, 7'h2F: return {8'h00, 8'hFF};   // DMA address and count bytes
            7'h22, 7'h25, 7'h2A:          return {8'h00, 8'h0F};   // SAR0B, DAR0B, MAR1B (bits 3-0)
            A_DSTAT:                      return {8'h32, 8'hCC};   // DSTAT (DE1/DE0 through DWE1/DWE0)
            7'h31:                        return {8'hC1, 8'h3E};   // DMODE
            A_DCNTL:                      return {8'hF0, 8'h0F};   // DCNTL (MWI/IWI in the helper)
            7'h33:                        return {8'h00, 8'hE0};   // IL
            A_ITC:                        return {8'h39, 8'h07};   // ITC (TRAP and UFO: Phase 7)
            A_RCR:                        return {8'hFC, 8'h00};   // RCR (REFE/REFW/CYC in the helper)
            A_CBR, A_BBR:                 return {8'h00, 8'hFF};   // CBR, BBR
            A_CBAR:                       return {8'hF0, 8'hFF};   // CBAR
            7'h3E:                        return {8'hFF, 8'hA0};   // OMCR (LIRTE write only, reads 1)
            A_ICR:                        return {8'h5F, 8'hA0};   // ICR (IOA7, IOSTP)
            7'h40, 7'h41:                 return {8'h00, 8'hFF};   // T2FRC (not counting)
            7'h42, 7'h43, 7'h44, 7'h45:   return {8'hFF, 8'hFF};   // T2OCR1, T2OCR2
            7'h46, 7'h47:                 return {8'h00, 8'h00};   // T2ICR (read only)
            7'h48:                        return {8'h00, 8'h1F};   // T2CSR1
            7'h49:                        return {8'h10, 8'h0C};   // T2CSR2
            7'h50:                        return {8'h6C, 8'h3F};   // CCSR (RBIT undefined: 0)
            A_RMCR:                       return {8'h0F, 8'hF0};   // RMCR
            7'h53:                        return {8'h00, 8'hFF};   // DERA
            7'h60, 7'h61, 7'h62, 7'h63, 7'h64, 7'h65:
                                          return {8'h00, 8'hFF};   // ODR A-F (undefined until written: 00)
            7'h70, 7'h71, 7'h72, 7'h73, 7'h74, 7'h75:
                                          return {8'h00, 8'hFF};   // DDR A-F
            default:                      return {8'hFF, 8'h00};   // reserved
        endcase
    endfunction
    function automatic logic [7:0] rst_val(input logic [6:0] a);   // the reset value
        return 8'(spec(a) >> 8);
    endfunction
    function automatic logic [7:0] wr_mask(input logic [6:0] a);   // the writable bits
        return 8'(spec(a));
    endfunction

    // ---- reset, registered: T80's reset is in t2_snd_z80, from the same source ----
    logic rst_q;                                // (d) the reset stage
    always_ff @(posedge clk) rst_q <= rst;

    // ---- the bus helper: the MCU's wait states, refresh and DCNTL/RCR's working bits ----
    logic        io_int_q;                      // (a) this cycle's I/O address is internal (decoded at T1)
    logic        int_wr;
    logic [15:0] hd_st;
    logic        ce_run;                        // a phi state the CPU takes
    logic        hw_we;                         // the helper's word written (its last byte)
    logic [15:0] hw_d;
    assign ce_run = mcu_ce && !cpu_hold;
    assign int_wr = io_int_q && !cpu_iorq_n && !cpu_wr_n;
    hd647180_bus helper (.clk(clk), .en(en), .rst(rst_q), .cen_p(ce_run), .m1_n(cpu_m1_n), .mreq_n(cpu_mreq_n),
        .iorq_n(cpu_iorq_n), .wr_n(cpu_wr_n), .a(cpu_a), .dout(cpu_do), .int_wr(int_wr), .mce(cpu_mce), .cen_t80(cpu_cen),
        .wait_n(cpu_wait_n), .st(hd_st), .st_we(hw_we), .st_d(hw_d));
    assign st_hd_q = hd_st;

    // ---- the helper's word through the byte port: bytes 0-2 staged, byte 3 writes it (tmr + 2: the helper restores tmr - 2) ----
    logic [7:0]  hw_b0, hw_b1;                  // (d) staged bytes 0 ({pend, tmr + 2}) and 1
    logic        hw_rq;                         // (d) staged byte 2's ref_q
    logic        hw_sel;
    assign hw_sel = st_en && st_addr[9:2] == 8'h20;
    always_ff @(posedge clk) begin
        if (hw_sel && st_we && st_addr[1:0] == 2'd0) hw_b0 <= {st_wdata[7], st_wdata[6:0] + 7'd2};
        if (hw_sel && st_we && st_addr[1:0] == 2'd1) hw_b1 <= st_wdata;
        if (hw_sel && st_we && st_addr[1:0] == 2'd2) hw_rq <= st_wdata[0];
    end
    assign hw_we = hw_sel && st_we && st_addr[1:0] == 2'd3;
    assign hw_d  = {hw_b1, hw_b0};

    // ---- the register images (flops; never-written bits are constants) ----
    (* ramstyle = "logic" *) logic [7:0] img [128];   // (a) internal I/O register images, ODR A-F at 0x60-0x65
    logic       wr_l;                           // (a) WR one clock ago
    logic       iow;                            // an internal I/O write's first clock
    always_ff @(posedge clk) wr_l <= cpu_wr_n;
    assign iow = io_int_q && !cpu_iorq_n && !cpu_wr_n && wr_l && cpu_m1_n;
    always_ff @(posedge clk) begin
        for (int i = 0; i < 128; i++) begin
            if (rst_q) img[i] <= rst_val(7'(i));
            else if (st_en && st_we && st_addr == 10'(i))
                img[i] <= (img[i] & ~wr_mask(7'(i))) | (st_wdata & wr_mask(7'(i)));
            else if (iow && cpu_a[6:0] == 7'(i)) begin
                if (7'(i) == A_DSTAT)   // DE1/DE0 written only with DWE1/DWE0 low
                    img[i] <= {cpu_do[5] ? img[i][7] : cpu_do[7], cpu_do[4] ? img[i][6] : cpu_do[6], img[i][5:4],
                               cpu_do[3:2], img[i][1:0]};
                else img[i] <= (img[i] & ~wr_mask(7'(i))) | (cpu_do & wr_mask(7'(i)));
            end
        end
    end
    logic       ioa7, ite0;
    logic [3:0] rmcr_hi;
    assign ioa7    = img[A_ICR][7];
    assign ite0    = img[A_ITC][0];
    assign rmcr_hi = img[A_RMCR][7:4];

    // ---- T1: the address registered, the MMU's physical address and the decode ----
    logic [15:0] a_q;                           // (d) the logical address
    logic [19:0] phys_q;                        // (d) the physical address (U94 7.4-7.7)
    logic        rom_q_sel, ram_q_sel;          // (d) PROM, internal RAM
    function automatic logic [19:0] mmu(input logic [15:0] la, input logic [7:0] cbar, cbr, bbr);
        logic [7:0] base;
        base = la[15:12] < cbar[3:0] ? 8'h00 : la[15:12] < cbar[7:4] ? bbr : cbr;
        return {base + {4'h0, la[15:12]}, la[11:0]};
    endfunction
    logic [19:0] phys;
    assign phys = mmu(cpu_a, img[A_CBAR], img[A_CBR], img[A_BBR]);
    always_ff @(posedge clk) begin
        a_q       <= cpu_a;
        phys_q    <= phys;
        io_int_q  <= cpu_a[15:8] == 8'h00 && cpu_a[7] == ioa7;
        rom_q_sel <= phys[19:14] == 6'd0;
        ram_q_sel <= phys[19:16] == rmcr_hi && phys[15:9] == RAM_PAGE;
    end
    assign rom_a = phys_q[13:0];

    // ---- internal RAM, 512 x 8, one port: the CPU's write on WR's first clock, or the state port while held ----
    logic [7:0] ram [512];                      // (a) internal RAM, not cleared at reset
    logic [7:0] ram_q;                          // (d) its registered read
    logic [8:0] ram_a;
    logic       ram_we;
    logic [7:0] ram_d;
    assign ram_a  = st_en ? st_addr[8:0] : phys_q[8:0];
    assign ram_we = st_en ? st_we && st_addr[9] : ram_q_sel && !cpu_mreq_n && !cpu_wr_n && wr_l;
    assign ram_d  = st_en ? st_wdata : cpu_do;
    always_ff @(posedge clk) begin
        if (ram_we) ram[ram_a] <= ram_d;
        ram_q <= ram[ram_a];
    end

    // ---- the image read: ports and images by A3-A0 per 16-address group, then the group by A6-A4 (two stages) ----
    function automatic logic [7:0] port_rd(input logic [2:0] p, input logic [7:0] odr, ddr, pin);
        case (p)
            3'd0:    return (ddr & odr) | (~ddr & pin);                                   // A
            3'd3:    return ddr | (~ddr & pin);                                            // D: outputs read 1
            3'd4:    return {(ddr[7:4] & odr[7:4]) | (~ddr[7:4] & pin[7:4]), ddr[3:0] | (~ddr[3:0] & pin[3:0])};  // E
            default: return 8'hFF;                                                         // B, C, F: expanded mode
        endcase
    endfunction
    // the byte the CPU reads at an internal address, or (raw, the state port) the stored image
    function automatic logic [7:0] img_rd(input logic [6:0] a, input logic raw);
        if (raw) return img[a];
        if (a[6:4] == A_IDR[6:4] && a[3:0] < 4'd6)
            return port_rd(a[2:0], img[a], img[{A_DDR[6:4], a[3:0]}], a[2:0] == 3'd0 ? pa_in : PIN_IDLE);
        if (a == A_IDRG) return {2'b11, PIN_IDLE[5:0]};
        if (a == A_DCNTL) return {hd_st[15:12], img[a][3:0]};
        if (a == A_RCR) return {hd_st[11:10], 4'hF, hd_st[9:8]};
        return img[a];
    endfunction
    logic [6:0] rd_a;
    logic [6:0] gi [8];
    always_comb for (int g = 0; g < 8; g++) gi[g] = {3'(g), rd_a[3:0]};
    logic [7:0] grp_q [8];                      // (b) stage 1: each group's byte at A3-A0
    logic [7:0] img_q;                          // (b) stage 2: the group at A6-A4
    logic [2:0] grp_sel;                        // (d) A6-A4 with stage 1
    assign rd_a = st_en ? st_addr[6:0] : a_q[6:0];
    always_ff @(posedge clk) begin
        for (int g = 0; g < 8; g++) grp_q[g] <= img_rd(gi[g], st_en);
        grp_sel <= rd_a[6:4];
        img_q <= grp_q[grp_sel];
    end

    // ---- the read byte: an acknowledge FF, internal I/O its image, PROM, RAM, else the board's byte ----
    always_ff @(posedge clk) begin
        if (!cpu_iorq_n) cpu_di <= !cpu_m1_n ? 8'hFF : io_int_q ? img_q : ext_di;
        else if (ram_q_sel) cpu_di <= ram_q;
        else if (rom_q_sel) cpu_di <= rom_q;
        else cpu_di <= ext_di;
    end

    // ---- INT0: level, masked by ITE0 (INT1, INT2, NMI and the internal sources not used: inactive) ----
    assign cpu_int_n = int0_n || !ite0;

    // ---- the external bus: every I/O cycle (internal ones duplicated), memory cycles outside PROM and RAM ----
    logic ref_q;                                // (a) a refresh state: the helper withheld this state's enable
    always_ff @(posedge clk) begin
        if (rst_q) ref_q <= 1'b0;
        else if (hw_we) ref_q <= hw_rq;
        else if (ce_run) ref_q <= !cpu_cen;
    end
    assign ext_a     = !cpu_iorq_n ? {4'h0, a_q} : phys_q;
    // mode 2 (U94 21.1.3): A8-A15 and A16-A19 leave the chip only where DDRD / DDRE are 1; an input pin reads the pull-up
    logic [7:0] ddrd;
    logic [3:0] ddre;
    assign ddrd   = img[A_DDRD];
    assign ddre   = img[A_DDRE][3:0];
    assign ext_pa = {!cpu_iorq_n ? 4'h0 : ddre & phys_q[19:16] | ~ddre, ddrd & ext_a[15:8] | ~ddrd, ext_a[7:0]};
    assign ext_do    = cpu_do;
    assign {ext_rd_n, ext_wr_n, ext_me_n, ext_ioe_n, ext_lir_n} = {cpu_rd_n, cpu_wr_n, cpu_mreq_n, cpu_iorq_n, cpu_m1_n};
    assign ext_ref   = ref_q;
    assign ext_cyc   = !cpu_iorq_n || (!cpu_mreq_n && !rom_q_sel && !ram_q_sel);

    // ---- state access: the raw image byte or the helper's byte (two clocks after st_addr), or the RAM byte (one clock) ----
    logic [7:0] hw_q1, hw_q;                    // (b) the helper's byte, two stages as the images
    always_ff @(posedge clk) begin
        case (st_addr[1:0])
            2'd0:    hw_q1 <= hd_st[7:0];
            2'd1:    hw_q1 <= hd_st[15:8];
            2'd2:    hw_q1 <= {7'd0, ref_q};
            default: hw_q1 <= 8'h00;
        endcase
        hw_q <= hw_q1;
    end
    assign st_q = st_addr[9] ? ram_q : st_addr[7] ? hw_q : img_q;
endmodule

`default_nettype wire
