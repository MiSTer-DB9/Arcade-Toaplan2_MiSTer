// From MiSTer-devel/Arcade-RaizingMD_MiSTer b718fb0 rtl/video/raizing_gp.sv lines 1-845, TheJesusFish, GPL-3.0-or-later.
// Unmodified.
// SPDX-License-Identifier: GPL-3.0-or-later
// GP9001 CPU interface, VRAM, registers and frame epochs.

`timescale 1ns/1ps
/* verilator lint_off UNUSEDPARAM */
package rzgp_pkg;

  localparam int PROFILE_UNSUPPORTED = 0;
  localparam int PROFILE_GAREGGA     = 1;
  localparam int PROFILE_BATRIDER    = 2;
  localparam int PROFILE_BAKRAID     = 3;
  localparam int PROFILE_MAHOUDAI    = 4;  // Sorcer Striker
  localparam int PROFILE_KINGDMGP    = 5;  // Kingdom Grandprix

  function automatic bit profile_is_supported(input int id);
    return (id >= PROFILE_GAREGGA) && (id <= PROFILE_KINGDMGP);
  endfunction

  // All supported profiles use the same capture age constants.
  function automatic bit profile_is_measured(input int id);
    return (id == PROFILE_GAREGGA);
  endfunction

  // GP command offsets from word_offset[2:1]; bit 0 is an alias.
  localparam logic [1:0] OFF_POINTER = 2'd0;  // write: VRAM pointer; read: unhandled
  localparam logic [1:0] OFF_VRAM    = 2'd1;  // write/read: VRAM word, pointer +1
  localparam logic [1:0] OFF_SELECT  = 2'd2;  // write: register select; read: unhandled
  localparam logic [1:0] OFF_DATA    = 2'd3;  // write: register data; read: status

  localparam logic [15:0] UNHANDLED_READ_DATA = 16'hFFFF; // read of an unhandled offset
  localparam logic [15:0] FAULT_READ_DATA     = 16'hFFFF; // read data of a faulted request

  // The raw selector keeps bits 6:4 but the register decode ignores them.
  localparam int REG_TM0_X = 0;
  localparam int REG_TM0_Y = 1;
  localparam int REG_TM1_X = 2;
  localparam int REG_TM1_Y = 3;
  localparam int REG_TM2_X = 4;
  localparam int REG_TM2_Y = 5;
  localparam int REG_SP_X  = 6;
  localparam int REG_SP_Y  = 7;
  localparam int REG_CTRL_0E = 14; // video interrupt acknowledge, same as 0x0F
  localparam int REG_CTRL_0F = 15; // video interrupt acknowledge

  localparam int VRAM_WORDS_TOTAL   = 'h1C00;  // canonical words 0..0x1bff
  localparam int TILE_REGION_WORDS  = 'h0800;  // 1024 attribute/code pairs
  localparam int SPRITE_WORDS       = 'h0400;  // 256 entries x 4 words
  localparam int SPRITE_BASE_WORD   = 'h1800;
  localparam int SPRITE_MIRROR_WORD = 'h1C00;  // ..0x1fff mirrors 0x1800..0x1bff
  localparam int POINTER_DECODE_BITS = 13;       // pointer[12:0] addresses VRAM

  localparam int POLICY_DESCRIPTOR_AGE   = 2;  // sprite descriptor captures of delay
  localparam int POLICY_SPR_SCROLL_Y_AGE = 1;  // sprite Y-scroll captures of delay
  localparam int POLICY_SPR_SCROLL_X_AGE = 0;  // sprite X scroll is live
  localparam int GEN_SLOTS               = 3;  // 2 retained generations + 1 landing slot
  localparam int GEN_ENTRIES             = 256;
  localparam int GEN_SLOT_ADDR_BITS      = 10; // {slot[1:0], entry[7:0]}

  // State-access regions and region 0 register indices.
  localparam logic [3:0] ST_REGION_REGS = 4'd0;
  localparam logic [3:0] ST_REGION_VRAM = 4'd1;
  localparam logic [3:0] ST_REGION_GEN  = 4'd2;

  localparam int ST_REG_POINTER   = 0;
  localparam int ST_REG_SELECT    = 1;
  localparam int ST_REG_YVIEW     = 2;  // [15:0] value, [16] valid
  localparam int ST_REG_GENBOOK   = 3;  // [1:0] prev, [3:2] latest, [5:4] free, [21:6] capture_seq
  localparam int ST_REG_SLOT0     = 4;  // [15:0] seq, [16] valid, [17] collided
  localparam int ST_REG_SLOT1     = 5;
  localparam int ST_REG_SLOT2     = 6;
  localparam int ST_REG_COUNTERS  = 7;  // read-only diagnostics
  localparam int ST_REG_SCROLL0   = 16; // 16..31: [15:0] value, [16] flip, [17] written

  localparam logic [1:0] ST_ERR_NONE      = 2'd0;
  localparam logic [1:0] ST_ERR_OWNERSHIP = 2'd1; // owner not quiesced
  localparam logic [1:0] ST_ERR_RANGE     = 2'd2; // bad region/index or read-only

endpackage
/* verilator lint_on UNUSEDPARAM */

// RAM with registered read/write port A and read-only port B; old data on collision, zero at power-up only.
`timescale 1ns/1ps
module rzgp_tdp_ram #(
  parameter int AW = 10,
  parameter int DW = 16
) (
  input  logic          clk,
  // Port A: read/write, output register loads only when a_en is high
  input  logic          a_en,
  input  logic          a_we,
  input  logic [AW-1:0] a_addr,
  input  logic [DW-1:0] a_wdata,
  output logic [DW-1:0] a_q,
  // Port B: read-only, output register loads only when b_en is high
  input  logic          b_en,
  input  logic [AW-1:0] b_addr,
  output logic [DW-1:0] b_q
);

  logic [DW-1:0] mem [0:(1<<AW)-1];

  initial begin
    for (int i = 0; i < (1<<AW); i++) mem[i] = '0;
  end

  always @(posedge clk) begin
    if (a_we) mem[a_addr] <= a_wdata;
    if (a_en) a_q <= mem[a_addr];
  end

  always_ff @(posedge clk) begin
    if (b_en) b_q <= mem[b_addr];
  end

endmodule

// Simple dual-port RAM with registered read; old data on collision, zero at power-up.
`timescale 1ns/1ps
module rzgp_sdp_ram #(
  parameter int AW    = 10,
  parameter int DW    = 64,
  parameter int DEPTH = 768
) (
  input  logic          clk,
  input  logic          w_en,
  input  logic [AW-1:0] w_addr,
  input  logic [DW-1:0] w_data,
  input  logic          r_en,
  input  logic [AW-1:0] r_addr,
  output logic [DW-1:0] r_q
);

  logic [DW-1:0] mem [0:DEPTH-1];

  initial begin
    for (int i = 0; i < DEPTH; i++) mem[i] = '0;
  end

  always @(posedge clk) begin
    if (w_en) mem[w_addr] <= w_data;
  end

  always_ff @(posedge clk) begin
    if (r_en) r_q <= mem[r_addr];
  end

endmodule

// GP VRAM: three 0x800-word tile maps (attr even, code odd) and 256 four-word sprite entries at 0x1800.
`timescale 1ns/1ps
module rzgp_vram (
  input  logic        clk,
  input  logic        rst,             // resets valid flags only; RAM contents persist
  // Port A (CPU command owner, or state access while quiesced)
  input  logic        a_en,
  input  logic        a_we,
  input  logic [12:0] a_addr,
  input  logic [15:0] a_wdata,
  output logic [15:0] a_rdata,
  output logic        a_sprite_write,   // pulse: this cycle writes the sprite region
  // Renderer tile descriptor services, one per plane; pair = {attr, code}, valid the next cycle
  input  logic        t0_en,
  input  logic [9:0]  t0_idx,
  output logic [31:0] t0_pair,
  output logic        t0_valid,
  input  logic        t1_en,
  input  logic [9:0]  t1_idx,
  output logic [31:0] t1_pair,
  output logic        t1_valid,
  input  logic        t2_en,
  input  logic [9:0]  t2_idx,
  output logic [31:0] t2_pair,
  output logic        t2_valid,
  // Sprite entry read service for the capture copy engine; data = {w3, w2, w1, w0}
  input  logic        s_en,
  input  logic [7:0]  s_entry,
  output logic [63:0] s_data,
  output logic        s_valid
);

  // ----- port A decode -------------------------------------------------
  logic [1:0] a_region;      // 0..2 tile, 3 sprite
  logic       a_is_sprite;
  logic       a_tile_bank;   // 0 attr (even), 1 code (odd)
  logic [9:0] a_tile_idx;
  logic [7:0] a_spr_entry;
  logic [1:0] a_spr_word;

  always_comb begin
    a_region    = a_addr[12:11];
    a_is_sprite = (a_region == 2'd3);
    a_tile_bank = a_addr[0];
    a_tile_idx  = a_addr[10:1];
    a_spr_entry = a_addr[9:2];   // bit 10 ignored: 0x1c00..0x1fff mirror
    a_spr_word  = a_addr[1:0];
    a_sprite_write = a_we & a_is_sprite;
  end

  // ----- tile banks ----------------------------------------------------
  logic [15:0] tile_a_q [0:2][0:1];
  logic [15:0] tile_b_q [0:2][0:1];
  logic        tile_a_en [0:2][0:1];
  logic        tile_a_we [0:2][0:1];
  logic        tile_b_en [0:2];
  logic [9:0]  tile_b_idx [0:2];

  always_comb begin
    tile_b_en[0]  = t0_en;  tile_b_idx[0] = t0_idx;
    tile_b_en[1]  = t1_en;  tile_b_idx[1] = t1_idx;
    tile_b_en[2]  = t2_en;  tile_b_idx[2] = t2_idx;
    for (int r = 0; r < 3; r++) begin
      for (int b = 0; b < 2; b++) begin
        tile_a_en[r][b] = a_en & ~a_is_sprite & (a_region == 2'(r)) & (a_tile_bank == 1'(b));
        tile_a_we[r][b] = a_we & ~a_is_sprite & (a_region == 2'(r)) & (a_tile_bank == 1'(b));
      end
    end
  end

  genvar gr, gb;
  generate
    for (gr = 0; gr < 3; gr++) begin : g_region
      for (gb = 0; gb < 2; gb++) begin : g_bank
        rzgp_tdp_ram #(.AW(10), .DW(16)) u_tile (
          .clk     (clk),
          .a_en    (tile_a_en[gr][gb]),
          .a_we    (tile_a_we[gr][gb]),
          .a_addr  (a_tile_idx),
          .a_wdata (a_wdata),
          .a_q     (tile_a_q[gr][gb]),
          .b_en    (tile_b_en[gr]),
          .b_addr  (tile_b_idx[gr]),
          .b_q     (tile_b_q[gr][gb])
        );
      end
    end
  endgenerate

  // ----- sprite banks --------------------------------------------------
  logic [15:0] spr_a_q [0:3];
  logic [15:0] spr_b_q [0:3];
  logic        spr_a_en [0:3];
  logic        spr_a_we [0:3];

  always_comb begin
    for (int w = 0; w < 4; w++) begin
      spr_a_en[w] = a_en & a_is_sprite & (a_spr_word == 2'(w));
      spr_a_we[w] = a_we & a_is_sprite & (a_spr_word == 2'(w));
    end
  end

  genvar gw;
  generate
    for (gw = 0; gw < 4; gw++) begin : g_sprbank
      rzgp_tdp_ram #(.AW(8), .DW(16)) u_spr (
        .clk     (clk),
        .a_en    (spr_a_en[gw]),
        .a_we    (spr_a_we[gw]),
        .a_addr  (a_spr_entry),
        .a_wdata (a_wdata),
        .a_q     (spr_a_q[gw]),
        .b_en    (s_en),
        .b_addr  (s_entry),
        .b_q     (spr_b_q[gw])
      );
    end
  endgenerate

  // ----- port A read-data mux (select registered with the read) -------
  logic       rd_is_sprite_q;
  logic [1:0] rd_region_q;
  logic       rd_bank_q;
  logic [1:0] rd_word_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      rd_is_sprite_q <= 1'b0;
      rd_region_q    <= 2'd0;
      rd_bank_q      <= 1'b0;
      rd_word_q      <= 2'd0;
    end else if (a_en) begin
      rd_is_sprite_q <= a_is_sprite;
      rd_region_q    <= a_region;
      rd_bank_q      <= a_tile_bank;
      rd_word_q      <= a_spr_word;
    end
  end

  always_comb begin
    if (rd_is_sprite_q) a_rdata = spr_a_q[rd_word_q];
    else                a_rdata = tile_a_q[rd_region_q][rd_bank_q];
  end

  // ----- renderer outputs ----------------------------------------------
  always_comb begin
    t0_pair = {tile_b_q[0][0], tile_b_q[0][1]};
    t1_pair = {tile_b_q[1][0], tile_b_q[1][1]};
    t2_pair = {tile_b_q[2][0], tile_b_q[2][1]};
    s_data  = {spr_b_q[3], spr_b_q[2], spr_b_q[1], spr_b_q[0]};
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      t0_valid <= 1'b0;
      t1_valid <= 1'b0;
      t2_valid <= 1'b0;
      s_valid  <= 1'b0;
    end else begin
      t0_valid <= t0_en;
      t1_valid <= t1_en;
      t2_valid <= t2_en;
      s_valid  <= s_en;
    end
  end

endmodule

// GP command owner: one request at a time, response on the next edge, held until accepted.
`timescale 1ns/1ps
module rzgp_cmd
  import rzgp_pkg::*;
(
  input  logic        clk,
  input  logic        rst,
  input  logic        profile_ok,
  // ---- CPU request ----
  input  logic        req_valid,
  output logic        req_ready,
  input  logic        req_write,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [2:0]  req_offset,   // bit 0 is an address alias
  /* verilator lint_on UNUSEDSIGNAL */
  input  logic [15:0] req_data,     // the 16 data wires, not a merged value
  input  logic [1:0]  req_lanes,    // [1] = D15:8 (even/upper), [0] = D7:0 (odd/lower)
  input  logic [7:0]  req_tag,
  // ---- CPU response ----
  output logic        rsp_valid,
  input  logic        rsp_ready,
  output logic [15:0] rsp_data,
  output logic        rsp_fault,
  output logic [7:0]  rsp_tag,
  // ---- external status / interrupt ack ----
  input  logic [15:0] status_word,  // supplied by the status/IRQ timing owner
  output logic        irq_ack,      // one-cycle pulse per accepted ack write
  // ---- VRAM port A (muxed with the state port at the top) ----
  output logic        va_en,
  output logic        va_we,
  output logic [12:0] va_addr,
  output logic [15:0] va_wdata,
  input  logic [15:0] va_rdata,
  // ---- quiesce ----
  input  logic        quiesce_req,
  output logic        cmd_idle,     // no accepted command outstanding
  // ---- live register views ----
  output logic [15:0]  voffs,
  output logic [15:0]  sel_raw,
  output logic [255:0] reg_raw_flat, // [16*i +: 16] = raw register i
  output logic [15:0]  reg_flip,     // selector bit 7 at the last write to i
  output logic [15:0]  reg_written,  // register i written since reset
  // ---- state restore (driven only while quiesced) ----
  input  logic        st_reg_we,
  input  logic [4:0]  st_reg_idx,    // 0 pointer, 1 selector, 16..31 registers
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [31:0] st_reg_wdata   // [15:0] value, [16] flip, [17] written
  /* verilator lint_on UNUSEDSIGNAL */
);

  function automatic logic [15:0] merge_lanes(input logic [15:0] old_v,
                                              input logic [15:0] new_v,
                                              input logic [1:0]  lanes);
    merge_lanes = {lanes[1] ? new_v[15:8] : old_v[15:8],
                   lanes[0] ? new_v[7:0]  : old_v[7:0]};
  endfunction

  logic        req_ready_q;
  logic        busy_q;          // == response outstanding
  logic [15:0] voffs_q;
  logic [15:0] sel_raw_q;
  logic [15:0] reg_raw_q [0:15];
  logic [15:0] reg_flip_q;
  logic [15:0] reg_written_q;
  logic [15:0] rsp_data_q;
  logic        rsp_src_vram_q;
  logic        rsp_fault_q;
  logic [7:0]  rsp_tag_q;
  logic        irq_ack_q;

  // decode of the request presented this cycle

  logic        accept;
  logic        fault;
  logic [1:0]  op;
  logic        do_pointer_w, do_vram_w, do_vram_r, do_select_w, do_data_w, do_status_r, do_unhandled_r;
  logic [3:0]  sel_idx;
  logic        busy_d;

  always_comb begin
    accept  = req_valid & req_ready_q & ~rst;
    fault   = (req_lanes == 2'b00) | ~profile_ok;
    op      = req_offset[2:1];                 // bit 0 is an address alias
    sel_idx = sel_raw_q[3:0];                   // The selector decode ignores bits 6:4.
    do_pointer_w   = accept & ~fault &  req_write & (op == OFF_POINTER);
    do_vram_w      = accept & ~fault &  req_write & (op == OFF_VRAM);
    do_vram_r      = accept & ~fault & ~req_write & (op == OFF_VRAM);
    do_select_w    = accept & ~fault &  req_write & (op == OFF_SELECT);
    do_data_w      = accept & ~fault &  req_write & (op == OFF_DATA);
    do_status_r    = accept & ~fault & ~req_write & (op == OFF_DATA);
    do_unhandled_r = accept & ~fault & ~req_write & ((op == OFF_POINTER) | (op == OFF_SELECT));
    busy_d  = accept | (busy_q & ~rsp_ready);   // cleared by the response handshake
  end

  // A VRAM write stores the full data word when any byte lane is enabled.
  always_comb begin
    va_en    = do_vram_r;
    va_we    = do_vram_w;
    va_addr  = voffs_q[POINTER_DECODE_BITS-1:0];
    va_wdata = req_data;
  end

  // admission / response bookkeeping

  always_ff @(posedge clk) begin
    if (rst) begin
      busy_q      <= 1'b0;
      req_ready_q <= 1'b0;
    end else begin
      busy_q      <= busy_d;
      req_ready_q <= ~quiesce_req & ~busy_d;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      rsp_data_q     <= '0;
      rsp_src_vram_q <= 1'b0;
      rsp_fault_q    <= 1'b0;
      rsp_tag_q      <= '0;
    end else if (accept) begin
      rsp_tag_q      <= req_tag;
      rsp_fault_q    <= fault;
      rsp_src_vram_q <= do_vram_r;
      if (fault)             rsp_data_q <= FAULT_READ_DATA;
      else if (do_status_r)  rsp_data_q <= status_word;        // status sampled at accept
      else if (do_unhandled_r) rsp_data_q <= UNHANDLED_READ_DATA;
      else                   rsp_data_q <= 16'h0000;           // writes / vram (unused)
    end
  end

  always_comb begin
    req_ready = req_ready_q;
    rsp_valid = busy_q;
    rsp_fault = rsp_fault_q;
    rsp_tag   = rsp_tag_q;
    rsp_data  = rsp_src_vram_q ? va_rdata : rsp_data_q;
    cmd_idle  = ~busy_q;
    irq_ack   = irq_ack_q;
  end

  // The 16-bit pointer advances once per accepted VRAM read or write.
  always_ff @(posedge clk) begin
    if (rst)                                           voffs_q <= '0;
    else if (st_reg_we && st_reg_idx == 5'(ST_REG_POINTER)) voffs_q <= st_reg_wdata[15:0];
    else if (do_pointer_w)                             voffs_q <= merge_lanes(voffs_q, req_data, req_lanes);
    else if (do_vram_w | do_vram_r)                    voffs_q <= voffs_q + 16'd1;
  end

  // Merges enabled selector bytes without rewriting the stored scroll controls.
  always_ff @(posedge clk) begin
    if (rst)                                            sel_raw_q <= '0;
    else if (st_reg_we && st_reg_idx == 5'(ST_REG_SELECT)) sel_raw_q <= st_reg_wdata[15:0];
    else if (do_select_w)                               sel_raw_q <= merge_lanes(sel_raw_q, req_data, req_lanes);
  end

  // sixteen raw scroll/control words with per-register flip metadata
  genvar gi;
  generate
    for (gi = 0; gi < 16; gi++) begin : g_reg
      always_ff @(posedge clk) begin
        if (rst) begin
          reg_raw_q[gi]     <= '0;
          reg_flip_q[gi]    <= 1'b0;
          reg_written_q[gi] <= 1'b0;
        end else if (st_reg_we && st_reg_idx == 5'(ST_REG_SCROLL0 + gi)) begin
          reg_raw_q[gi]     <= st_reg_wdata[15:0];
          reg_flip_q[gi]    <= st_reg_wdata[16];
          reg_written_q[gi] <= st_reg_wdata[17];
        end else if (do_data_w && sel_idx == 4'(gi)) begin
          reg_raw_q[gi]     <= merge_lanes(reg_raw_q[gi], req_data, req_lanes);
          reg_flip_q[gi]    <= sel_raw_q[7];
          reg_written_q[gi] <= 1'b1;
        end
      end
      always_comb reg_raw_flat[16*gi +: 16] = reg_raw_q[gi];
    end
  endgenerate

  // A write with selector 0x0E or 0x0F pulses the video interrupt acknowledge.
  always_ff @(posedge clk) begin
    if (rst) irq_ack_q <= 1'b0;
    else     irq_ack_q <= do_data_w & ((sel_idx == 4'(REG_CTRL_0E)) | (sel_idx == 4'(REG_CTRL_0F)));
  end

  always_comb begin
    voffs       = voffs_q;
    sel_raw     = sel_raw_q;
    reg_flip    = reg_flip_q;
    reg_written = reg_written_q;
  end

endmodule

// Copies live sprite entries into rotating generation slots; jobs read the previous generation and latest Y view.
`timescale 1ns/1ps
module rzgp_epoch
  import rzgp_pkg::*;
(
  input  logic        clk,
  input  logic        rst,
  input  logic        capture_event,     // from the status/IRQ timing owner
  input  logic        quiesce_req,
  input  logic        st_mode,           // quiesced: state port owns the slot RAM
  // live sprite RAM read port (rzgp_vram port B of the sprite banks)
  output logic        sc_en,
  output logic [7:0]  sc_entry,
  input  logic [63:0] sc_data,
  input  logic        live_sprite_write, // pulse: a CPU/state write hit the sprite region
  input  logic [15:0] spr_scroll_y_live, // raw register 7
  // renderer job ownership
  input  logic        job_acquire,
  input  logic        job_release,
  output logic        job_held,
  output logic        job_gen_valid,
  output logic [15:0] job_gen_seq,
  output logic        job_gen_collided,
  output logic        job_acq_refused,
  output logic [15:0] job_spr_scroll_y,
  output logic        job_spr_scroll_y_valid,
  output logic [15:0] spr_scroll_y_view,
  output logic        spr_scroll_y_view_valid,
  // sprite descriptor read service (held generation)
  input  logic        spr_rd_en,
  input  logic [7:0]  spr_rd_index,
  output logic [63:0] spr_rd_entry,
  output logic        spr_rd_valid,
  output logic        spr_rd_gen_valid,
  output logic [15:0] spr_rd_gen_seq,
  // capture status
  output logic        capture_busy,
  output logic        capture_pending,
  output logic        capture_done,
  output logic [15:0] capture_seq,
  output logic [15:0] cnt_deferred,
  output logic [15:0] cnt_overrun,
  output logic [15:0] cnt_collision,
  output logic [15:0] cnt_ignored,
  output logic        epoch_idle,
  // state access (driven only while quiesced)
  input  logic        st_gen_we,
  input  logic        st_gen_rd_en,
  input  logic [9:0]  st_gen_addr,       // {slot[1:0], entry[7:0]}
  input  logic [63:0] st_gen_wdata,
  input  logic        bk_we,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [63:0] bk_wdata,      // [21:0] used; upper bits reserved
  /* verilator lint_on UNUSEDSIGNAL */
  output logic [63:0] bk_rdata,
  input  logic        slot_we,
  input  logic [1:0]  slot_we_idx,
  input  logic [17:0] slot_wdata,
  output logic [17:0] slot_meta0,
  output logic [17:0] slot_meta1,
  output logic [17:0] slot_meta2,
  input  logic        yview_we,
  input  logic [16:0] yview_wdata
);

  // bookkeeping
  logic [1:0]  role_prev_q, role_latest_q, role_free_q;
  logic        slot_valid_q [0:2];
  logic [15:0] slot_seq_q   [0:2];
  logic        slot_coll_q  [0:2];
  logic [15:0] capture_seq_q;
  logic [15:0] y_view_q;
  logic        y_view_valid_q;
  logic [15:0] y_pending_q;

  // copy engine
  logic        copy_active_q;
  logic [8:0]  copy_idx_q;       // 0..256
  logic [1:0]  copy_slot_q;
  logic        copy_coll_q;
  logic        pending_q;        // deferred capture waiting for a free slot
  logic        done_q;

  // job
  logic        held_q;
  logic [1:0]  held_slot_q;
  logic        job_gen_valid_q, job_gen_coll_q;
  logic [15:0] job_gen_seq_q;
  logic [15:0] job_y_q;
  logic        job_y_valid_q;
  logic        refused_q;

  // counters
  logic [15:0] cnt_deferred_q, cnt_overrun_q, cnt_collision_q, cnt_ignored_q;

  // capture decision
  logic free_held, can_start, start_now, defer_now, overrun_now, ignored_now, pending_start, start, finish;

  always_comb begin
    free_held     = held_q & (held_slot_q == role_free_q);
    can_start     = ~copy_active_q & ~free_held;
    ignored_now   = capture_event & quiesce_req;
    overrun_now   = capture_event & ~quiesce_req & (copy_active_q | pending_q);
    start_now     = capture_event & ~quiesce_req & ~copy_active_q & ~pending_q & can_start;
    defer_now     = capture_event & ~quiesce_req & ~copy_active_q & ~pending_q & ~can_start;
    pending_start = pending_q & can_start;
    start         = start_now | pending_start;
    finish        = copy_active_q & (copy_idx_q == 9'd256);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      pending_q <= 1'b0;
    end else if (defer_now) begin
      pending_q <= 1'b1;
    end else if (pending_start) begin
      pending_q <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      copy_active_q <= 1'b0;
      copy_idx_q    <= '0;
      copy_slot_q   <= 2'd0;
      copy_coll_q   <= 1'b0;
      y_pending_q   <= '0;
    end else if (start) begin
      copy_active_q <= 1'b1;
      copy_idx_q    <= '0;
      copy_slot_q   <= role_free_q;
      copy_coll_q   <= 1'b0;
      y_pending_q   <= spr_scroll_y_live;   // Y view sampled at capture start
    end else if (copy_active_q) begin
      if (finish) copy_active_q <= 1'b0;
      else        copy_idx_q    <= copy_idx_q + 9'd1;
      if (live_sprite_write) copy_coll_q <= 1'b1;
    end
  end

  // live sprite RAM read: entries 0..255 presented on consecutive cycles
  always_comb begin
    sc_en    = copy_active_q & (copy_idx_q != 9'd256);
    sc_entry = copy_idx_q[7:0];
  end

  // publication (rotation) at completion
  always_ff @(posedge clk) begin
    if (rst) begin
      role_prev_q   <= 2'd0;
      role_latest_q <= 2'd1;
      role_free_q   <= 2'd2;
      capture_seq_q <= '0;
      y_view_q      <= '0;
      y_view_valid_q<= 1'b0;
      done_q        <= 1'b0;
    end else begin
      done_q <= finish;
      if (bk_we) begin
        role_prev_q   <= bk_wdata[1:0];
        role_latest_q <= bk_wdata[3:2];
        role_free_q   <= bk_wdata[5:4];
        capture_seq_q <= bk_wdata[21:6];
      end else if (finish) begin
        role_latest_q <= copy_slot_q;
        role_prev_q   <= role_latest_q;
        role_free_q   <= role_prev_q;
        capture_seq_q <= capture_seq_q + 16'd1;
      end
      if (yview_we) begin
        y_view_q       <= yview_wdata[15:0];
        y_view_valid_q <= yview_wdata[16];
      end else if (finish) begin
        y_view_q       <= y_pending_q;
        y_view_valid_q <= 1'b1;
      end
    end
  end

  genvar gs;
  generate
    for (gs = 0; gs < 3; gs++) begin : g_slot
      always_ff @(posedge clk) begin
        if (rst) begin
          slot_valid_q[gs] <= 1'b0;
          slot_seq_q[gs]   <= '0;
          slot_coll_q[gs]  <= 1'b0;
        end else if (slot_we && slot_we_idx == 2'(gs)) begin
          slot_seq_q[gs]   <= slot_wdata[15:0];
          slot_valid_q[gs] <= slot_wdata[16];
          slot_coll_q[gs]  <= slot_wdata[17];
        end else if (start && role_free_q == 2'(gs)) begin
          slot_valid_q[gs] <= 1'b0;             // landing slot is not retained while filling
        end else if (finish && copy_slot_q == 2'(gs)) begin
          slot_valid_q[gs] <= 1'b1;
          slot_seq_q[gs]   <= capture_seq_q + 16'd1;
          slot_coll_q[gs]  <= copy_coll_q | live_sprite_write;
        end
      end
    end
  endgenerate

  // renderer job ownership
  logic grant;
  always_comb begin
    grant = job_acquire & ~quiesce_req & (~held_q | job_release);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      held_q          <= 1'b0;
      held_slot_q     <= 2'd0;
      job_gen_valid_q <= 1'b0;
      job_gen_seq_q   <= '0;
      job_gen_coll_q  <= 1'b0;
      job_y_q         <= '0;
      job_y_valid_q   <= 1'b0;
      refused_q       <= 1'b0;
    end else begin
      refused_q <= job_acquire & ~grant;
      if (grant) begin
        held_q          <= 1'b1;
        held_slot_q     <= role_prev_q;
        job_gen_valid_q <= slot_valid_q[role_prev_q];
        job_gen_seq_q   <= slot_seq_q[role_prev_q];
        job_gen_coll_q  <= slot_coll_q[role_prev_q];
        job_y_q         <= y_view_q;
        job_y_valid_q   <= y_view_valid_q;
      end else if (job_release & held_q) begin
        held_q <= 1'b0;
      end
    end
  end

  // generation store: 3 slots x 256 entries x 64 bits
  logic        w_en;
  logic [9:0]  w_addr;
  logic [63:0] w_data;
  logic        r_en;
  logic [9:0]  r_addr;
  logic [1:0]  rd_slot;
  logic        copy_w_en;
  logic [7:0]  copy_w_entry;

  always_comb begin
    copy_w_en    = copy_active_q & (copy_idx_q != 9'd0);
    copy_w_entry = copy_idx_q[7:0] - 8'd1;
    rd_slot      = held_q ? held_slot_q : role_prev_q;
    if (st_mode) begin
      w_en   = st_gen_we;
      w_addr = st_gen_addr;
      w_data = st_gen_wdata;
      r_en   = st_gen_rd_en;
      r_addr = st_gen_addr;
    end else begin
      w_en   = copy_w_en;
      w_addr = {copy_slot_q, copy_w_entry};
      w_data = sc_data;
      r_en   = spr_rd_en;
      r_addr = {rd_slot, spr_rd_index};
    end
  end

  rzgp_sdp_ram #(.AW(10), .DW(64), .DEPTH(768)) u_gen (
    .clk    (clk),
    .w_en   (w_en),
    .w_addr (w_addr),
    .w_data (w_data),
    .r_en   (r_en),
    .r_addr (r_addr),
    .r_q    (spr_rd_entry)
  );

  logic spr_rd_valid_q, spr_rd_gen_valid_q;
  logic [15:0] spr_rd_gen_seq_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      spr_rd_valid_q     <= 1'b0;
      spr_rd_gen_valid_q <= 1'b0;
      spr_rd_gen_seq_q   <= '0;
    end else begin
      spr_rd_valid_q     <= spr_rd_en & ~st_mode;
      spr_rd_gen_valid_q <= spr_rd_en & ~st_mode & held_q & job_gen_valid_q;
      spr_rd_gen_seq_q   <= job_gen_seq_q;
    end
  end

  // counters (saturating)
  function automatic logic [15:0] sat_inc(input logic [15:0] v, input logic inc);
    sat_inc = (inc && v != 16'hFFFF) ? v + 16'd1 : v;
  endfunction

  always_ff @(posedge clk) begin
    if (rst) begin
      cnt_deferred_q  <= '0;
      cnt_overrun_q   <= '0;
      cnt_collision_q <= '0;
      cnt_ignored_q   <= '0;
    end else begin
      cnt_deferred_q  <= sat_inc(cnt_deferred_q,  defer_now);
      cnt_overrun_q   <= sat_inc(cnt_overrun_q,   overrun_now);
      cnt_collision_q <= sat_inc(cnt_collision_q, copy_active_q & live_sprite_write);
      cnt_ignored_q   <= sat_inc(cnt_ignored_q,   ignored_now);
    end
  end

  always_comb begin
    job_held               = held_q;
    job_gen_valid          = job_gen_valid_q;
    job_gen_seq            = job_gen_seq_q;
    job_gen_collided       = job_gen_coll_q;
    job_acq_refused        = refused_q;
    job_spr_scroll_y       = job_y_q;
    job_spr_scroll_y_valid = job_y_valid_q;
    spr_scroll_y_view      = y_view_q;
    spr_scroll_y_view_valid= y_view_valid_q;
    spr_rd_valid           = spr_rd_valid_q;
    spr_rd_gen_valid       = spr_rd_gen_valid_q;
    spr_rd_gen_seq         = spr_rd_gen_seq_q;
    capture_busy           = copy_active_q;
    capture_pending        = pending_q;
    capture_done           = done_q;
    capture_seq            = capture_seq_q;
    cnt_deferred           = cnt_deferred_q;
    cnt_overrun            = cnt_overrun_q;
    cnt_collision          = cnt_collision_q;
    cnt_ignored            = cnt_ignored_q;
    epoch_idle             = ~copy_active_q & ~pending_q & ~held_q;
    bk_rdata               = {42'd0, capture_seq_q, role_free_q, role_latest_q, role_prev_q};
    slot_meta0             = {slot_coll_q[0], slot_valid_q[0], slot_seq_q[0]};
    slot_meta1             = {slot_coll_q[1], slot_valid_q[1], slot_seq_q[1]};
    slot_meta2             = {slot_coll_q[2], slot_valid_q[2], slot_seq_q[2]};
  end

endmodule
