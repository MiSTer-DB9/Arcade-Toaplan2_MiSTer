// From MiSTer-devel/Arcade-RaizingMD_MiSTer b718fb0 rtl/sound/raizing_sound.sv lines 1-1415, TheJesusFish, GPL-3.0-or-later.
// Modified: patch RZ1 (rzopm_image's in-flight state read and written; rzopm_top ties it and IK2's port idle); see patches/.
// SPDX-License-Identifier: GPL-3.0-or-later
// YM2151 (IKAOPM) state owner and the Z80 wrapper.

// OPM state adapter constants and saved-bit masks.
`timescale 1ns/1ps
/* verilator lint_off UNUSEDPARAM */
package rzopm_pkg;

  localparam logic [15:0] SCHEMA_ID    = 16'h5A31;
  localparam int unsigned IMAGE_WORDS  = 31;
  localparam int unsigned REPLAY_STEPS = 243;   // 0..242, step 242 = selector

  // transport operations
  localparam logic [3:0] OP_STATUS        = 4'd0;
  localparam logic [3:0] OP_SAVE_BEGIN    = 4'd1;
  localparam logic [3:0] OP_READ          = 4'd2;
  localparam logic [3:0] OP_END           = 4'd3;
  localparam logic [3:0] OP_RESTORE_BEGIN = 4'd4;
  localparam logic [3:0] OP_WRITE         = 4'd5;
  localparam logic [3:0] OP_COMMIT        = 4'd6;
  localparam logic [3:0] OP_ABORT         = 4'd7;
  localparam logic [3:0] OP_RECOVER       = 4'd8;

  // response / latched error codes
  localparam logic [3:0] ST_OK             = 4'd0;
  localparam logic [3:0] ST_ERR_OP         = 4'd1;
  localparam logic [3:0] ST_ERR_PHASE      = 4'd2;
  localparam logic [3:0] ST_ERR_HOLD       = 4'd3;
  localparam logic [3:0] ST_ERR_INDEX      = 4'd4;
  localparam logic [3:0] ST_ERR_SCHEMA     = 4'd5;
  localparam logic [3:0] ST_ERR_INCOMPLETE = 4'd6;
  localparam logic [3:0] ST_ERR_PADDING    = 4'd7;
  localparam logic [3:0] ST_ERR_CHECKSUM   = 4'd8;
  localparam logic [3:0] ST_ERR_CONFLICT   = 4'd9;
  localparam logic [3:0] ST_ERR_RESET      = 4'd10;
  localparam logic [3:0] ST_ERR_NO_ENABLE  = 4'd11;
  localparam logic [3:0] ST_ERR_STUCK      = 4'd12;
  localparam logic [3:0] ST_ERR_ABORTED    = 4'd13;

  // phases
  localparam logic [2:0] PH_NORMAL     = 3'd0;
  localparam logic [2:0] PH_SAVE_DRAIN = 3'd1;
  localparam logic [2:0] PH_SAVE_READY = 3'd2;
  localparam logic [2:0] PH_STAGE      = 3'd3;
  localparam logic [2:0] PH_COMMIT     = 3'd4;
  localparam logic [2:0] PH_ERROR      = 3'd5;

  // last asynchronous result
  localparam logic [3:0] RES_NONE     = 4'd0;
  localparam logic [3:0] RES_SEALED   = 4'd1;
  localparam logic [3:0] RES_RESTORED = 4'd2;
  localparam logic [3:0] RES_FAILED   = 4'd3;

  // sticky diagnostic bits
  localparam int DG_OVERLAP     = 0;
  localparam int DG_DROPPED     = 1;
  localparam int DG_REACCEPT    = 2;
  localparam int DG_CONFLICT    = 3;
  localparam int DG_CPU_READ    = 4;
  localparam int DG_SHORT_RESET = 5;
  localparam int DG_ENABLE_GAP  = 6;

  // Address bits 7:3 select the mask for each high-register byte.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic [7:0] hi_mask(input logic [7:0] a);
  /* verilator lint_on UNUSEDSIGNAL */
    case (a[7:5])
      3'b001: begin
        case (a[4:3])
          2'b00:   hi_mask = 8'hFF;   // 0x20-0x27 RL FL CONNECT
          2'b01:   hi_mask = 8'h7F;   // 0x28-0x2F KC
          2'b10:   hi_mask = 8'hFC;   // 0x30-0x37 KF
          default: hi_mask = 8'h73;   // 0x38-0x3F PMS AMS
        endcase
      end
      3'b010, 3'b011: hi_mask = 8'h7F; // 0x40-0x5F DT1 MUL, 0x60-0x7F TL
      3'b100, 3'b110: hi_mask = 8'hDF; // 0x80-0x9F KS AR, 0xC0-0xDF DT2 D2R
      3'b101:         hi_mask = 8'h9F; // 0xA0-0xBF AMS-EN D1R
      3'b111:         hi_mask = 8'hFF; // 0xE0-0xFF D1L RR
      default:        hi_mask = 8'h00; // not a high register
    endcase
  endfunction

  // Selects the saved low-register mask for each byte of word 29.
  function automatic logic [7:0] lo_a_mask(input logic [2:0] lane);
    case (lane)
      3'd0: lo_a_mask = 8'hFF;  // TEST
      3'd1: lo_a_mask = 8'h9F;  // 0x0F NE NFRQ
      3'd2: lo_a_mask = 8'hFF;  // CLKA1
      3'd3: lo_a_mask = 8'h03;  // CLKA2
      3'd4: lo_a_mask = 8'hFF;  // CLKB
      3'd5: lo_a_mask = 8'h8F;  // 0x14 persistent bits
      3'd6: lo_a_mask = 8'hFF;  // LFRQ
      default: lo_a_mask = 8'hC3; // 0x1B CT2 CT1 W
    endcase
  endfunction

  // word 30 lane masks
  function automatic logic [7:0] lo_b_mask(input logic [2:0] lane);
    case (lane)
      3'd0: lo_b_mask = 8'h7F;  // AMD
      3'd1: lo_b_mask = 8'h7F;  // PMD
      3'd2: lo_b_mask = 8'hFF;  // selector
      3'd3: lo_b_mask = 8'h00;  // reserved
      default: lo_b_mask = 8'hFF; // key nibbles
    endcase
  endfunction

  // register address carried by word w (1..28) lane l
  function automatic logic [7:0] hi_addr(input logic [4:0] word, input logic [2:0] lane);
    hi_addr = {word + 5'd3, lane};
  endfunction

  // mask of any payload lane (words 1..30); 0 outside
  function automatic logic [7:0] image_mask(input logic [4:0] word, input logic [2:0] lane);
    if (word == 5'd0)       image_mask = 8'h00;
    else if (word <= 5'd28) image_mask = hi_mask(hi_addr(word, lane));
    else if (word == 5'd29) image_mask = lo_a_mask(lane);
    else if (word == 5'd30) image_mask = lo_b_mask(lane);
    else                    image_mask = 8'h00;
  endfunction

endpackage
/* verilator lint_on UNUSEDPARAM */

// OPM register shadow (live image) and restore staging image; high registers in byte RAM with valid bits.

`timescale 1ns/1ps
module rzopm_image
  import rzopm_pkg::*;
(
  input  logic       clk,
  input  logic       mrst_n,            // mirrored chip master reset
  input  logic       ncen,              // mirrored phi1 N enable
  input  logic [4:0] slot,              // mirrored register slot counter
  // captured writes from the bus mirror
  input  logic       accept,
  input  logic       accept_is_data,
  input  logic [7:0] accept_byte,
  output logic       pending,           // a captured byte is still waiting for its slot
  // rd_byte is valid one cycle after the read address.
  input  logic       rd_stage,          // 0 = live image, 1 = staging area
  input  logic [4:0] rd_word,
  input  logic [2:0] rd_lane,
  output logic [7:0] rd_byte,
  // staging write port
  input  logic       stg_we,
  input  logic [4:0] stg_word,
  input  logic [2:0] stg_lane,
  input  logic [7:0] stg_byte,
  output logic       stg_lost,          // staging write dropped: the shadow wrote this edge
  output logic [7:0] selector,
  // RZ1: the in-flight state {dvalid, pending high byte valid, its address, its byte, key temp, key pending}
  input  logic        pst_we,
  input  logic [25:0] pst_in,
  output logic [25:0] pst_out
);
  // ---------------------------------------------------------------- low registers
  // cleared by chip master reset (low at power-up)
  logic [7:0] test_q;
  logic       ne_q;
  logic [4:0] nfrq_q;
  logic [7:0] clka1_q;
  logic [1:0] clka2_q;
  logic [7:0] clkb_q;
  logic       run_a_q, run_b_q, irq_a_q, irq_b_q, csm_q;
  logic [7:0] lfrq_q;
  logic [6:0] amd_q;
  logic [6:0] pmd_q;
  logic [1:0] w_q;
  logic [1:0] ct_q;
  logic [31:0] kon_q;                   // nibble c = channel c keys {C2,M2,C1,M1}, as committed
  logic [6:0]  kon_temp_q;              // last 0x08 byte: {key bits, channel}
  logic        kon_pend_q;              // a 0x08 byte not yet applied to its channel
  logic [223:0] valid_q;                // high-register byte written since reset
  // pending high-register byte, its address and valid flag
  logic        pend_v_q;
  logic [7:0]  pend_addr_q, pend_byte_q;
  // Master reset keeps dvalid_q and a low selector; a high selector becomes 0xFF.
  /* verilator lint_off PROCASSINIT */
  logic [7:0] sel_q    = 8'h00;
  logic       dvalid_q = 1'b0;
  /* verilator lint_on PROCASSINIT */

  wire sel_is_hi = (sel_q[7:5] != 3'b000);
  // slot match: 8-slot groups 0x20-0x3F compare three bits, 32-slot groups five
  wire pend_match = (pend_addr_q[7:5] == 3'b001) ? (slot[2:0] == pend_addr_q[2:0]) : (slot == pend_addr_q[4:0]);
  wire kon_match  = (slot == {2'b00, kon_temp_q[2:0]});
  wire hi_write   = ncen & mrst_n & pend_v_q & pend_match;
  wire [7:0] hi_index = pend_addr_q - 8'h20;

  always_ff @(posedge clk) begin
    if (!mrst_n) begin
      // Clear low registers; a held dvalid_q queues byte 0xFF at register 0xFF.
      test_q <= 8'h00; ne_q <= 1'b0; nfrq_q <= 5'h00;
      clka1_q <= 8'h00; clka2_q <= 2'b00; clkb_q <= 8'h00;
      run_a_q <= 1'b0; run_b_q <= 1'b0; irq_a_q <= 1'b0; irq_b_q <= 1'b0; csm_q <= 1'b0;
      lfrq_q <= 8'h00; amd_q <= 7'h00; pmd_q <= 7'h00; w_q <= 2'b00; ct_q <= 2'b00;
      kon_q <= 32'h0; kon_temp_q <= 7'h00; kon_pend_q <= 1'b0;
      valid_q <= '0;
      if (sel_is_hi) sel_q <= 8'hFF;
      pend_v_q    <= dvalid_q;
      pend_addr_q <= 8'hFF;
      pend_byte_q <= 8'hFF;
    end else begin
      if (accept & ~accept_is_data) begin
        sel_q    <= accept_byte;
        dvalid_q <= 1'b0;
        pend_v_q <= 1'b0;
      end
      // Low registers update at capture; high-register bytes wait for their slot.
      if (accept & accept_is_data) begin
        if (sel_is_hi) begin
          dvalid_q    <= 1'b1;
          pend_v_q    <= 1'b1;
          pend_addr_q <= sel_q;
          pend_byte_q <= accept_byte & hi_mask(sel_q);
        end else begin
          case (sel_q)
            8'h01: test_q <= accept_byte;
            8'h08: begin kon_temp_q <= accept_byte[6:0]; kon_pend_q <= 1'b1; end
            8'h0F: begin ne_q <= accept_byte[7]; nfrq_q <= accept_byte[4:0]; end
            8'h10: clka1_q <= accept_byte;
            8'h11: clka2_q <= accept_byte[1:0];
            8'h12: clkb_q  <= accept_byte;
            8'h14: begin
              run_a_q <= accept_byte[0]; run_b_q <= accept_byte[1];
              irq_a_q <= accept_byte[2]; irq_b_q <= accept_byte[3];
              csm_q   <= accept_byte[7];
            end
            8'h18: lfrq_q <= accept_byte;
            8'h19: begin
              if (accept_byte[7]) pmd_q <= accept_byte[6:0];
              else                amd_q <= accept_byte[6:0];
            end
            8'h1B: begin w_q <= accept_byte[1:0]; ct_q <= accept_byte[7:6]; end
            default: ;                                                     // no decoder: discarded
          endcase
        end
      end
      // High-register and key bytes commit on their matching slot.
      if (hi_write) begin
        valid_q[hi_index] <= 1'b1;
        if (~(accept & accept_is_data & sel_is_hi)) pend_v_q <= 1'b0;      // keep pending if another high-register write arrives this edge
      end
      if (ncen & kon_match) begin
        kon_q[4*kon_temp_q[2:0] +: 4] <= kon_temp_q[6:3];
        if (~(accept & accept_is_data & (sel_q == 8'h08))) kon_pend_q <= 1'b0;
      end
    end
    if (pst_we) {dvalid_q, pend_v_q, pend_addr_q, pend_byte_q, kon_temp_q, kon_pend_q} <= pst_in;   // RZ1
  end

  assign pending = pend_v_q | kon_pend_q;
  assign pst_out = {dvalid_q, pend_v_q, pend_addr_q, pend_byte_q, kon_temp_q, kon_pend_q};    // RZ1

  // ---------------------------------------------------------------- RAM
  logic [8:0] ram_waddr, ram_raddr;
  logic [7:0] ram_wdata, ram_q;
  logic       ram_we;

  assign ram_we    = hi_write | stg_we;
  assign ram_waddr = hi_write ? {1'b0, pend_addr_q} : {1'b1, stg_word, stg_lane};
  assign ram_wdata = hi_write ? pend_byte_q : stg_byte;
  assign stg_lost  = hi_write & stg_we;
  assign ram_raddr = rd_stage ? {1'b1, rd_word, rd_lane} : {1'b0, rd_word + 5'd3, rd_lane};

  rzopm_ram512x8 u_ram (
    .clk(clk), .we(ram_we), .waddr(ram_waddr), .wdata(ram_wdata),
    .raddr(ram_raddr), .q(ram_q)
  );

  // ---------------------------------------------------------------- read mux
  logic [1:0] src_q;            // 0 live RAM, 1 low-register lane, 2 staging RAM
  logic       valid_r;
  logic [7:0] lo_r;
  logic [7:0] lo_byte;
  wire  [7:0] rd_index = {rd_word - 5'd1, rd_lane};

  always_comb begin
    lo_byte = 8'h00;
    if (rd_word == 5'd29) begin
      case (rd_lane)
        3'd0: lo_byte = test_q;
        3'd1: lo_byte = {ne_q, 2'b00, nfrq_q};
        3'd2: lo_byte = clka1_q;
        3'd3: lo_byte = {6'b0, clka2_q};
        3'd4: lo_byte = clkb_q;
        3'd5: lo_byte = {csm_q, 3'b000, irq_b_q, irq_a_q, run_b_q, run_a_q};
        3'd6: lo_byte = lfrq_q;
        default: lo_byte = {ct_q, 4'b0000, w_q};
      endcase
    end else begin
      case (rd_lane)
        3'd0: lo_byte = {1'b0, amd_q};
        3'd1: lo_byte = {1'b0, pmd_q};
        3'd2: lo_byte = sel_q;
        3'd3: lo_byte = 8'h00;
        3'd4: lo_byte = kon_q[7:0];
        3'd5: lo_byte = kon_q[15:8];
        3'd6: lo_byte = kon_q[23:16];
        default: lo_byte = kon_q[31:24];
      endcase
    end
  end

  always_ff @(posedge clk) begin
    src_q   <= rd_stage ? 2'd2 : ((rd_word >= 5'd29) ? 2'd1 : 2'd0);
    valid_r <= valid_q[rd_index];
    lo_r    <= lo_byte;
  end

  always_comb begin
    case (src_q)
      2'd1:    rd_byte = lo_r;
      2'd2:    rd_byte = ram_q;
      default: rd_byte = ram_q & {8{valid_r}};
    endcase
  end

  assign selector = sel_q;
endmodule

// 512x8 image RAM: 0x000-0x0FF live high registers, 0x100-0x1FF staging; read-during-write returns old data.

`timescale 1ns/1ps
module rzopm_ram512x8 (
  input  logic       clk,
  input  logic       we,
  input  logic [8:0] waddr,
  input  logic [7:0] wdata,
  input  logic [8:0] raddr,
  output logic [7:0] q
);
  logic [7:0] mem [0:511];

  always_ff @(posedge clk) begin
    if (we) mem[waddr] <= wdata;
    q <= mem[raddr];
  end
endmodule

// Mirrors IKAOPM_timinggen (fully synchronous, fast reset): phi1 enables, master reset, slot counter.

`timescale 1ns/1ps
module rzopm_cen_mirror (
  input  logic clk,
  input  logic chip_cen_n,   // i_phiM_PCEN_n as the chip sees it
  input  logic chip_ic_n,    // i_IC_n as the chip sees it
  input  logic chip_phi1,    // o_phi1
  output logic cen,          // phiM enable, active high
  output logic pcen,         // phi1 positive-edge enable, active high
  output logic ncen,         // phi1 negative-edge enable, active high
  output logic mrst_n,       // chip internal master reset, active low
  output logic [4:0] slot    // register slot counter
);
  // Power-up initial values only; no adapter reset.

  /* verilator lint_off PROCASSINIT */
  logic [3:0] ic_int        = 4'b0000;
  logic       ic_negedge    = 1'b1;
  logic       synced_mrst_n = 1'b0;
  logic       phi1n         = 1'b1;
  logic [4:0] tg_cntr       = 5'h00;     // master cycle counter
  /* verilator lint_on PROCASSINIT */
  logic       cycle31_q;                 // CYCLE_31
  logic [4:0] slot_q;

  wire phi1_init = ic_negedge | ~chip_ic_n;

  assign cen    = ~chip_cen_n;
  assign mrst_n = synced_mrst_n & chip_ic_n;
  assign pcen   = ~((chip_phi1 | chip_cen_n) & chip_ic_n);
  assign ncen   = ~((phi1n     | chip_cen_n) & chip_ic_n);

  always_ff @(posedge clk) begin
    if (cen) begin
      ic_int     <= {ic_int[2:0], chip_ic_n};
      ic_negedge <= ~ic_int[2] & ic_int[3];
    end
    if (ncen) synced_mrst_n <= ic_int[2];
    if (cen | ~chip_ic_n) begin
      if (phi1_init) phi1n <= 1'b1;
      else           phi1n <= chip_phi1;
    end
    // master cycle counter and CYCLE_31
    if (ncen) begin
      if (!mrst_n) tg_cntr <= 5'h00;
      else         tg_cntr <= (tg_cntr == 5'h1F) ? 5'h00 : tg_cntr + 5'h01;
      cycle31_q <= (tg_cntr == 5'd30);
    end
    // register slot counter: counts on every P edge, reset by CYCLE_31 or master reset
    if (pcen) begin
      if (cycle31_q | ~mrst_n) slot_q <= 5'h00;
      else                     slot_q <= slot_q + 5'h01;
    end
  end
  assign slot = slot_q;
endmodule

// Mirrors the IKAOPM write front end from the chip pins and phi1 enables, without driving the chip.
`timescale 1ns/1ps
module rzopm_bus_mirror (
  input  logic       clk,
  input  logic       pcen,            // phi1 positive-edge enable
  input  logic       ncen,            // phi1 negative-edge enable
  input  logic       mrst_n,          // chip master reset (mirrored)
  input  logic       chip_cs_n,
  input  logic       chip_wr_n,
  input  logic       chip_a0,
  input  logic [7:0] chip_din,
  // one pulse per logical write captured by the chip (synced2 rising, N1)
  output logic       accept,
  output logic       accept_is_data,
  output logic [7:0] accept_byte,
  // mirrored front-end state for the replay sequencer
  output logic       lat_a,
  output logic       lat_d,
  output logic       s1_a,
  output logic       s1_d,
  output logic       in_flight,       // a write is between latch set and N1
  output logic       strobe,          // synchronized write strobe active
  output logic       idle,            // nothing in flight and no strobe
  // diagnostic pulses (made sticky in rzopm_ctl)
  output logic       dg_overlap,      // byte in flight changed before capture
  output logic       dg_dropped,      // strobe ended inside the blocked window
  output logic       dg_reaccept      // held strobe accepted again
);
  // input synchronizers have no reset
  logic [1:0] cs_sc;
  logic [1:0] wr_sc;
  logic [1:0] a0_sc;
  logic [7:0] din_sc0;
  logic [7:0] din_sc1;
  wire        cs_n = cs_sc[1];
  wire        wr_n = wr_sc[1];
  wire        a0   = a0_sc[1];
  wire  [7:0] din  = din_sc1;

  wire temp_en = ~(cs_n | wr_n);

  logic [7:0] temp;                            // write data latch
  logic       lat_a_q;                         // address request latch
  logic       lat_d_q;                         // data request latch
  logic       s0_a_q, s1_a_q, s2_a_q;          // request synchronizer stages
  logic       s0_d_q, s1_d_q, s2_d_q;
  logic [7:0] inlatch;                         // captured byte

  wire set_d = ~(cs_n | wr_n | ~a0 | ~mrst_n | s1_d_q);
  wire rst_d = s1_d_q | ~mrst_n;
  wire set_a = ~(cs_n | wr_n |  a0 | ~mrst_n | s1_a_q);
  wire rst_a = s1_a_q | ~mrst_n;

  // diagnostics bookkeeping
  logic temp_en_q;
  logic held_a_q, held_d_q;                  // strobe continuously low since the last set
  logic blk_a_q, blk_d_q;                    // strobe started inside the blocked window
  logic acc_a_q, acc_d_q;
  logic ov_q, drop_q, re_q;

  wire set_a_eff = set_a & ~rst_a;             // set with reset clears
  wire set_d_eff = set_d & ~rst_d;
  wire strobe_new = temp_en & ~temp_en_q;
  wire infl_a = lat_a_q | s0_a_q | (s1_a_q & ~s2_a_q);
  wire infl_d = lat_d_q | s0_d_q | (s1_d_q & ~s2_d_q);

  always_ff @(posedge clk) begin
    cs_sc   <= {cs_sc[0], chip_cs_n};
    wr_sc   <= {wr_sc[0], chip_wr_n};
    a0_sc   <= {a0_sc[0], chip_a0};
    din_sc0 <= chip_din;
    din_sc1 <= din_sc0;

    // temporary data latch
    if (!mrst_n)      temp <= 8'h00;
    else if (temp_en) temp <= din;

    // request latches (reset wins over set)
    if (!mrst_n)    lat_d_q <= 1'b0;
    else if (rst_d) lat_d_q <= 1'b0;
    else if (set_d) lat_d_q <= 1'b1;
    if (!mrst_n)    lat_a_q <= 1'b0;
    else if (rst_a) lat_a_q <= 1'b0;
    else if (set_a) lat_a_q <= 1'b1;

    // synchronizer stages
    if (ncen) begin
      if (!mrst_n) begin
        s0_d_q <= 1'b0; s2_d_q <= 1'b0;
        s0_a_q <= 1'b0; s2_a_q <= 1'b0;
      end else begin
        s0_d_q <= lat_d_q; s2_d_q <= s1_d_q;
        s0_a_q <= lat_a_q; s2_a_q <= s1_a_q;
      end
    end
    if (pcen) begin
      if (!mrst_n) begin
        s1_d_q <= 1'b0; s1_a_q <= 1'b0;
      end else begin
        s1_d_q <= s0_d_q; s1_a_q <= s0_a_q;
      end
    end

    // captured byte
    if (ncen) begin
      if (!mrst_n)                 inlatch <= 8'h00;
      else if (s1_a_q | s1_d_q)    inlatch <= temp;
    end

    // acceptance pulses: synced2 rising at N1
    acc_d_q <= ncen & mrst_n & s1_d_q;
    acc_a_q <= ncen & mrst_n & s1_a_q;

    // diagnostics; reaccept flags a new latch assertion, not a held set input
    temp_en_q <= temp_en;
    held_a_q  <= (set_a_eff & ~lat_a_q) ? 1'b1 : (held_a_q & temp_en);
    held_d_q  <= (set_d_eff & ~lat_d_q) ? 1'b1 : (held_d_q & temp_en);
    re_q      <= (set_a_eff & ~lat_a_q & held_a_q) | (set_d_eff & ~lat_d_q & held_d_q);

    if (!mrst_n)                                   blk_a_q <= 1'b0;
    else if (strobe_new & ~a0 & s1_a_q & ~lat_a_q) blk_a_q <= 1'b1;
    else if (set_a_eff | ~temp_en)                 blk_a_q <= 1'b0;
    if (!mrst_n)                                   blk_d_q <= 1'b0;
    else if (strobe_new &  a0 & s1_d_q & ~lat_d_q) blk_d_q <= 1'b1;
    else if (set_d_eff | ~temp_en)                 blk_d_q <= 1'b0;
    drop_q <= ((blk_a_q & ~set_a_eff) | (blk_d_q & ~set_d_eff)) & ~temp_en & mrst_n;

    ov_q <= temp_en & (din != temp) & (infl_a | infl_d) & mrst_n;
  end

  assign accept         = acc_a_q | acc_d_q;
  assign accept_is_data = acc_d_q;
  assign accept_byte    = inlatch;
  assign lat_a          = lat_a_q;
  assign lat_d          = lat_d_q;
  assign s1_a           = s1_a_q;
  assign s1_d           = s1_d_q;
  assign in_flight      = infl_a | infl_d;
  assign strobe         = temp_en;
  assign idle           = ~(infl_a | infl_d | temp_en);
  assign dg_overlap     = ov_q;
  assign dg_dropped     = drop_q;
  assign dg_reaccept    = re_q;
endmodule

// Resets the chip, replays the saved register image, then waits for drain and timer lead.

`timescale 1ns/1ps
module rzopm_replay #(
  parameter int RESET_HOST_EDGES = 256,
  parameter int RESET_CEN_EDGES  = 8,
  parameter int DRAIN_PHI1       = 36,
  parameter int STROBE_EDGES     = 4,
  parameter int WRITE_WAIT_PHI1  = 8,
  parameter int COMMIT_WAIT_PHI1 = 40,
  parameter int STEP_CEN_MAX     = 512,   // parent enables per step before ERR_STUCK, independent of the chip's phi1
  parameter int TIMER_LEAD_CEN   = 22716  // parent enables from the 0x14 capture to done when a timer runs (0 = none)
)(
  input  logic       clk,
  input  logic       rst,
  input  logic       start,          // pulse: begin replay of a validated image
  input  logic       kill,           // pulse: stop immediately
  // chip cadence / mirror
  input  logic       cen,
  input  logic       ncen,
  input  logic       mrst_n,
  input  logic       lat_a,
  input  logic       lat_d,
  input  logic       s1_a,
  input  logic       s1_d,
  input  logic       acc_a,
  input  logic       acc_d,
  input  logic       img_pending,    // the captured byte has not reached its register slot yet
  // staging read port (one-cycle latency)
  output logic [4:0] rd_word,
  output logic [2:0] rd_lane,
  input  logic [7:0] rd_byte,
  // chip pins while the adapter owns them
  output logic       ic_n,
  output logic       cs_n,
  output logic       wr_n,
  output logic       a0,
  output logic [7:0] din,
  // status
  output logic       busy,
  output logic       done,           // pulse: every write and the selector drained
  output logic       stuck,          // pulse: a bounded wait expired
  output logic [7:0] progress        // steps completed
);
  localparam logic [3:0] R_IDLE    = 4'd0;
  localparam logic [3:0] R_RESET   = 4'd1;
  localparam logic [3:0] R_RELEASE = 4'd2;
  localparam logic [3:0] R_FETCH   = 4'd3;
  localparam logic [3:0] R_FETCH2  = 4'd4;
  localparam logic [3:0] R_APRE    = 4'd5;
  localparam logic [3:0] R_ASTROBE = 4'd6;
  localparam logic [3:0] R_AWAIT   = 4'd7;
  localparam logic [3:0] R_DPRE    = 4'd8;
  localparam logic [3:0] R_DSTROBE = 4'd9;
  localparam logic [3:0] R_DWAIT   = 4'd10;
  localparam logic [3:0] R_DRAIN   = 4'd11;
  localparam logic [3:0] R_COMMIT  = 4'd12;
  localparam logic [3:0] R_LEAD    = 4'd13;
  localparam int LEAD_W = $clog2(TIMER_LEAD_CEN + 2);

  logic [3:0]  st_q;
  logic [7:0]  step_q;
  logic [15:0] host_cnt_q;
  logic [7:0]  cen_cnt_q;
  logic [7:0]  ncen_cnt_q;
  logic [7:0]  addr_q, data_q;
  logic        is_sel_q;
  logic        mrst_seen_q;
  logic        done_q, stuck_q;
  // per-step watchdog in parent enables
  logic [9:0]  step_cen_q;
  logic [3:0]  st_prev_q;
  // timer lead counter: starts at the 0x14 capture, saturates at TIMER_LEAD_CEN
  logic              lead_on_q;
  logic [LEAD_W-1:0] lead_q;
  localparam logic [LEAD_W-1:0] LEAD_TARGET = TIMER_LEAD_CEN[LEAD_W-1:0];
  wire               lead_met = (lead_q >= LEAD_TARGET);

  // ------------------------------------------------------------ step table
  // The replay table puts timer registers before operator and key registers.
  logic [7:0] t_addr;
  logic [4:0] t_word;
  logic [2:0] t_lane;
  logic       t_is_sel, t_or80, t_is_kon, t_is_tmr;
  logic [2:0] t_kon_ch;

  always_comb begin
    t_addr = 8'h00; t_word = 5'd29; t_lane = 3'd0;
    t_is_sel = 1'b0; t_or80 = 1'b0; t_is_kon = 1'b0; t_is_tmr = 1'b0; t_kon_ch = 3'd0;
    if (step_q == 8'd0) begin
      t_addr = 8'h01; t_word = 5'd29; t_lane = 3'd0;
    end else if (step_q <= 8'd4) begin
      case (step_q)
        8'd1:    begin t_addr = 8'h10; t_word = 5'd29; t_lane = 3'd2; end
        8'd2:    begin t_addr = 8'h11; t_word = 5'd29; t_lane = 3'd3; end
        8'd3:    begin t_addr = 8'h12; t_word = 5'd29; t_lane = 3'd4; end
        default: begin t_addr = 8'h14; t_word = 5'd29; t_lane = 3'd5; t_is_tmr = 1'b1; end  // 4: starts the lead
      endcase
    end else if (step_q <= 8'd228) begin
      t_addr = step_q + 8'h1B;                       // 0x20 .. 0xFF
      // word = ((step-5) >> 3) + 1, lane = (step-5) & 7
      t_word = 5'((step_q - 8'd5) >> 3) + 5'd1;
      t_lane = 3'((step_q - 8'd5) & 8'd7);
    end else begin
      case (step_q)
        8'd229: begin t_addr = 8'h0F; t_word = 5'd29; t_lane = 3'd1; end
        8'd230: begin t_addr = 8'h18; t_word = 5'd29; t_lane = 3'd6; end
        8'd231: begin t_addr = 8'h19; t_word = 5'd30; t_lane = 3'd0; end                 // AMD
        8'd232: begin t_addr = 8'h19; t_word = 5'd30; t_lane = 3'd1; t_or80 = 1'b1; end  // PMD
        8'd233: begin t_addr = 8'h1B; t_word = 5'd29; t_lane = 3'd7; end
        8'd234, 8'd235, 8'd236, 8'd237, 8'd238, 8'd239, 8'd240, 8'd241: begin
          t_addr = 8'h08; t_word = 5'd30; t_is_kon = 1'b1;
          t_kon_ch = 3'(step_q - 8'd234);
          t_lane = {1'b1, t_kon_ch[2:1]};               // lanes 4..7 hold channel pairs
        end
        default: begin t_addr = 8'h00; t_word = 5'd30; t_lane = 3'd2; t_is_sel = 1'b1; end // 242 selector
      endcase
    end
  end

  logic [7:0] fetched;
  always_comb begin
    if (t_is_kon)
      fetched = {1'b0, (t_kon_ch[0] ? rd_byte[7:4] : rd_byte[3:0]), t_kon_ch};
    else if (t_or80)
      fetched = rd_byte | 8'h80;
    else
      fetched = rd_byte;
  end

  // ------------------------------------------------------------ sequencer
  wire reset_elapsed = (host_cnt_q >= 16'(RESET_HOST_EDGES)) & (cen_cnt_q >= 8'(RESET_CEN_EDGES));
  wire wait_expired  = (ncen_cnt_q >= 8'(WRITE_WAIT_PHI1));
  wire release_expired = (ncen_cnt_q >= 8'(2 * WRITE_WAIT_PHI1));
  wire commit_expired  = (ncen_cnt_q >= 8'(COMMIT_WAIT_PHI1));

  wire step_expired = (step_cen_q >= 10'(STEP_CEN_MAX));

  always_ff @(posedge clk) begin
    done_q  <= 1'b0;
    stuck_q <= 1'b0;
    st_prev_q <= st_q;
    if ((st_q == R_IDLE) | (st_q == R_FETCH) | (st_q == R_LEAD) |
        (st_q != st_prev_q & st_q == R_RELEASE) | (st_q != st_prev_q & st_q == R_DRAIN))
      step_cen_q <= 10'd0;
    else if (cen & ~step_expired)
      step_cen_q <= step_cen_q + 10'd1;
    if (rst | kill | ((st_q == R_IDLE) & start)) begin
      lead_on_q <= 1'b0; lead_q <= '0;
    end else if (lead_on_q & cen & ~lead_met)
      lead_q <= lead_q + 1'b1;
    if (rst | kill) begin
      st_q <= R_IDLE;
      step_q <= 8'd0;
      host_cnt_q <= 16'd0; cen_cnt_q <= 8'd0; ncen_cnt_q <= 8'd0;
    end else if ((st_q != R_IDLE) & (st_q != R_RESET) & step_expired) begin
      st_q <= R_IDLE;
      stuck_q <= 1'b1;
    end else begin
      case (st_q)
        R_IDLE: begin
          if (start) begin
            st_q <= R_RESET;
            step_q <= 8'd0;
            host_cnt_q <= 16'd0; cen_cnt_q <= 8'd0; ncen_cnt_q <= 8'd0;
          end
        end

        R_RESET: begin
          if (host_cnt_q != 16'hFFFF) host_cnt_q <= host_cnt_q + 16'd1;
          if (cen & (cen_cnt_q != 8'hFF)) cen_cnt_q <= cen_cnt_q + 8'd1;
          if (reset_elapsed) begin
            st_q <= R_RELEASE;
            ncen_cnt_q <= 8'd0;
            host_cnt_q <= 16'd0;
            mrst_seen_q <= 1'b0;
          end
        end

        R_RELEASE: begin
          // wait for the mirrored master reset to rise, then two more N edges
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (~mrst_seen_q) begin
            if (mrst_n) begin mrst_seen_q <= 1'b1; ncen_cnt_q <= 8'd0; end
            else if (release_expired) begin st_q <= R_IDLE; stuck_q <= 1'b1; end
          end else if (ncen_cnt_q >= 8'd2) begin
            st_q <= R_FETCH;
          end
        end

        R_FETCH:  st_q <= R_FETCH2;          // rd_word/rd_lane presented this cycle

        R_FETCH2: begin                       // rd_byte valid now
          addr_q   <= t_is_sel ? fetched : t_addr;   // the selector step strobes the saved address itself
          data_q   <= fetched;
          is_sel_q <= t_is_sel;
          ncen_cnt_q <= 8'd0;
          st_q <= R_APRE;
        end

        R_APRE: begin                         // wait until the address latch is free
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (mrst_n & ~lat_a & ~s1_a) begin st_q <= R_ASTROBE; host_cnt_q <= 16'd0; end
          else if (wait_expired) begin st_q <= R_IDLE; stuck_q <= 1'b1; end
        end

        R_ASTROBE: begin
          host_cnt_q <= host_cnt_q + 16'd1;
          if (host_cnt_q == 16'(STROBE_EDGES - 1)) begin st_q <= R_AWAIT; ncen_cnt_q <= 8'd0; end
        end

        R_AWAIT: begin                        // wait for capture (N1)
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (acc_a) begin
            ncen_cnt_q <= 8'd0;
            st_q <= is_sel_q ? R_DRAIN : R_DPRE;
          end else if (wait_expired) begin st_q <= R_IDLE; stuck_q <= 1'b1; end
        end

        R_DPRE: begin
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (mrst_n & ~lat_d & ~s1_d) begin st_q <= R_DSTROBE; host_cnt_q <= 16'd0; end
          else if (wait_expired) begin st_q <= R_IDLE; stuck_q <= 1'b1; end
        end

        R_DSTROBE: begin
          host_cnt_q <= host_cnt_q + 16'd1;
          if (host_cnt_q == 16'(STROBE_EDGES - 1)) begin st_q <= R_DWAIT; ncen_cnt_q <= 8'd0; end
        end

        R_DWAIT: begin
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (acc_d) begin
            ncen_cnt_q <= 8'd0;
            st_q <= R_COMMIT;
            // the captured 0x14 byte: a set run bit arms the lead from this edge
            if (t_is_tmr) begin lead_on_q <= |data_q[1:0]; lead_q <= '0; end
          end else if (wait_expired) begin st_q <= R_IDLE; stuck_q <= 1'b1; end
        end

        R_COMMIT: begin                       // wait until the byte reached its register slot
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (~img_pending) begin
            step_q <= step_q + 8'd1;
            st_q <= R_FETCH;
          end else if (commit_expired) begin st_q <= R_IDLE; stuck_q <= 1'b1; end
        end

        R_DRAIN: begin                        // DRAIN_PHI1 N edges after the selector capture
          if (ncen) ncen_cnt_q <= ncen_cnt_q + 8'd1;
          if (ncen_cnt_q >= 8'(DRAIN_PHI1)) begin
            step_q <= step_q + 8'd1;
            if (lead_on_q & ~lead_met) st_q <= R_LEAD;
            else begin st_q <= R_IDLE; done_q <= 1'b1; end
          end
        end

        R_LEAD: begin                         // pins idle, chip running on parent enables
          if (lead_met) begin st_q <= R_IDLE; done_q <= 1'b1; end
        end

        default: st_q <= R_IDLE;
      endcase
    end
  end

  // ------------------------------------------------------------ outputs
  assign rd_word = t_word;
  assign rd_lane = t_lane;
  assign ic_n    = (st_q != R_RESET);
  assign cs_n    = ~((st_q == R_ASTROBE) | (st_q == R_DSTROBE));
  assign wr_n    = cs_n;
  assign a0      = (st_q == R_DSTROBE);
  assign din     = (st_q == R_DSTROBE) ? data_q : addr_q;
  assign busy    = (st_q != R_IDLE);
  assign done    = done_q;
  assign stuck   = stuck_q;
  assign progress = step_q;
endmodule

// OPM state controller: one bounded response per request; seals images, validates restores, starts replay.
`timescale 1ns/1ps
module rzopm_ctl
  import rzopm_pkg::*;
#(
  parameter int CEN_SERVICE_MAX = 64,
  parameter int DRAIN_PHI1      = 36,
  parameter int STUCK_PHI1      = 96
)(
  input  logic        clk,
  input  logic        rst,
  // parent inputs
  input  logic        hold_cert,
  input  logic        parent_ic_n,
  input  logic        cpu_cs_n,
  input  logic        cpu_rd_n,
  input  logic        cpu_wr_n,
  // transport
  input  logic        sx_req_valid,
  output logic        sx_req_ready,
  input  logic [3:0]  sx_req_op,
  input  logic [5:0]  sx_req_index,
  input  logic [63:0] sx_req_data,
  output logic        sx_rsp_valid,
  input  logic        sx_rsp_ready,
  output logic [3:0]  sx_rsp_status,
  output logic [63:0] sx_rsp_data,
  // mirror
  input  logic        cen,
  input  logic        ncen,
  input  logic        mrst_n,
  input  logic        mir_idle,
  input  logic        img_pending,
  input  logic        dg_overlap,
  input  logic        dg_dropped,
  input  logic        dg_reaccept,
  // image read port and staging port
  output logic        img_rd_stage,
  output logic [4:0]  img_rd_word,
  output logic [2:0]  img_rd_lane,
  input  logic [7:0]  img_rd_byte,
  output logic        stg_we,
  output logic [4:0]  stg_word,
  output logic [2:0]  stg_lane,
  output logic [7:0]  stg_byte,
  // replay
  output logic        rp_start,
  output logic        rp_kill,
  input  logic        rp_done,
  input  logic        rp_stuck,
  input  logic [7:0]  rp_progress,
  // status
  output logic [2:0]  sx_phase,
  output logic        sx_owned,
  output logic        sx_muted,
  output logic [3:0]  sx_error,
  output logic [7:0]  sx_diag
);
  // ------------------------------------------------------------ state
  logic [2:0]  phase_q;
  logic        own_q, mute_q, done_q;
  logic [3:0]  err_q, res_q;
  logic [7:0]  diag_q;

  logic        rdy_q, rsp_v_q, rsp_is_read_q;
  logic [3:0]  rsp_st_q;
  logic [63:0] rsp_d_q;
  logic [4:0]  idx_q;
  logic [63:0] data_q;

  localparam logic [1:0] X_IDLE  = 2'd0;
  localparam logic [1:0] X_WRITE = 2'd1;
  localparam logic [1:0] X_SWEEP = 2'd2;    // READ or VALID sweep on behalf of a request
  logic [1:0]  xs_q;
  logic [2:0]  wlane_q;

  // sweep engine
  localparam logic [1:0] SW_READ  = 2'd0;
  localparam logic [1:0] SW_VALID = 2'd1;
  localparam logic [1:0] SW_SEAL  = 2'd2;
  logic        sw_active_q, sw_stage_q;
  logic [1:0]  sw_mode_q;
  logic [4:0]  sw_word_q, sw_last_q;
  logic [2:0]  sw_lane_q;
  logic        p1_v_q;
  logic [4:0]  p1_word_q;
  logic [2:0]  p1_lane_q;
  logic        fin_q;
  logic [63:0] acc_q;
  logic [15:0] vchk_q, hchk_q, chk_q;
  logic        vfail_q;
  logic [3:0]  vcode_q;
  logic        seal_started_q;

  logic [30:0] pres_q;

  logic [7:0]  drain_q, gap_q, mrst_low_q;
  logic [8:0]  stuck_q;          // parent enables spent in SAVE_DRAIN
  logic        cpu_wr_prev_q, mrst_prev_q;

  // ------------------------------------------------------------ helpers
  wire accept    = sx_req_valid & rdy_q;
  wire in_hold   = (phase_q == PH_SAVE_DRAIN) | (phase_q == PH_SAVE_READY) |
                   (phase_q == PH_STAGE) | (phase_q == PH_COMMIT);
  wire cpu_wr    = ~cpu_cs_n & ~cpu_wr_n;
  wire cpu_wr_new = cpu_wr & ~cpu_wr_prev_q;
  wire gap_err   = ~cen & (gap_q == 8'(CEN_SERVICE_MAX - 1));
  wire drained   = (phase_q == PH_SAVE_DRAIN) & mir_idle & ~img_pending & (drain_q >= 8'(DRAIN_PHI1)) & ~seal_started_q;

  // Encodes hold-time faults in priority order.
  wire ev_reset    = in_hold & ~parent_ic_n;
  wire ev_hold     = in_hold & ~hold_cert;
  wire ev_conflict = in_hold & (cpu_wr_new | ((phase_q != PH_COMMIT) & dg_reaccept));
  wire ev_gap      = ((phase_q == PH_SAVE_DRAIN) | (phase_q == PH_COMMIT)) & gap_err;
  wire ev_stuck    = ((phase_q == PH_SAVE_DRAIN) & (stuck_q >= 9'(2 * STUCK_PHI1))) |
                     ((phase_q == PH_COMMIT) & rp_stuck);
  wire ev_any      = ev_reset | ev_hold | ev_conflict | ev_gap | ev_stuck;
  logic [3:0] ev_code;
  always_comb begin
    if (ev_reset)         ev_code = ST_ERR_RESET;
    else if (ev_hold)     ev_code = ST_ERR_HOLD;
    else if (ev_conflict) ev_code = ST_ERR_CONFLICT;
    else if (ev_gap)      ev_code = ST_ERR_NO_ENABLE;
    else                  ev_code = ST_ERR_STUCK;
  end

  wire [63:0] status_word = {8'h00, SCHEMA_ID, 8'(IMAGE_WORDS), rp_progress, diag_q, res_q, err_q,
                             done_q, (phase_q == PH_SAVE_READY), hold_cert, mute_q, own_q, phase_q};

  // Validates the restore header lanes.
  logic hdr_bad;
  always_comb begin
    case (p1_lane_q)
      3'd0: hdr_bad = (img_rd_byte != SCHEMA_ID[7:0]);
      3'd1: hdr_bad = (img_rd_byte != SCHEMA_ID[15:8]);
      3'd2: hdr_bad = (img_rd_byte != 8'(IMAGE_WORDS));
      3'd4, 3'd5: hdr_bad = 1'b0;
      default: hdr_bad = (img_rd_byte != 8'h00);
    endcase
  end
  wire pad_bad = ((img_rd_byte & ~image_mask(p1_word_q, p1_lane_q)) != 8'h00);
  wire [15:0] lane_add = p1_lane_q[0] ? {img_rd_byte, 8'h00} : {8'h00, img_rd_byte};

  // ------------------------------------------------------------ main
  always_ff @(posedge clk) begin
    rp_start <= 1'b0;
    rp_kill  <= 1'b0;
    stg_we   <= 1'b0;
    fin_q    <= 1'b0;

    // sweep presentation pipeline (always running)
    p1_v_q    <= sw_active_q;
    p1_word_q <= sw_word_q;
    p1_lane_q <= sw_lane_q;

    cpu_wr_prev_q <= cpu_wr;
    mrst_prev_q   <= mrst_n;
    if (!mrst_n) begin
      if (mrst_low_q != 8'hFF) mrst_low_q <= mrst_low_q + 8'd1;
    end else mrst_low_q <= 8'd0;

    if (rst) begin
      phase_q <= PH_NORMAL; own_q <= 1'b0; mute_q <= 1'b0; done_q <= 1'b0;
      err_q <= ST_OK; res_q <= RES_NONE; diag_q <= 8'h00;
      rdy_q <= 1'b0; rsp_v_q <= 1'b0; rsp_is_read_q <= 1'b0; rsp_st_q <= ST_OK; rsp_d_q <= 64'h0;
      idx_q <= 5'd0; data_q <= 64'h0;
      xs_q <= X_IDLE; wlane_q <= 3'd0;
      sw_active_q <= 1'b0; sw_stage_q <= 1'b0; sw_mode_q <= SW_READ;
      sw_word_q <= 5'd0; sw_last_q <= 5'd0; sw_lane_q <= 3'd0;
      acc_q <= 64'h0; vchk_q <= 16'h0; hchk_q <= 16'h0; chk_q <= 16'h0;
      vfail_q <= 1'b0; vcode_q <= ST_OK; seal_started_q <= 1'b0;
      pres_q <= 31'h0;
      drain_q <= 8'd0; stuck_q <= 9'd0; gap_q <= 8'd0;
    end else begin
      // -------------------------------------------------- sticky diagnostics
      if (dg_overlap)  diag_q[DG_OVERLAP]  <= 1'b1;
      if (dg_dropped)  diag_q[DG_DROPPED]  <= 1'b1;
      if (dg_reaccept) diag_q[DG_REACCEPT] <= 1'b1;
      if (ev_conflict) diag_q[DG_CONFLICT] <= 1'b1;
      if (own_q & ~cpu_cs_n & ~cpu_rd_n) diag_q[DG_CPU_READ] <= 1'b1;
      if (mrst_n & ~mrst_prev_q & (mrst_low_q < 8'd64)) diag_q[DG_SHORT_RESET] <= 1'b1;
      if (ev_gap) diag_q[DG_ENABLE_GAP] <= 1'b1;

      // -------------------------------------------------- counters
      gap_q <= cen ? 8'd0 : ((gap_q == 8'(CEN_SERVICE_MAX - 1)) ? gap_q : gap_q + 8'd1);
      if (phase_q == PH_SAVE_DRAIN) begin
        if (~mir_idle) drain_q <= 8'd0;
        else if (ncen & (drain_q != 8'hFF)) drain_q <= drain_q + 8'd1;
        if (cen & (stuck_q != 9'h1FF)) stuck_q <= stuck_q + 9'd1;
      end else begin
        drain_q <= 8'd0; stuck_q <= 9'd0;
      end

      // -------------------------------------------------- sweep engine
      if (sw_active_q) begin
        if (sw_lane_q == 3'd7) begin
          sw_lane_q <= 3'd0;
          if (sw_word_q == sw_last_q) sw_active_q <= 1'b0;
          else sw_word_q <= sw_word_q + 5'd1;
        end else sw_lane_q <= sw_lane_q + 3'd1;
      end
      if (p1_v_q & ~vfail_q) begin
        case (sw_mode_q)
          SW_READ: acc_q[8*p1_lane_q +: 8] <= img_rd_byte;
          SW_SEAL: vchk_q <= vchk_q + lane_add;
          default: begin                                   // SW_VALID
            if (p1_word_q == 5'd0) begin
              if (p1_lane_q == 3'd4) hchk_q[7:0]  <= img_rd_byte;
              if (p1_lane_q == 3'd5) hchk_q[15:8] <= img_rd_byte;
              if (hdr_bad) begin vfail_q <= 1'b1; vcode_q <= ST_ERR_SCHEMA; sw_active_q <= 1'b0; end
            end else begin
              if (pad_bad) begin vfail_q <= 1'b1; vcode_q <= ST_ERR_PADDING; sw_active_q <= 1'b0; end
              vchk_q <= vchk_q + lane_add;
            end
          end
        endcase
      end
      if (p1_v_q & ~sw_active_q) fin_q <= 1'b1;            // last capture happened this edge

      // -------------------------------------------------- sweep completion
      if (fin_q) begin
        case (sw_mode_q)
          SW_READ: begin
            xs_q <= X_IDLE;
            rsp_v_q <= 1'b1; rsp_is_read_q <= 1'b1; rsp_d_q <= acc_q;
            rsp_st_q <= (phase_q == PH_SAVE_READY) ? ST_OK : ST_ERR_PHASE;
          end
          SW_SEAL: begin
            if (phase_q == PH_SAVE_DRAIN) begin
              chk_q <= vchk_q; phase_q <= PH_SAVE_READY; res_q <= RES_SEALED;
            end
          end
          default: begin                                   // SW_VALID
            xs_q <= X_IDLE;
            rsp_v_q <= 1'b1; rsp_is_read_q <= 1'b0;
            if (vfail_q)                      rsp_st_q <= vcode_q;
            else if (vchk_q != hchk_q)        rsp_st_q <= ST_ERR_CHECKSUM;
            else if (phase_q != PH_STAGE)     rsp_st_q <= ST_ERR_PHASE;
            else begin
              rsp_st_q <= ST_OK;
              phase_q <= PH_COMMIT; own_q <= 1'b1; mute_q <= 1'b1;
              rp_start <= 1'b1; gap_q <= 8'd0;
            end
          end
        endcase
      end

      // -------------------------------------------------- staging writes
      if (xs_q == X_WRITE) begin
        stg_we <= 1'b1;
        if (wlane_q == 3'd7) begin
          xs_q <= X_IDLE;
          if (phase_q == PH_STAGE) pres_q[idx_q] <= 1'b1;
          rsp_v_q <= 1'b1; rsp_is_read_q <= 1'b0;
          rsp_st_q <= (phase_q == PH_STAGE) ? ST_OK : ST_ERR_PHASE;
        end
        wlane_q <= wlane_q + 3'd1;
      end

      // -------------------------------------------------- seal start
      if (drained) begin
        seal_started_q <= 1'b1;
        sw_active_q <= 1'b1; sw_stage_q <= 1'b0; sw_mode_q <= SW_SEAL;
        sw_word_q <= 5'd1; sw_last_q <= 5'd30; sw_lane_q <= 3'd0;
        vchk_q <= 16'h0; vfail_q <= 1'b0;
      end

      // -------------------------------------------------- asynchronous events
      if (rp_done & (phase_q == PH_COMMIT)) begin
        phase_q <= PH_NORMAL; own_q <= 1'b0; mute_q <= 1'b0;
        done_q <= 1'b1; res_q <= RES_RESTORED;
      end
      if (ev_any) begin
        phase_q <= PH_ERROR; err_q <= ev_code; res_q <= RES_FAILED;
        if (phase_q == PH_COMMIT) rp_kill <= 1'b1;
      end

      // -------------------------------------------------- response handshake
      if (rsp_v_q & sx_rsp_ready) begin
        rsp_v_q <= 1'b0; rdy_q <= 1'b1;
      end
      if (~rdy_q & ~rsp_v_q & (xs_q == X_IDLE) & ~accept & ~fin_q) rdy_q <= 1'b1;

      // -------------------------------------------------- request acceptance
      if (accept) begin
        rdy_q <= 1'b0;
        idx_q <= sx_req_index[4:0];
        data_q <= sx_req_data;
        rsp_is_read_q <= 1'b0;
        case (sx_req_op)
          OP_STATUS: begin rsp_v_q <= 1'b1; rsp_st_q <= ST_OK; end

          OP_SAVE_BEGIN: begin
            rsp_v_q <= 1'b1;
            if (phase_q != PH_NORMAL)  rsp_st_q <= ST_ERR_PHASE;
            else if (~hold_cert)       rsp_st_q <= ST_ERR_HOLD;
            else begin
              rsp_st_q <= ST_OK;
              phase_q <= PH_SAVE_DRAIN; seal_started_q <= 1'b0;
              done_q <= 1'b0; res_q <= RES_NONE; gap_q <= 8'd0;
            end
          end

          OP_READ: begin
            if (phase_q != PH_SAVE_READY) begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_PHASE; end
            else if (sx_req_index >= 6'(IMAGE_WORDS)) begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_INDEX; end
            else if (sx_req_index == 6'd0) begin
              rsp_v_q <= 1'b1; rsp_is_read_q <= 1'b1; rsp_st_q <= ST_OK;
              rsp_d_q <= {16'h0000, chk_q, 8'h00, 8'(IMAGE_WORDS), SCHEMA_ID};
            end else begin
              xs_q <= X_SWEEP;
              sw_active_q <= 1'b1; sw_stage_q <= 1'b0; sw_mode_q <= SW_READ;
              sw_word_q <= sx_req_index[4:0]; sw_last_q <= sx_req_index[4:0]; sw_lane_q <= 3'd0;
              acc_q <= 64'h0; vfail_q <= 1'b0;
            end
          end

          OP_END: begin
            rsp_v_q <= 1'b1;
            if ((phase_q == PH_SAVE_DRAIN) | (phase_q == PH_SAVE_READY)) begin
              rsp_st_q <= ST_OK; phase_q <= PH_NORMAL;
            end else rsp_st_q <= ST_ERR_PHASE;
          end

          OP_RESTORE_BEGIN: begin
            rsp_v_q <= 1'b1;
            if (phase_q != PH_NORMAL)  rsp_st_q <= ST_ERR_PHASE;
            else if (~hold_cert)       rsp_st_q <= ST_ERR_HOLD;
            else begin
              rsp_st_q <= ST_OK;
              phase_q <= PH_STAGE; pres_q <= 31'h0;
              done_q <= 1'b0; res_q <= RES_NONE;
            end
          end

          OP_WRITE: begin
            if (phase_q != PH_STAGE) begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_PHASE; end
            else if (sx_req_index >= 6'(IMAGE_WORDS)) begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_INDEX; end
            else begin xs_q <= X_WRITE; wlane_q <= 3'd0; end
          end

          OP_COMMIT: begin
            if (phase_q != PH_STAGE) begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_PHASE; end
            else if (pres_q != {31{1'b1}}) begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_INCOMPLETE; end
            else begin
              xs_q <= X_SWEEP;
              sw_active_q <= 1'b1; sw_stage_q <= 1'b1; sw_mode_q <= SW_VALID;
              sw_word_q <= 5'd0; sw_last_q <= 5'd30; sw_lane_q <= 3'd0;
              vchk_q <= 16'h0; hchk_q <= 16'h0; vfail_q <= 1'b0; vcode_q <= ST_OK;
            end
          end

          OP_ABORT: begin
            rsp_v_q <= 1'b1;
            if ((phase_q == PH_STAGE) | (phase_q == PH_SAVE_DRAIN) | (phase_q == PH_SAVE_READY)) begin
              rsp_st_q <= ST_OK; phase_q <= PH_NORMAL;
            end else if (phase_q == PH_COMMIT) begin
              rsp_st_q <= ST_OK; phase_q <= PH_ERROR; err_q <= ST_ERR_ABORTED; res_q <= RES_FAILED;
              rp_kill <= 1'b1;
            end else rsp_st_q <= ST_ERR_PHASE;
          end

          OP_RECOVER: begin
            rsp_v_q <= 1'b1;
            if (phase_q == PH_ERROR) begin
              rsp_st_q <= ST_OK; phase_q <= PH_NORMAL;
              own_q <= 1'b0; mute_q <= 1'b0; err_q <= ST_OK; diag_q <= 8'h00;
            end else rsp_st_q <= ST_ERR_PHASE;
          end

          default: begin rsp_v_q <= 1'b1; rsp_st_q <= ST_ERR_OP; end
        endcase
      end
    end
  end

  // ------------------------------------------------------------ outputs
  assign sx_req_ready  = rdy_q;
  assign sx_rsp_valid  = rsp_v_q;
  assign sx_rsp_status = rsp_st_q;
  assign sx_rsp_data   = rsp_is_read_q ? rsp_d_q : status_word;
  assign img_rd_stage  = sw_stage_q;
  assign img_rd_word   = sw_word_q;
  assign img_rd_lane   = sw_lane_q;
  assign stg_word      = idx_q;
  assign stg_lane      = wlane_q;
  assign stg_byte      = data_q[8*wlane_q +: 8];
  assign sx_phase      = phase_q;
  assign sx_owned      = own_q;
  assign sx_muted      = mute_q;
  assign sx_error      = err_q;
  assign sx_diag       = diag_q;
endmodule

// IKAOPM with register-image save/restore; restore owns the chip pins and mutes output until done.

`timescale 1ns/1ps
module rzopm_top
  import rzopm_pkg::*;
#(
  parameter int CEN_SERVICE_MAX  = 64,
  parameter int RESET_HOST_EDGES = 256,
  parameter int RESET_CEN_EDGES  = 8,
  parameter int DRAIN_PHI1       = 36,
  parameter int STROBE_EDGES     = 4,
  parameter int WRITE_WAIT_PHI1  = 8,
  parameter int COMMIT_WAIT_PHI1 = 40,
  parameter int STEP_CEN_MAX     = 512,
  parameter int STUCK_PHI1       = 96,
  parameter int TIMER_LEAD_CEN   = 22716   // parent enables after timer start (0 = no lead)
)(
  input  logic        clk,
  input  logic        rst,
  // parent chip pins (chip polarity)
  input  logic        chip_cen_n,
  input  logic        chip_ic_n,
  input  logic        cpu_cs_n,
  input  logic        cpu_rd_n,
  input  logic        cpu_wr_n,
  input  logic        cpu_a0,
  input  logic [7:0]  cpu_din,
  output logic [7:0]  cpu_dout,
  output logic        cpu_dout_oe,
  output logic        chip_phi1,
  output logic        chip_ct1,
  output logic        chip_ct2,
  output logic        chip_irq_n,
  output logic        chip_sh1,
  output logic        chip_sh2,
  output logic        chip_so,
  output logic        snd_r_strobe,
  output logic        snd_l_strobe,
  output logic signed [15:0] snd_r,
  output logic signed [15:0] snd_l,
  output logic signed [15:0] snd_r_ex,
  output logic signed [15:0] snd_l_ex,
  // monitor observation
  output logic        mon_accept,
  output logic        mon_is_data,
  output logic [7:0]  mon_byte,
  output logic        mon_idle,
  // state transport
  input  logic        hold_cert,
  input  logic        sx_req_valid,
  output logic        sx_req_ready,
  input  logic [3:0]  sx_req_op,
  input  logic [5:0]  sx_req_index,
  input  logic [63:0] sx_req_data,
  output logic        sx_rsp_valid,
  input  logic        sx_rsp_ready,
  output logic [3:0]  sx_rsp_status,
  output logic [63:0] sx_rsp_data,
  output logic [2:0]  sx_phase,
  output logic        sx_owned,
  output logic        sx_muted,
  output logic [3:0]  sx_error,
  output logic [7:0]  sx_diag
);
  // ------------------------------------------------------------ pin ownership
  logic       own, mute;
  logic       rp_ic_n, rp_cs_n, rp_wr_n, rp_a0;
  logic [7:0] rp_din;

  wire        chip_cs_n_i = own ? rp_cs_n : cpu_cs_n;
  wire        chip_rd_n_i = own ? 1'b1    : cpu_rd_n;
  wire        chip_wr_n_i = own ? rp_wr_n : cpu_wr_n;
  wire        chip_a0_i   = own ? rp_a0   : cpu_a0;
  wire  [7:0] chip_din_i  = own ? rp_din  : cpu_din;
  wire        chip_ic_n_i = chip_ic_n & (own ? rp_ic_n : 1'b1);

  // ------------------------------------------------------------ OPM chip
  logic signed [15:0] c_r, c_l, c_r_ex, c_l_ex;

  IKAOPM #(
    .FULLY_SYNCHRONOUS (1),
    .FAST_RESET        (1),
    .USE_BRAM          (1)
  ) u_chip (
    .i_EMUCLK      (clk),
    .i_phiM_PCEN_n (chip_cen_n),
    .i_IC_n        (chip_ic_n_i),
    .o_phi1        (chip_phi1),
    .i_CS_n        (chip_cs_n_i),
    .i_RD_n        (chip_rd_n_i),
    .i_WR_n        (chip_wr_n_i),
    .i_A0          (chip_a0_i),
    .i_D           (chip_din_i),
    .o_D           (cpu_dout),
    .o_D_OE        (cpu_dout_oe),
    .o_CT2         (chip_ct2),
    .o_CT1         (chip_ct1),
    .o_IRQ_n       (chip_irq_n),
    .o_SH1         (chip_sh1),
    .o_SH2         (chip_sh2),
    .o_SO          (chip_so),
    .o_EMU_R_SAMPLE(snd_r_strobe),
    .o_EMU_R_EX    (c_r_ex),
    .o_EMU_R       (c_r),
    .o_EMU_L_SAMPLE(snd_l_strobe),
    .o_EMU_L_EX    (c_l_ex),
    .o_EMU_L       (c_l),
    .i_SS_HOLD     (1'b0), .i_SS_WE(1'b0), .i_SS_D(222'd0), .o_SS_Q(), .o_SS_TAP()  // RZ1: IK2's port idle in RZ's top
  );

  assign snd_r    = mute ? 16'sd0 : c_r;
  assign snd_l    = mute ? 16'sd0 : c_l;
  assign snd_r_ex = mute ? 16'sd0 : c_r_ex;
  assign snd_l_ex = mute ? 16'sd0 : c_l_ex;

  // ------------------------------------------------------------ mirrors
  logic cen, pcen, ncen, mrst_n;
  logic [4:0] slot;
  rzopm_cen_mirror u_cen (
    .clk(clk), .chip_cen_n(chip_cen_n), .chip_ic_n(chip_ic_n_i), .chip_phi1(chip_phi1),
    .cen(cen), .pcen(pcen), .ncen(ncen), .mrst_n(mrst_n), .slot(slot)
  );

  logic       accept, accept_is_data;
  logic [7:0] accept_byte;
  logic       lat_a, lat_d, s1_a, s1_d, in_flight, strobe, idle;
  logic       dg_overlap, dg_dropped, dg_reaccept;
  rzopm_bus_mirror u_bus (
    .clk(clk), .pcen(pcen), .ncen(ncen), .mrst_n(mrst_n),
    .chip_cs_n(chip_cs_n_i), .chip_wr_n(chip_wr_n_i), .chip_a0(chip_a0_i), .chip_din(chip_din_i),
    .accept(accept), .accept_is_data(accept_is_data), .accept_byte(accept_byte),
    .lat_a(lat_a), .lat_d(lat_d), .s1_a(s1_a), .s1_d(s1_d),
    .in_flight(in_flight), .strobe(strobe), .idle(idle),
    .dg_overlap(dg_overlap), .dg_dropped(dg_dropped), .dg_reaccept(dg_reaccept)
  );

  assign mon_accept  = accept;
  assign mon_is_data = accept_is_data;
  assign mon_byte    = accept_byte;
  assign mon_idle    = idle;

  // ------------------------------------------------------------ image store
  logic       ctl_rd_stage, stg_we, stg_lost, img_pending;
  logic [4:0] ctl_rd_word, rp_rd_word, stg_word;
  logic [2:0] ctl_rd_lane, rp_rd_lane, stg_lane;
  logic [7:0] rd_byte, stg_byte, selector;

  rzopm_image u_img (
    .clk(clk), .mrst_n(mrst_n), .ncen(ncen), .slot(slot),
    .accept(accept), .accept_is_data(accept_is_data), .accept_byte(accept_byte),
    .pending(img_pending),
    .rd_stage(own ? 1'b1 : ctl_rd_stage),
    .rd_word (own ? rp_rd_word : ctl_rd_word),
    .rd_lane (own ? rp_rd_lane : ctl_rd_lane),
    .rd_byte(rd_byte),
    .stg_we(stg_we), .stg_word(stg_word), .stg_lane(stg_lane), .stg_byte(stg_byte),
    .stg_lost(stg_lost), .selector(selector),
    .pst_we(1'b0), .pst_in(26'd0), .pst_out()                                     // RZ1: idle in RZ's top
  );

  // ------------------------------------------------------------ replay
  logic rp_start, rp_kill, rp_busy, rp_done, rp_stuck;
  logic [7:0] rp_progress;
  rzopm_replay #(
    .RESET_HOST_EDGES(RESET_HOST_EDGES), .RESET_CEN_EDGES(RESET_CEN_EDGES),
    .DRAIN_PHI1(DRAIN_PHI1), .STROBE_EDGES(STROBE_EDGES), .WRITE_WAIT_PHI1(WRITE_WAIT_PHI1),
    .COMMIT_WAIT_PHI1(COMMIT_WAIT_PHI1), .STEP_CEN_MAX(STEP_CEN_MAX), .TIMER_LEAD_CEN(TIMER_LEAD_CEN)
  ) u_rp (
    .clk(clk), .rst(rst), .start(rp_start), .kill(rp_kill),
    .cen(cen), .ncen(ncen), .mrst_n(mrst_n),
    .lat_a(lat_a), .lat_d(lat_d), .s1_a(s1_a), .s1_d(s1_d),
    .acc_a(accept & ~accept_is_data), .acc_d(accept & accept_is_data),
    .img_pending(img_pending),
    .rd_word(rp_rd_word), .rd_lane(rp_rd_lane), .rd_byte(rd_byte),
    .ic_n(rp_ic_n), .cs_n(rp_cs_n), .wr_n(rp_wr_n), .a0(rp_a0), .din(rp_din),
    .busy(rp_busy), .done(rp_done), .stuck(rp_stuck), .progress(rp_progress)
  );

  // ------------------------------------------------------------ controller
  rzopm_ctl #(
    .CEN_SERVICE_MAX(CEN_SERVICE_MAX), .DRAIN_PHI1(DRAIN_PHI1), .STUCK_PHI1(STUCK_PHI1)
  ) u_ctl (
    .clk(clk), .rst(rst),
    .hold_cert(hold_cert), .parent_ic_n(chip_ic_n),
    .cpu_cs_n(cpu_cs_n), .cpu_rd_n(cpu_rd_n), .cpu_wr_n(cpu_wr_n),
    .sx_req_valid(sx_req_valid), .sx_req_ready(sx_req_ready), .sx_req_op(sx_req_op),
    .sx_req_index(sx_req_index), .sx_req_data(sx_req_data),
    .sx_rsp_valid(sx_rsp_valid), .sx_rsp_ready(sx_rsp_ready),
    .sx_rsp_status(sx_rsp_status), .sx_rsp_data(sx_rsp_data),
    .cen(cen), .ncen(ncen), .mrst_n(mrst_n), .mir_idle(idle), .img_pending(img_pending),
    .dg_overlap(dg_overlap), .dg_dropped(dg_dropped), .dg_reaccept(dg_reaccept),
    .img_rd_stage(ctl_rd_stage), .img_rd_word(ctl_rd_word), .img_rd_lane(ctl_rd_lane), .img_rd_byte(rd_byte),
    .stg_we(stg_we), .stg_word(stg_word), .stg_lane(stg_lane), .stg_byte(stg_byte),
    .rp_start(rp_start), .rp_kill(rp_kill), .rp_done(rp_done), .rp_stuck(rp_stuck), .rp_progress(rp_progress),
    .sx_phase(sx_phase), .sx_owned(own), .sx_muted(mute), .sx_error(sx_error), .sx_diag(sx_diag)
  );

  assign sx_owned = own;
  assign sx_muted = mute;

  /* verilator lint_off UNUSEDSIGNAL */
  wire unused_ok = &{1'b0, in_flight, strobe, stg_lost, selector, rp_busy};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
