// SPDX-License-Identifier: GPL-3.0-or-later
// The board halt: every owner held at its capture point in the window after line 250, released at the same raster
// positions whole frames later (PHASE9_1_SAVESTATE_PRE_RTL 2); one mechanism for pause, save and load.
`default_nettype none

module t2_halt
    import t2_state_pkg::*;
(
    input  logic             clk,
    input  logic             rst,               // the board reset: every hold dropped
    input  t2_board_pkg::board_t board,             // registered, static while the board runs
    input  logic             fo_ss,             // force-offs (debug build; 0 in the release)
    input  logic             fo_halt,
    // the raster: position (registered here once) and the quiesce boundary strobe
    input  logic [8:0]       line,
    input  logic [9:0]       g,
    input  logic [2:0]       ph,                // t2_clocken's div6
    input  logic [6:0]       stub_cnt,          // t2_raster's count in the 0x4200 stub (g is held there)
    input  logic             boundary,
    input  logic             frame_long,        // GP register 0x0E bit 9
    // users
    input  logic             pause_key,         // any controller's Pause, level
    input  logic             ss_req,            // the session: hold the machine (save or load), level
    input  logic             ss_capture,        // with ss_req: capture points (canonical) and the GP's state port
    input  logic             hs_req,            // the score module's fallback: a pause-type hold, level
    output logic             ready,             // every owner held and acknowledged (and quiesced if capturing)
    output logic             cap_ready,         // ready for the session: held, acknowledged and quiesced
    input  logic             ss_release,        // the session's transfer is over: release (one clock)
    input  logic             ss_untouched,      // the transfer failed before any live write: release at this hold's positions
    input  logic             use_slot_pos,      // a load: release at the slot's positions
    input  logic [POS_W-1:0] slot_pos68,
    input  logic [POS_W-1:0] slot_posi,
    input  logic [POS_W-1:0] slot_posy,
    output logic [POS_W-1:0] pos68,             // the hold positions (header words)
    output logic [POS_W-1:0] posi,
    output logic [POS_W-1:0] posy,
    input  logic             ss_fail,           // a failure after the first live write: the board reset path
    output logic             fail_reset,
    output logic             gave_up,           // one clock: a wait's bound passed before any live write; released untouched
    output logic             abandoned,         // one clock: an attempt given up and retried (S2's window, rule Y)
    // the 68000 (B14)
    output logic             arm_nmi,           // state_start
    input  logic             cpu_decided,       // state_decided: the level-7 decision with the bus idle
    input  logic             cpu_parked,        // state_held
    output logic             cpu_resume,        // state_resume (one clock)
    input  logic             cpu_aligned,       // the private exit reached the instruction start
    output logic             svc_en,            // B14 runs the CPU on service phases (it switches itself at D68)
    // the enables and the owners' holds
    output logic             acc_freeze,        // t2_clocken, boards 0-1
    output logic [2:0]       ce_mask,           // t2_clocken {mcu_ce, fm_ce, oki_ce}
    output logic             hold68,            // the 68000 group: GP holds, counters, spinner, chips on 0-1
    output logic             hold_isl,          // the island (boards 2-4): its chips and t2_audio
    output logic             gp_freeze,         // the GP9001's state port (quiesce at the boundary)
    input  logic             gp_quiesced,
    output logic             z_canon,           // the sound CPU's canonical hold
    input  logic             z_canon_ready,
    input  logic             z_canon_fault,     // raizing_z80's canonical timeout
    input  logic             step_fault,        // an owner's load step failed after its first live write (the YM2151's)
    output logic             ym_halt,           // the YM3812's M2 halt
    input  logic             ym_frozen,
    input  logic             mem_idle,          // t2_prog_fetch and t2_oki_cache have no SDRAM operation in flight
    // the picture and the sound
    output logic             halt_blank,        // save or load: black
    output logic             muted,
    output logic             paused,
    output logic [63:0]      frozen             // the transport's write gate, by device number
);
    typedef enum logic [4:0] {
        H_IDLE, H_WAITP, H_ARMED, H_PARK, H_ISLAND, H_YM, H_MEM, H_QUIESCE, H_READY,
        H_UNQUIESCE, H_STAY, H_MOVEI, H_MOVEY, H_EXIT, H_REL68, H_RELI, H_RELY, H_FAIL
    } hstate_e;
    hstate_e st;

    // ---- the board's class ----
    logic dual, ym3812;
    always_comb begin
        dual   = board == t2_board_pkg::TP025 || board == t2_board_pkg::TP020 || board == t2_board_pkg::TP021;
        ym3812 = board == t2_board_pkg::TP025 || board == t2_board_pkg::TP020;
    end

    // ---- the live position, registered once (hold and release use the same latency) ----
    localparam int PF_W = POS_W + 7;           // a position with the stub count: unique in every frame
    logic [PF_W-1:0]  pnow;                    // (b) the raster position
    logic             in_window;               // (b) pnow can be recorded (S2's range)
    always_ff @(posedge clk) begin
        pnow      <= {pos(line, g, ph), stub_cnt};
        in_window <= pos_ok(pos(line, g, ph)) && stub_cnt == 7'd0;
    end
    logic [PF_W-1:0]  h68, hi, hy;             // (a) the hold positions
    assign pos68 = h68[PF_W-1:7];
    assign posi  = hi[PF_W-1:7];
    assign posy  = hy[PF_W-1:7];

    // ---- users: the pause toggle and the request ----
    logic pkey_q, pause_on;                    // (a) the key's last level, the pause toggle
    always_ff @(posedge clk) begin
        pkey_q <= pause_key;
        if (rst || fo_halt) pause_on <= 1'b0;
        else if (pause_key && !pkey_q) pause_on <= !pause_on;
    end
    logic want, want_cap;
    assign want     = (ss_req && !fo_ss) || pause_on || hs_req;
    assign want_cap = ss_req && ss_capture && !fo_ss;

    // ---- the rule-Y counter, the park retries, the session's edges ----
    logic [10:0]      ycnt;                    // (a) clocks from the island's hold to ss_frozen
    logic [3:0]       tries;                   // (a) frames the park was armed without a decision
    logic             captured;                // (a) the island stands at its canonical boundary
    logic             quiesced_seen;           // (a) the GP entered quiescence for this halt
    logic [PF_W-1:0]  r68, ri, ry;             // (a) the release positions in use

    // ---- every wait bounded (S3): clocks in the current state ----
    hstate_e          st_q;                    // (a) the state one clock ago: a change clears the count
    logic [23:0]      wcnt;                    // (a) clocks in the current state, saturating
    always_ff @(posedge clk) begin
        st_q <= st;
        if (st != st_q) wcnt <= 24'd0;
        else if (wcnt != 24'hFF_FFFF) wcnt <= wcnt + 24'd1;
    end
    logic exit_over, canon_over, ym_over, mem_over, quiesce_over;
    always_comb begin                           // never in a state's first clock: wcnt still holds the last state's
        exit_over    = st == st_q && wcnt == 24'(EXIT_CLOCKS - 1);
        canon_over   = st == st_q && wcnt == 24'(CANON_CLOCKS - 1);
        ym_over      = st == st_q && wcnt == 24'(YM_CLOCKS - 1);
        mem_over     = st == st_q && wcnt == 24'(MEM_CLOCKS - 1);
        quiesce_over = st == st_q && wcnt == 24'(QUIESCE_CLOCKS - 1);
    end
    // the YM3812's freeze recorded in any state from its halt: rule Y's count and its position
    logic ym_seen, ym_late;                    // (a) frozen since ym_halt rose; more than 865 clocks after it
    always_ff @(posedge clk) begin
        if (rst || !ym_halt) begin ym_seen <= 1'b0; ym_late <= 1'b0; end
        else if (!ym_seen && ym_frozen) begin ym_seen <= 1'b1; ym_late <= ycnt > 11'd865 || !in_window; end
    end
    // a load's transfer ran in this hold (the file's load_active falls in its done clock)
    logic load_q;
    always_ff @(posedge clk) begin
        if (rst || st != H_READY) load_q <= 1'b0;
        else if (use_slot_pos) load_q <= 1'b1;
    end
    logic slot_now;
    assign slot_now = use_slot_pos || load_q;
    // the release: the island and the YM3812 go with the 68000's group when held at the same position
    logic isl_held, isl_with68, ym_with68, ym_withi;
    always_comb begin
        isl_held   = hold_isl || z_canon;
        isl_with68 = isl_held && ri == r68;
        ym_with68  = ym_halt && ry == r68 && (!isl_held || isl_with68);
        ym_withi   = ym_halt && ry == ri;
    end

    always_ff @(posedge clk) begin
        cpu_resume <= 1'b0;
        abandoned  <= 1'b0;
        fail_reset <= 1'b0;
        gave_up    <= 1'b0;
        if (rst) begin
            st <= H_IDLE; arm_nmi <= 1'b0; svc_en <= 1'b0; acc_freeze <= 1'b0; ce_mask <= '0; hold68 <= 1'b0;
            hold_isl <= 1'b0; gp_freeze <= 1'b0; z_canon <= 1'b0; ym_halt <= 1'b0; ready <= 1'b0;
            halt_blank <= 1'b0; tries <= '0; ycnt <= '0; captured <= 1'b0; quiesced_seen <= 1'b0;
            h68 <= '0; hi <= '0; hy <= '0; r68 <= '0; ri <= '0; ry <= '0; cap_ready <= 1'b0;
        end else begin
            // rule Y counts from the YM3812's halt in any state; its freeze position is taken when it comes
            if (ym_halt && !ym_seen && ycnt != 11'h7FF) ycnt <= ycnt + 11'd1;
            if (ym_halt && !ym_seen && ym_frozen) hy <= pnow;
            case (st)
                // a user, then the quiesce boundary
                H_IDLE: if (want && !(fo_ss && fo_halt) && !(dual && frame_long)) begin
                    tries <= '0;
                    st <= H_WAITP;
                end
                H_WAITP: if (!want) st <= H_IDLE;
                         else if (boundary) begin
                             arm_nmi <= 1'b1;
                             st <= H_ARMED;
                         end
                // the NMI armed: the 68000's decision is its group's hold instant
                H_ARMED: if (cpu_decided) begin
                    arm_nmi <= 1'b0;                            // the engine is past ARMED: no re-arm after its exit
                    h68 <= pnow; hi <= pnow; hy <= pnow;
                    svc_en <= 1'b1; hold68 <= 1'b1; acc_freeze <= !dual; halt_blank <= want_cap;
                    if (dual && !want_cap) begin                // pause on 2-4: the island at the same instant
                        hold_isl <= 1'b1; ce_mask <= 3'b110; ym_halt <= ym3812; ycnt <= '0;
                    end
                    if (!in_window) begin abandoned <= 1'b1; st <= H_EXIT; end
                    else st <= H_PARK;
                end else if (boundary) begin
                    if (tries == 4'(PARK_FRAMES - 1)) begin  // an armed NMI cannot be withdrawn: the reset path
                        fail_reset <= 1'b1;
                        st <= H_FAIL;
                    end else tries <= tries + 4'd1;
                end
                // the private entry runs on service phases
                H_PARK: if (cpu_parked) begin
                    arm_nmi <= 1'b0;
                    if (!want) st <= H_EXIT;                     // the requester left: released untouched
                    else if (dual && want_cap) begin z_canon <= 1'b1; st <= H_ISLAND; end
                    else st <= ym_halt ? H_YM : H_MEM;
                end else if (exit_over) begin                   // the private entry stuck: the reset path
                    fail_reset <= 1'b1;
                    st <= H_FAIL;
                end
                // 2-4, capturing: the island runs on to its canonical boundary, then stands
                H_ISLAND: if (z_canon_ready) begin
                    hi <= pnow; hy <= pnow; captured <= 1'b1;
                    hold_isl <= 1'b1; ce_mask <= 3'b110; ym_halt <= ym3812; ycnt <= '0;
                    if (!in_window) begin abandoned <= 1'b1; st <= H_EXIT; end
                    else st <= ym3812 ? H_YM : H_MEM;
                end else if (!want || z_canon_fault || canon_over) begin
                    gave_up <= want; z_canon <= 1'b0;            // the island never stood: no part of it stays held
                    st <= H_EXIT;
                end
                // rule Y: the YM3812 halts within 865 clocks, else a sample tick fell between
                H_YM: if (ym_seen) begin
                    if (ym_late) begin abandoned <= 1'b1; st <= H_EXIT; end
                    else st <= H_MEM;
                end else if (ym_over) begin
                    gave_up <= want; ym_halt <= 1'b0;            // never frozen: its halt dropped at once
                    st <= H_EXIT;
                end else if (!want) st <= H_EXIT;               // the requester left: H_EXIT waits for the freeze
                // the SDRAM paths end their fill, then the GP's state port when capturing
                H_MEM: if (mem_idle) begin
                    if (want_cap) begin gp_freeze <= 1'b1; halt_blank <= 1'b1; st <= H_QUIESCE; end
                    else begin ready <= 1'b1; st <= H_READY; end
                end else if (!want || mem_over) begin
                    gave_up <= want;
                    st <= H_EXIT;
                end
                H_QUIESCE: if (gp_quiesced) begin
                    quiesced_seen <= 1'b1;
                    ready <= 1'b1; cap_ready <= 1'b1;
                    st <= H_READY;
                end else if (!want || quiesce_over) begin
                    gave_up <= want; gp_freeze <= 1'b0;          // the block leaves quiescence if it entered
                    st <= H_UNQUIESCE;
                end
                // held: the session transfers, or a pause waits for its toggle
                H_READY: begin
                    if (ss_fail || step_fault) begin
                        ready <= 1'b0; cap_ready <= 1'b0; fail_reset <= 1'b1;
                        st <= H_FAIL;
                    end else if ((ss_release || ss_untouched) && (pause_on || hs_req)) begin
                        ready <= 1'b0; cap_ready <= 1'b0; gp_freeze <= 1'b0;   // the pause goes on: the GP renders
                        if (slot_now && !ss_untouched) begin    // a load: the pause now holds the slot's machine
                            h68 <= {slot_pos68, 7'd0}; hi <= {slot_posi, 7'd0}; hy <= {slot_posy, 7'd0};
                        end
                        st <= quiesced_seen ? H_STAY : H_READY;
                    end else if (ss_release || ss_untouched || !want) begin
                        ready <= 1'b0; cap_ready <= 1'b0; gp_freeze <= 1'b0;
                        r68 <= (slot_now && !ss_untouched) ? {slot_pos68, 7'd0} : h68;   // untouched: its own positions
                        ri  <= (slot_now && !ss_untouched) ? {slot_posi, 7'd0} : hi;
                        ry  <= (slot_now && !ss_untouched) ? {slot_posy, 7'd0} : hy;
                        st <= quiesced_seen ? H_UNQUIESCE : H_EXIT;
                    end else if (want_cap && !cap_ready) begin   // a level: a capture asked in H_STAY waits here
                        ready <= 1'b0; cap_ready <= 1'b0;
                        if (dual && !captured) st <= H_MOVEI;
                        else begin gp_freeze <= 1'b1; halt_blank <= 1'b1; st <= H_QUIESCE; end
                    end
                end
                // a capture asked during a pause on 2-4: the island and its YM3812 resume at their own positions
                H_MOVEI: if (pnow == hi) begin
                    hold_isl <= 1'b0; ce_mask <= 3'b000;
                    if (ym_halt && hy != hi) st <= H_MOVEY;
                    else begin ym_halt <= 1'b0; z_canon <= 1'b1; st <= H_ISLAND; end
                end
                H_MOVEY: if (pnow == hy) begin
                    ym_halt <= 1'b0; z_canon <= 1'b1;
                    st <= H_ISLAND;
                end
                // the GP leaves quiescence at a boundary; a pause then holds on
                H_STAY: if (!gp_quiesced) begin
                    quiesced_seen <= 1'b0; halt_blank <= 1'b0; ready <= 1'b1;
                    st <= H_READY;
                end
                H_UNQUIESCE: if (!gp_quiesced) begin
                    quiesced_seen <= 1'b0;
                    st <= H_EXIT;
                end
                // the private exit and the refill on service phases, then the positions
                H_EXIT: begin
                    if (cpu_parked && !cpu_resume) cpu_resume <= 1'b1;
                    if (cpu_aligned && (!ym_halt || ym_seen)) begin   // the YM3812's freeze position known
                        if (r68 == '0) begin r68 <= h68; ri <= hi; ry <= hy; end
                        st <= H_REL68;
                    end else if (exit_over) begin               // the private exit never aligned: the reset path
                        fail_reset <= 1'b1;
                        st <= H_FAIL;
                    end
                end
                // each group at its recorded position, in the hold order; groups held at one position go together
                H_REL68: if (pnow == r68) begin
                    svc_en <= 1'b0; hold68 <= 1'b0; acc_freeze <= 1'b0; halt_blank <= 1'b0;
                    if (isl_with68) begin hold_isl <= 1'b0; ce_mask <= 3'b000; z_canon <= 1'b0; captured <= 1'b0; end
                    if (ym_with68) ym_halt <= 1'b0;
                    st <= (isl_held && !isl_with68) ? H_RELI : (ym_halt && !ym_with68) ? H_RELY : H_IDLE;
                    if (!(isl_held && !isl_with68) && !(ym_halt && !ym_with68)) r68 <= '0;
                end
                H_RELI: if (pnow == ri) begin
                    hold_isl <= 1'b0; ce_mask <= 3'b000; z_canon <= 1'b0; captured <= 1'b0;
                    if (ym_withi) ym_halt <= 1'b0;
                    st <= (ym_halt && !ym_withi) ? H_RELY : H_IDLE;
                    if (!(ym_halt && !ym_withi)) r68 <= '0;
                end
                H_RELY: if (pnow == ry) begin
                    ym_halt <= 1'b0; r68 <= '0;
                    st <= H_IDLE;
                end
                // the board reset takes every hold down (rst above)
                H_FAIL: ;
                default: st <= H_IDLE;
            endcase
        end
    end

    // ---- the picture, the sound and the write gate ----
    always_ff @(posedge clk) begin
        muted  <= hold68;
        paused <= pause_on && hold68;
        frozen <= ready ? 64'hFFFF_FFFF_FFFF_FFFF : 64'd0;
    end
endmodule

`default_nettype wire
