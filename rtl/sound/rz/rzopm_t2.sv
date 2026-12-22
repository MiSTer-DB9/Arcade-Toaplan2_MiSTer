// SPDX-License-Identifier: GPL-3.0-or-later
// The YM2151's save and load: RZ's register shadow and replay on T's IKAOPM (taps, not mirrors), IK2's words, auto_ss +16 / +17.
`default_nettype none
module rzopm_t2 #(
    parameter int REPLAY_TIMEOUT  = 1048576,         // clocks for the whole load step (rzopm_state_owner's value)
    parameter int RESET_CEN_EDGES = 128              // the replay's chip reset in phiM (FAST_RESET 0 clears at phi1 rate)
) (
    input  logic         clk,
    input  logic         rst,                        // the board reset
    input  logic         ic_n,                       // the board's /IC for the chip
    input  logic         freeze,                     // the halt's hold of this chip
    input  logic         fm_ce,                      // the board's phiM enable
    input  logic         svc_fm_ce,                  // service phiM enables from t2_halt (used only in the load step)
    input  logic         fo_ss,                      // force-off: no load step, no state write
    input  logic         plant_rp_to,                // plant 25: the replay's done withheld
    input  logic         h_cs_n, h_rd_n, h_wr_n, h_a0,  // the host pins, as the host mux delivers them
    input  logic [7:0]   h_d,
    output logic         c_phim_cen_n, c_ic_n, c_cs_n, c_rd_n, c_wr_n, c_a0,  // the chip's pins
    output logic [7:0]   c_d,
    output logic         c_ss_hold, c_ss_we,         // IK2
    output logic [221:0] c_ss_d,
    input  logic [221:0] c_ss_q,
    input  logic [19:0]  c_ss_tap,
    input  logic         fm_replay_start,            // t2_halt: the load step (or the write of +17 word 7; tie 0 if unused)
    output logic         fm_replay_done,             // one clock: the chip is the slot's, frozen
    output logic         fm_replay_fault,            // one clock: the load step failed
    output logic         fm_ss_ready,                // frozen and the shadow's checksum current: +16 / +17 may be accessed
    input  logic         auto_ss_rd,
    input  logic         auto_ss_wr,
    input  logic [31:0]  auto_ss_data_in,
    input  logic [7:0]   auto_ss_device_idx,
    input  logic [15:0]  auto_ss_state_idx,
    input  logic [7:0]   auto_ss_base_device_idx,
    output logic [31:0]  auto_ss_data_out,
    output logic         auto_ss_ack,
    output logic         auto_ss_step                // from the clock after a write until its internal step ends
);
    import rzopm_pkg::*;
    localparam int TW = $clog2(REPLAY_TIMEOUT + 1);
    localparam logic [TW-1:0] TMO_END = REPLAY_TIMEOUT;

    // the chip's taps (IK2)
    logic       ncen, mrst_n, lat_a, lat_d, s1_a, s1_d, cen;
    logic [7:0] inlatch;
    logic [4:0] slot;
    assign {slot, inlatch, s1_d, s1_a, lat_d, lat_a, mrst_n} = c_ss_tap[19:2];
    assign ncen = !c_ss_tap[1];

    // the write accepted by the chip: the bus mirror's equation on the chip's own synchroniser
    logic acc_a, acc_d;                              // (a) one clock after the N edge that took s1
    always_ff @(posedge clk) begin
        acc_a <= ncen && mrst_n && s1_a;
        acc_d <= ncen && mrst_n && s1_d;
    end

    // ownership, service enables and the pins
    logic       own, rp_ic_n, rp_cs_n, rp_wr_n, rp_a0, svc, align_hit, align_stop;
    logic [7:0] rp_din;
    assign cen          = (fm_ce && !freeze) || (svc && svc_fm_ce && !align_stop);
    assign c_phim_cen_n = !cen;
    assign c_ic_n       = ic_n && (own ? rp_ic_n : 1'b1);
    assign c_cs_n       = own ? rp_cs_n : h_cs_n;
    assign c_rd_n       = own ? 1'b1 : h_rd_n;
    assign c_wr_n       = own ? rp_wr_n : h_wr_n;
    assign c_a0         = own ? rp_a0 : h_a0;
    assign c_d          = own ? rp_din : h_d;
    assign c_ss_hold    = freeze && !svc;

    // the shadow (rzopm_image, patch RZ1), the replay and the controller, unchanged RZ modules
    logic        img_pending, stg_we, ctl_rd_stage, my_rd;
    logic [4:0]  ctl_rd_word, rp_rd_word, stg_word, my_word;
    logic [2:0]  ctl_rd_lane, rp_rd_lane, stg_lane, my_lane;
    logic [7:0]  rd_byte, stg_byte;
    logic        pst_we;
    logic [25:0] pst_out;
    logic [255:0] stage;                             // (a) +17 as written, applied after the replay
    /* verilator lint_off PINCONNECTEMPTY */
    rzopm_image u_img (
        .clk(clk), .mrst_n(mrst_n), .ncen(ncen), .slot(slot),
        .accept(acc_a || acc_d), .accept_is_data(acc_d), .accept_byte(inlatch), .pending(img_pending),
        .rd_stage(own ? 1'b1 : (my_rd ? 1'b0 : ctl_rd_stage)),
        .rd_word(own ? rp_rd_word : (my_rd ? my_word : ctl_rd_word)),
        .rd_lane(own ? rp_rd_lane : (my_rd ? my_lane : ctl_rd_lane)), .rd_byte(rd_byte),
        .stg_we(stg_we), .stg_word(stg_word), .stg_lane(stg_lane), .stg_byte(stg_byte), .stg_lost(), .selector(),
        .pst_we(pst_we), .pst_in(stage[247:222]), .pst_out(pst_out));

    logic       rp_start, rp_kill, rp_done, rp_stuck;
    logic [7:0] rp_progress;
    rzopm_replay #(.RESET_HOST_EDGES(256), .RESET_CEN_EDGES(RESET_CEN_EDGES), .DRAIN_PHI1(36), .STROBE_EDGES(4),
        .WRITE_WAIT_PHI1(8), .COMMIT_WAIT_PHI1(40), .STEP_CEN_MAX(512), .TIMER_LEAD_CEN(0)) u_rp (
        .clk(clk), .rst(rst), .start(rp_start), .kill(rp_kill), .cen(cen), .ncen(ncen), .mrst_n(mrst_n),
        .lat_a(lat_a), .lat_d(lat_d), .s1_a(s1_a), .s1_d(s1_d), .acc_a(acc_a), .acc_d(acc_d),
        .img_pending(img_pending), .rd_word(rp_rd_word), .rd_lane(rp_rd_lane), .rd_byte(rd_byte),
        .ic_n(rp_ic_n), .cs_n(rp_cs_n), .wr_n(rp_wr_n), .a0(rp_a0), .din(rp_din),
        .busy(), .done(rp_done), .stuck(rp_stuck), .progress(rp_progress));

    logic        hold_cert, rq_valid, rq_ready, rs_valid;
    logic [3:0]  rq_op, rs_status, ctl_err;
    logic [5:0]  rq_index;
    logic [63:0] rq_data, rs_data;
    logic [2:0]  ctl_phase;
    always_ff @(posedge clk) hold_cert <= freeze && h_cs_n && h_wr_n;
    rzopm_ctl #(.CEN_SERVICE_MAX(64), .DRAIN_PHI1(36), .STUCK_PHI1(96)) u_ctl (
        .clk(clk), .rst(rst), .hold_cert(hold_cert), .parent_ic_n(ic_n),
        .cpu_cs_n(h_cs_n), .cpu_rd_n(h_rd_n), .cpu_wr_n(h_wr_n),
        .sx_req_valid(rq_valid), .sx_req_ready(rq_ready), .sx_req_op(rq_op), .sx_req_index(rq_index),
        .sx_req_data(rq_data), .sx_rsp_valid(rs_valid), .sx_rsp_ready(1'b1), .sx_rsp_status(rs_status),
        .sx_rsp_data(rs_data), .cen(cen), .ncen(ncen), .mrst_n(mrst_n), .mir_idle(1'b1), .img_pending(img_pending),
        .dg_overlap(1'b0), .dg_dropped(1'b0), .dg_reaccept(1'b0),
        .img_rd_stage(ctl_rd_stage), .img_rd_word(ctl_rd_word), .img_rd_lane(ctl_rd_lane), .img_rd_byte(rd_byte),
        .stg_we(stg_we), .stg_word(stg_word), .stg_lane(stg_lane), .stg_byte(stg_byte),
        .rp_start(rp_start), .rp_kill(rp_kill), .rp_done(rp_done && !plant_rp_to), .rp_stuck(rp_stuck),
        .rp_progress(rp_progress), .sx_phase(ctl_phase), .sx_owned(own), .sx_muted(), .sx_error(ctl_err), .sx_diag());
    /* verilator lint_on PINCONNECTEMPTY */

    // +17: the chip's IK2 vector and the shadow's in-flight state, read live; writes go to the staging register
    logic [255:0] live17;
    logic         hit16, hit17;
    assign live17 = {8'd0, pst_out, c_ss_q};
    assign hit16  = auto_ss_device_idx == auto_ss_base_device_idx + 8'd16;
    assign hit17  = auto_ss_device_idx == auto_ss_base_device_idx + 8'd17 && auto_ss_state_idx < 16'd8;
    assign c_ss_d = stage[221:0];
    always_ff @(posedge clk)
        if (auto_ss_wr && hit17 && freeze && !fo_ss) stage[32*auto_ss_state_idx[2:0] +: 32] <= auto_ss_data_in;

    // the sequencer: +16 accesses, the freeze checksum, the load step
    typedef enum logic [3:0] { S_IDLE, S_RD, S_OPWAIT, S_SWEEP, S_COMMIT, S_REPLAY, S_ALIGN, S_APPLY, S_RESEAL,
                               S_DONE, S_FAULT } state_e;
    typedef enum logic { N_ACK, N_BEGIN } next_e;
    state_e      st;
    next_e       nx;                                 // (a) where S_OPWAIT goes after the response
    logic        armed, ack16, sealed, loading, wr_err, start_p;
    logic        wq_v;                               // (a) a +16 write taken, not yet served
    logic [5:0]  wq_i;                               // (a) its word
    logic [31:0] wq_d;                               // (a) its data
    logic [5:0]  k16;                                // (a) the +16 word being served
    logic [31:0] lo16, q16;                          // (a) the low half written; the word read
    logic [15:0] chk, sum;                           // (a) the image checksum; the sweep's running sum
    logic [7:0]  sw_i;                               // (a) the sweep's lane counter (words 1-30 x 8)
    logic        sw_v, sw_par;                       // (a) a byte arrives this clock, and its lane's parity
    logic [2:0]  ln;                                 // (a) the +16 read's lane counter
    logic [TW-1:0] tmo;                              // (a) the load step's clock count
    logic        rd16, wr16;
    assign rd16 = auto_ss_rd && hit16;
    assign wr16 = auto_ss_wr && hit16;

    assign my_rd   = (st == S_RD) || (st == S_SWEEP) || (st == S_RESEAL);
    assign align_hit  = c_ss_q[5:0] == stage[5:0];
    assign align_stop = (st == S_ALIGN) && align_hit;
    assign pst_we  = (st == S_APPLY);
    assign c_ss_we = (st == S_APPLY);

    always_ff @(posedge clk) begin
        fm_replay_done  <= 1'b0;
        fm_replay_fault <= 1'b0;
        ack16 <= 1'b0;
        if (fm_replay_start || (auto_ss_wr && hit17 && auto_ss_state_idx == 16'd7 && freeze && !fo_ss)) start_p <= 1'b1;
        if (!rd16 && !wr16) armed <= 1'b1;
        // a +16 write is taken in its one clock, whatever runs, and served from S_IDLE
        if (wr16 && armed && !wq_v) begin
            armed <= 1'b0;
            if (!fo_ss && freeze && auto_ss_state_idx < 16'd62) begin
                wq_v <= 1'b1; wq_i <= auto_ss_state_idx[5:0]; wq_d <= auto_ss_data_in;
            end
        end
        if (!freeze) sealed <= 1'b0;
        if (rq_valid && rq_ready) rq_valid <= 1'b0;
        // the checksum sweep's accumulate, one clock behind its address
        sw_v <= 1'b0;
        if (sw_v) sum <= sum + (sw_par ? {rd_byte, 8'h00} : {8'h00, rd_byte});
        if (rst) begin
            st <= S_IDLE; nx <= N_ACK; armed <= 1'b1; sealed <= 1'b0; loading <= 1'b0; wr_err <= 1'b0; start_p <= 1'b0;
            wq_v <= 1'b0; wq_i <= 6'd0; wq_d <= 32'd0;
            rq_valid <= 1'b0; rq_op <= OP_STATUS; rq_index <= 6'd0; rq_data <= 64'd0; svc <= 1'b0;
            chk <= 16'd0; sum <= 16'd0; sw_i <= 8'd0; ln <= 3'd0; k16 <= 6'd0; lo16 <= 32'd0; q16 <= 32'd0;
            tmo <= '0; my_word <= 5'd0; my_lane <= 3'd0; sw_par <= 1'b0;
        end else begin
            tmo <= tmo + 1'b1;
            case (st)
                S_IDLE: begin
                    if (start_p) begin
                        // the load step: no +16 written, a +16 write error or FO-SS fail it before the chip is touched
                        start_p <= 1'b0; tmo <= '0;
                        if (wr_err || !loading || fo_ss) st <= S_FAULT;
                        else begin svc <= 1'b1; rq_op <= OP_COMMIT; rq_valid <= 1'b1; st <= S_COMMIT; end
                    end else if (freeze && !sealed && !loading) begin
                        sum <= 16'd0; sw_i <= 8'd0; st <= S_SWEEP;
                    end else if (wq_v) begin
                        wq_v <= 1'b0; k16 <= wq_i;
                        if (wq_i == 6'd0) begin
                            // the first +16 word of a load: ctl to STAGE (from ERROR by RECOVER, from a phase by ABORT)
                            lo16 <= wq_d; loading <= 1'b1; wr_err <= 1'b0;
                            if (ctl_phase == PH_ERROR) begin rq_op <= OP_RECOVER; nx <= N_BEGIN; end
                            else if (ctl_phase != PH_NORMAL) begin rq_op <= OP_ABORT; nx <= N_BEGIN; end
                            else begin rq_op <= OP_RESTORE_BEGIN; nx <= N_ACK; end
                            rq_valid <= 1'b1; st <= S_OPWAIT;
                        end else if (!wq_i[0]) lo16 <= wq_d;
                        else begin
                            rq_op <= OP_WRITE; rq_index <= {1'b0, wq_i[5:1]};
                            rq_data <= {wq_d, lo16}; rq_valid <= 1'b1; nx <= N_ACK; st <= S_OPWAIT;
                        end
                    end else if (rd16 && armed && !ack16) begin
                        armed <= 1'b0; k16 <= auto_ss_state_idx[5:0];
                        if (auto_ss_state_idx >= 16'd62) begin q16 <= 32'd0; ack16 <= 1'b1; end
                        else if (auto_ss_state_idx[5:1] == 5'd0) begin
                            q16 <= auto_ss_state_idx[0] ? {16'h0000, chk} : {8'h00, 8'(IMAGE_WORDS), SCHEMA_ID};
                            ack16 <= 1'b1;
                        end else begin
                            my_word <= auto_ss_state_idx[5:1]; my_lane <= {auto_ss_state_idx[0], 2'b00}; ln <= 3'd0;
                            st <= S_RD;
                        end
                    end
                end
                S_RD: begin
                    // four lanes, one a clock; each byte one clock after its address
                    if (ln != 3'd0) q16[8*(ln-3'd1) +: 8] <= rd_byte;
                    if (ln == 3'd4) begin ack16 <= 1'b1; st <= S_IDLE; end
                    else begin ln <= ln + 3'd1; my_lane <= my_lane + 3'd1; end
                end
                S_OPWAIT: begin
                    if (rs_valid) begin
                        if (rs_status != ST_OK && rq_op != OP_RECOVER && rq_op != OP_ABORT) wr_err <= 1'b1;
                        case (nx)
                            N_BEGIN: begin rq_op <= OP_RESTORE_BEGIN; rq_valid <= 1'b1; nx <= N_ACK; end
                            default: st <= S_IDLE;
                        endcase
                    end
                end
                S_SWEEP, S_RESEAL: begin
                    // words 1-30, lanes 0-7: the ctl seal's sum of 16-bit halves
                    my_word <= (sw_i >= 8'd240) ? 5'd30 : 5'(sw_i[7:3]) + 5'd1; my_lane <= sw_i[2:0];
                    if (sw_i != 8'd0) begin sw_v <= 1'b1; sw_par <= my_lane[0]; end
                    if (sw_i == 8'd240) begin sw_i <= 8'd241; end
                    else if (sw_i == 8'd241) begin
                        chk <= sum + (sw_par ? {rd_byte, 8'h00} : {8'h00, rd_byte}); sealed <= 1'b1;
                        sw_v <= 1'b0;
                        if (st == S_RESEAL) st <= S_DONE; else st <= S_IDLE;
                    end else sw_i <= sw_i + 8'd1;
                end
                S_COMMIT: begin
                    if (rs_valid) st <= (rs_status == ST_OK) ? S_REPLAY : S_FAULT;
                end
                S_REPLAY: begin
                    if (ctl_phase == PH_ERROR) st <= S_FAULT;
                    else if (rp_done && !plant_rp_to) st <= S_ALIGN;
                end
                S_ALIGN: begin
                    // enables pass until the chip's frame position is the slot's, then stop
                    if (align_hit && !own) begin svc <= 1'b0; st <= S_APPLY; end
                end
                S_APPLY: begin sum <= 16'd0; sw_i <= 8'd0; st <= S_RESEAL; end
                S_DONE: begin fm_replay_done <= 1'b1; loading <= 1'b0; st <= S_IDLE; end
                S_FAULT: begin fm_replay_fault <= 1'b1; svc <= 1'b0; loading <= 1'b0; st <= S_IDLE; end
                default: st <= S_IDLE;
            endcase
            if ((st == S_COMMIT || st == S_REPLAY || st == S_ALIGN) && tmo == TMO_END) st <= S_FAULT;
        end
    end
    assign fm_ss_ready = freeze && sealed;
    assign auto_ss_step = start_p || wq_v || (st == S_OPWAIT) || (st == S_COMMIT) || (st == S_REPLAY) || (st == S_ALIGN) ||
                          (st == S_APPLY) || (st == S_RESEAL) || (st == S_DONE) || (st == S_FAULT);

    // the bus: +17 answers at once (as JT6295 and t2_audio), +16 with its ack
    always_comb begin
        auto_ss_data_out = 32'd0;
        auto_ss_ack      = 1'b0;
        if ((auto_ss_rd || auto_ss_wr) && hit17) begin
            auto_ss_data_out = live17[32*auto_ss_state_idx[2:0] +: 32];
            auto_ss_ack      = 1'b1;
        end else if (ack16) begin
            auto_ss_data_out = q16;
            auto_ss_ack      = 1'b1;
        end
    end
    logic unused_t2;
    assign unused_t2 = &{1'b0, c_ss_tap[0], ctl_err, rs_data, k16, auto_ss_state_idx[15:6], stage[255:248]};
endmodule
`default_nettype wire
