// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_main_bus.sv lines 1-196, TheJesusFish, GPL-3.0-or-later.
// Modified: phases from t2_clocken, the GP9001 select from gp_base, the fixed service branches, DTACK at the board's time (program-ROM reads from t2_prog_fetch, writes from AS), GP9001 waits and this core's fx68k (B1-B5, B8; see patches/toaplan_main_bus_b.patch); the repay of waits beyond the board's through t2_cpu_repay (B9; patches/toaplan_main_bus_b9.patch); a late DTACK withholds the sampling phi2 instead of adding wait states (B10; patches/toaplan_main_bus_b10.patch); the recorder's probe exports, upstream's probe plus the phases (B11; patches/toaplan_main_bus_b11.patch); a responder's data taken again while DTACK is asserted, for a read that follows the RAM up to the CPU's capture without moving DTACK (B12; patches/toaplan_main_bus_b12.patch); program-ROM reads over the board's ROM range from t2_board_pkg::prog_rom (B13; patches/toaplan_main_bus_b13.patch); the save-state park: toaplan_fx68k_state with FS1, the decision and drain, service phases, the alignment, the drain's debt and the score hold (B14; patches/toaplan_main_bus_b14.patch).
// SPDX-License-Identifier: GPL-3.0-or-later
// One outstanding transfer. Both responders must share the synchronous reset.
module toaplan_main_bus (
    input  logic        clk, rst, pause_request,
    output logic        paused,
    input  t2_board_pkg::board_t board_id, // stable between resets
    input  logic        phi1_en, phi2_en,      // the CPU's phases from t2_clocken
    input  logic        phase_next,            // t2_clocken has a phase next clock
    input  logic [2:0]  ipl_n,
    output logic        iack,
    output logic        peripheral_reset,

    output logic        req_write,
    output logic [23:0] req_addr,
    output logic [15:0] req_data,
    output logic [1:0]  req_lanes,

    output logic        gp_req_valid,
    input  logic        gp_req_ready,
    input  logic        gp_rsp_valid,
    output logic        gp_rsp_ready,
    input  logic [15:0] gp_rsp_data,

    output logic        mem_req_valid,
    input  logic        mem_req_ready,
    input  logic        mem_rsp_valid,
    output logic        mem_rsp_ready,
    input  logic [15:0] mem_rsp_data,
    input  logic        mem_rsp_late,          // B12: the responder's data is still moving after its reply

    // fx68k's bus: to t2_prog_fetch and to the board-timed selects; the program word back
    output logic        cpu_bus_start, cpu_addr_valid, cpu_bus_write, cpu_rw_n, cpu_as_n, cpu_uds_n, cpu_lds_n,
    output logic [23:1] cpu_eab,
    output logic [15:0] cpu_wdata,
    input  logic        rom_ready, rom_hold,
    input  logic [15:0] rom_data,

    // the repay of waits our memory adds beyond the board's (t2_cpu_repay): debt, counters, state
    output logic [9:0]  repay_owed, repay_max,
    output logic [15:0] repay_n,
    input  logic        repay_st_load,
    input  logic [31:0] repay_st_in,
    output logic [31:0] repay_st_out,

    input  logic        state_start, state_resume,
    output logic        state_held, state_busy, state_fault,
    input  logic [3:0]  state_index,
    input  logic        capture_request, restore_valid,
    input  logic [63:0] restore_word,
    output logic        capture_valid, restore_ready,
    output logic [63:0] capture_word,
    // B14: the board halt's side of the park, and the score restore's hold
    input  logic        svc_en,                // t2_halt: the 68000 stands outside board time until this falls
    output logic        state_decided,         // the level-7 decision with the game's bus idle (one clock)
    output logic        state_aligned,         // after a resume: the restored instruction's start reached
    input  logic        hs_hold_req,           // hold between bus cycles, every phase owed and repaid
    output logic        hs_held,

    // B11, the recorder's taps (debug build; the release leaves them open): fx68k's pins in upstream's probe layout
    // {as_n, uds_n, lds_n, rw_n, fc, dtack_n, ipl_n, addr, dout, din} as the CPU drives and receives them, and its phases
    output logic [65:0] probe,
    output logic [2:0]  probe_ph               // {phi1, phi2, dtack_late}
);
    localparam logic [1:0] ROM_ACK_AT = 2'd2;  // clocks after the cycle starts that a ROM read's DTACK may assert
    logic phi1, phi2;
    wire hold_phases;

    wire as_n, uds_n, lds_n, rw_n;
    wire [2:0] fc;
    wire [23:1] cpu_addr;
    wire [15:0] cpu_dout;
    logic [15:0] cpu_din;
    wire cpu_reset_n;
    assign peripheral_reset = rst || !cpu_reset_n;
    wire state_nmi, state_owns_bus, state_stop_wait, state_dtack_n, state_vpa_n;
    wire state_irq_entry, state_irq_decide, state_insn_start, state_stop_ird, state_stopped;
    wire [2:0] state_debt;
    wire unused_b14 = &{1'b0, state_stop_wait};    // TV's STOP gate, replaced by FS1's park in STOP
    assign state_busy = state_nmi || state_owns_bus;
    wire [15:0] state_bus_data;
    wire [2:0] state_irq_mask;
    wire game_irq_eligible = (~ipl_n)>state_irq_mask;
    logic yield_game_irq;
    always_ff @(posedge clk) begin
        if (rst || !state_nmi || (&ipl_n)) yield_game_irq <= 1'b0;
        else if (game_irq_eligible) yield_game_irq <= 1'b1;
    end
    // Let the real IRQ wake STOP or finish a serviceable pending request.
    // A pending but masked game IRQ need not prevent saving.
    // B14: a CPU in STOP is parked too (FS1 resumes it at its STOP)
    wire inject_nmi = state_nmi && !game_irq_eligible && !(yield_game_irq && !(&ipl_n));
    wire [2:0] cpu_ipl_n = state_owns_bus ? 3'b111 : inject_nmi ? 3'b000 : ipl_n;
    wire data_cycle = !state_owns_bus && !as_n && !(uds_n && lds_n);
    wire cpu_active = data_cycle && !iack;

    typedef enum logic [2:0] {IDLE, SEND, RECEIVE, ACK, ROM} state_t;
    state_t state;
    // An asserted AS can span two data strobes on an RMW. Wait for AS itself
    // and any already queued CPU phase, not just an empty responder.
    assign hold_phases = state_held || (pause_request && !state_owns_bus && !state_nmi &&
        (paused || (state==IDLE && as_n && !phi1_en && !phi2_en && cpu_reset_n)));
    always_ff @(posedge clk) paused <= !rst && hold_phases;
    logic gp_selected;
    logic held_write;
    logic [23:0] held_addr;
    logic [15:0] held_data;
    logic [1:0] held_lanes;
    assign req_write = held_write;
    assign req_addr = held_addr;
    assign req_data = held_data;
    assign req_lanes = held_lanes;
    wire [23:0] gp_at = t2_board_pkg::gp_base(board_id);
    wire cpu_gp = t2_board_pkg::known(board_id) && cpu_addr[23:4]==gp_at[23:4];
    // program-ROM reads go to t2_prog_fetch, not to a responder
    wire cpu_rom = rw_n && t2_board_pkg::prog_rom(board_id, cpu_addr[23:18]);    // B13: the board's ROM range

    // ROM read DTACK: at ROM_ACK_AT unless the fetch unit holds the cycle, then at its word
    logic [1:0] rom_cnt;
    logic rom_ack;
    always_ff @(posedge clk) begin
        if (rst || state!=ROM) begin
            rom_cnt <= 2'd0;
            rom_ack <= 1'b0;
        end else begin
            if (rom_cnt != ROM_ACK_AT) rom_cnt <= rom_cnt + 2'd1;
            if ((rom_cnt == ROM_ACK_AT && !rom_hold) || rom_ready) rom_ack <= 1'b1;
        end
    end


    // GP9001 cycles: N whole CPU clocks of wait, so no DTACK before 2N+1 phases after AS
    logic [3:0] as_ph;
    always_ff @(posedge clk) begin
        if (rst || as_n) as_ph <= 4'd0;
        else if ((phi1 || phi2) && as_ph != 4'hF) as_ph <= as_ph + 4'd1;
    end
    wire [1:0] gp_n = t2_board_pkg::gp_ack_wait(board_id);
    wire gp_ok = !cpu_gp || gp_n == 2'd0 || as_ph >= {1'b0, gp_n, 1'b0} + 4'd1;

    // A read-modify-write can hold AS across the gap between data strobes.
    // Reads acknowledge with their data; writes from AS, as the board's DTACK gather does, for any selected address.
    wire read_ack = cpu_active && (state==ACK || (state==ROM && rom_ack));
    wire write_ack = !state_owns_bus && !as_n && !rw_n && !iack && !cpu_addr[23];
    wire dtack_n = rst || !((read_ack || write_ack) && gp_ok);

    // fx68k samples DTACK at the phi2 after two phases with AS low, and at every second phase while it waits:
    // withhold that phi2 while DTACK is high and the board would not be waiting (only the GP9001 window is the board's)
    wire dtack_late = cpu_active && as_ph >= 4'd2 && !as_ph[0] && dtack_n && !(cpu_gp && !gp_ok);

    // the CPU's phases: the schedule's, the DTACK-sampling phi2 held while DTACK is late, then repay phases for those held
    t2_cpu_repay repay (.clk(clk), .rst(rst), .run(!hold_phases), .hold2(dtack_late), .hold_owed(hs_held),
        .svc(svc_q), .svc_run(run_svc), .owed_add(owe_now), .owed_n(state_debt), .sched(phi1_en || phi2_en),
        .sched_phi2(phi2_en), .sched_next(phase_next), .as_n(as_n), .strobe_n({uds_n, lds_n}),
        .dtack_n(state_owns_bus ? state_dtack_n : dtack_n), .phi1(phi1), .phi2(phi2),
        .owed(repay_owed), .owed_max(repay_max), .n_repaid(repay_n), .st_load(repay_st_load), .st_in(repay_st_in),
        .st_out(repay_st_out));
    assign iack = !rst && !state_owns_bus && !as_n && fc==3'b111 && cpu_addr[23:4]==20'hfffff;
    assign gp_req_valid = !rst && state==SEND && gp_selected;
    assign mem_req_valid = !rst && state==SEND && !gp_selected;
    assign gp_rsp_ready = !rst && state==RECEIVE && gp_selected;
    assign mem_rsp_ready = !rst && state==RECEIVE && !gp_selected;

    // the 68000's private park: NMI entry, register image, private exit (toaplan_fx68k_state with FS1)
    toaplan_fx68k_state snapshot (
        .clk(clk), .rst(rst), .start(state_start && cpu_reset_n), .resume(state_resume),
        .private_entry(state_irq_entry), .game_idle(state==IDLE && as_n),
        .nmi(state_nmi), .owns_bus(state_owns_bus), .held(state_held), .fault(state_fault),
        .as_n(as_n), .uds_n(uds_n), .lds_n(lds_n), .rw_n(rw_n), .fc(fc), .addr({cpu_addr,1'b0}),
        .cpu_data(cpu_dout), .dtack_n(state_dtack_n), .vpa_n(state_vpa_n), .bus_data(state_bus_data),
        .word_index(state_index), .capture_request(capture_request), .restore_valid(restore_valid),
        .restore_word(restore_word), .capture_valid(capture_valid), .restore_ready(restore_ready),
        .capture_word(capture_word), .stop_decided(state_irq_decide && state_stop_ird),
        .drain_phases(drain_n), .drain_valid(state_decided), .stopped(state_stopped), .debt(state_debt));

    // the decision: held at once with the bus idle, else after the game's write drains (its phases owed)
    localparam logic [3:0] STOP_SETTLE = 4'd8;  // service phases from a resumed STOP's start into its wait
    logic       dec_pend;                       // (a) a decision waiting for the game's bus cycle to end
    logic [2:0] drain_n;                        // (a) board phases emitted while it drained
    logic       svc_q;                          // (a) the CPU outside board time
    logic       svc_seen;                       // (a) t2_halt's svc_en seen since the decision
    logic       resumed;                        // (a) the private exit has begun
    logic       exited;                         // (a) the exit rejoined the program
    logic [3:0] settle;                         // (a) a resumed STOP's phases into its wait
    logic       owe_now;                        // (a) the release: the drain's phases owed
    wire        bus_idle = state==IDLE && as_n;
    wire        run_svc  = svc_q && !state_held && !state_aligned;
    always_ff @(posedge clk) begin
        state_decided <= 1'b0;
        owe_now <= 1'b0;
        if (rst) begin
            dec_pend <= 1'b0; drain_n <= '0; svc_q <= 1'b0; svc_seen <= 1'b0; resumed <= 1'b0; exited <= 1'b0;
            settle <= '0; state_aligned <= 1'b0;
        end else begin
            if (state_irq_decide && state_nmi && !svc_q) begin
                drain_n <= '0;
                if (bus_idle) begin state_decided <= 1'b1; svc_q <= 1'b1; end
                else dec_pend <= 1'b1;
            end else if (dec_pend) begin
                if (bus_idle) begin dec_pend <= 1'b0; state_decided <= 1'b1; svc_q <= 1'b1; end
                else if ((phi1 || phi2) && drain_n != 3'd7) drain_n <= drain_n + 3'd1;
            end
            if (svc_en) svc_seen <= svc_q;
            if (state_resume) resumed <= 1'b1;
            if (resumed && !state_nmi && !state_owns_bus) exited <= 1'b1;
            if (exited && !state_aligned && (phi1 || phi2)) begin
                if (state_insn_start && !state_stopped) state_aligned <= 1'b1;
                if (state_stopped && (state_insn_start || settle != 4'd0)) begin
                    settle <= settle + 4'd1;
                    if (settle == STOP_SETTLE - 4'd1) state_aligned <= 1'b1;
                end
            end
            if (svc_q && svc_seen && !svc_en) begin
                svc_q <= 1'b0; svc_seen <= 1'b0; resumed <= 1'b0; exited <= 1'b0; settle <= '0;
                state_aligned <= 1'b0; owe_now <= 1'b1;
            end
        end
    end

    // the score restore's hold: taken between bus cycles, every scheduled phase owed (t2_cpu_repay)
    always_ff @(posedge clk) begin
        if (rst) hs_held <= 1'b0;
        else hs_held <= hs_hold_req && (hs_held || (bus_idle && !svc_q && !state_nmi && !(phi1_en || phi2_en)));
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            gp_selected <= 1'b0;
            held_addr <= '0;
            held_write <= 1'b0;
            held_data <= '0;
            held_lanes <= '0;
            cpu_din <= '0;
        end else begin
            case (state)
                IDLE: if (cpu_active) begin
                    gp_selected <= cpu_gp;
                    held_addr <= {cpu_addr, 1'b0};
                    held_write <= !rw_n;
                    held_data <= cpu_dout;
                    held_lanes <= {!uds_n, !lds_n};
                    state <= cpu_rom ? ROM : SEND;
                end
                SEND: if (gp_selected ? gp_req_ready : mem_req_ready) state <= RECEIVE;
                RECEIVE: if (gp_selected ? gp_rsp_valid : mem_rsp_valid) begin
                    cpu_din <= gp_selected ? gp_rsp_data : mem_rsp_data;
                    state <= ACK;
                end
                ACK: begin
                    if (mem_rsp_late && !gp_selected) cpu_din <= mem_rsp_data;   // B12: the late data, DTACK unchanged
                    if (!cpu_active) state <= IDLE;
                end
                ROM: if (!cpu_active) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end

    assign {cpu_rw_n, cpu_as_n, cpu_uds_n, cpu_lds_n} = {rw_n, as_n, uds_n, lds_n};
    assign cpu_eab = cpu_addr;
    assign cpu_wdata = cpu_dout;
    wire cpu_dtack_n = state_owns_bus ? state_dtack_n : dtack_n;
    wire [15:0] cpu_bus_in = state_owns_bus ? state_bus_data : (state==ROM) ? rom_data : cpu_din;
    fx68k u_cpu (
        .clk(clk), .HALTn(1'b1), .extReset(rst), .pwrUp(rst), .enPhi1(phi1), .enPhi2(phi2),
        .eRWn(rw_n), .ASn(as_n), .LDSn(lds_n), .UDSn(uds_n), .E(), .VMAn(),
        .FC0(fc[0]), .FC1(fc[1]), .FC2(fc[2]), .BGn(), .oRESETn(cpu_reset_n), .oHALTEDn(),
        .DTACKn(cpu_dtack_n), .VPAn(state_owns_bus ? state_vpa_n : !iack),
        .BERRn(1'b1), .BRn(1'b1), .BGACKn(1'b1),
        .IPL0n(cpu_ipl_n[0]), .IPL1n(cpu_ipl_n[1]), .IPL2n(cpu_ipl_n[2]),
        .iEdb(cpu_bus_in), .oEdb(cpu_dout), .eab(cpu_addr),
        .bus_start(cpu_bus_start), .addr_valid(cpu_addr_valid), .bus_write(cpu_bus_write),
        .state_irq_entry(state_irq_entry), .state_irq_decide(state_irq_decide), .state_insn_start(state_insn_start),
        .state_stop_wait(state_stop_wait), .state_stop_ird(state_stop_ird), .state_irq_mask(state_irq_mask)
    );
    assign probe = {as_n, uds_n, lds_n, rw_n, fc, cpu_dtack_n, cpu_ipl_n, cpu_addr, cpu_dout, cpu_bus_in};
    assign probe_ph = {phi1, phi2, dtack_late};
endmodule
