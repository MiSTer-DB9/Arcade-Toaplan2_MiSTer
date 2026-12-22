// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_state_hps.sv lines 1-82, TheJesusFish, GPL-3.0-or-later.
// Modified: the board halt (t2_halt) in place of the session, the stream and the file's checks and failures carried
// through, and an answer for every request: busy, cancelled, each refusal and failure (H1); see
// patches/toaplan_state_hps_h1.patch. The file's debug read-back passed through (H2); see patches/toaplan_state_hps_h2.patch.
// A game reset cancels the file's operation, a load's timeout reported as a load's, and the slot advanced after a save
// completes (H3); see patches/toaplan_state_hps_h3.patch. A failure before any live write reported to the halt (H4); see
// patches/toaplan_state_hps_h4.patch.
// SPDX-License-Identifier: GPL-3.0-or-later
module toaplan_state_hps #(parameter integer READBACK = 0) (
    input  logic clk, rst, media_ready, inhibit,
    input  logic [10:0] keys,
    input  logic [31:0] buttons,
    input  logic [1:0] menu_slot,
    input  logic auto_next, menu_save, menu_load,
    output logic claim, slot_update, info_req,
    output logic [1:0] selected_slot,
    output logic [7:0] info,

    // H1: the board halt
    output logic halt_req, halt_load,       // hold the machine for the file (level); the hold is for a load
    input  logic halt_ready,                // every owner held, acknowledged and quiesced
    output logic halt_release,              // the transfer is over (one clock)
    output logic halt_fail,                 // a failure after the first live write (one clock): the board-reset path
    output logic halt_untouched,            // H4: a failure before any live write (one clock): released at its own positions
    input  logic halt_abort,                // the halt gave up (one clock): a board reset, or released untouched
    input  logic [18:0] stream_words,
    input  logic [31:0] game_id,
    output logic [18:0] stream_index,
    output logic stream_capture, stream_restore,
    output logic [63:0] stream_data,
    input  logic stream_valid, stream_ready, stream_fault,
    input  logic [63:0] stream_q,
    // the file's verify-pass tap and the checker's verdict
    output logic chk_valid,
    output logic [18:0] chk_index,
    output logic [63:0] chk_word,
    input  logic chk_refuse,
    input  logic [7:0] chk_code,

    output logic mem_request, mem_write,
    output logic [28:0] mem_addr,
    output logic [63:0] mem_data,
    input  logic mem_ready, mem_response,
    input  logic [63:0] mem_result,
    // H2: the file's pass 3 compare (READBACK 1, debug build)
    output logic rb_check,
    output logic [63:0] rb_slot
);
    wire command_valid, command_load, command_busy, file_busy, file_done, rejected, file_load, file_failed, fail_live;
    wire [1:0] command_slot;
    wire [7:0] reject_code;
    logic pending, request_load;
    logic [1:0] request_slot;
    wire launch = pending && media_ready && !inhibit;
    assign claim = pending || command_valid || file_busy;
    assign halt_load = file_load;
    assign halt_release = file_done;
    assign halt_fail = file_failed && fail_live;
    assign halt_untouched = file_failed && !fail_live;   // H4: a paused board redraws instead of staying black

    toaplan_state_controls controls (
        .clk(clk),.reset(rst),.available(media_ready && !claim),.advance(file_done && !request_load),
        .advance_slot(request_slot),.ps2_key(keys),.buttons(buttons),
        .menu_slot(menu_slot),.auto_next(auto_next),.menu_save(menu_save),.menu_load(menu_load),
        .selected_slot(selected_slot),.slot_update(slot_update),.command_valid(command_valid),
        .command_load(command_load),.command_slot(command_slot),.command_busy(command_busy)
    );
    logic [24:0] help_time;
    logic advance_q;    // H3: the advance's slot_update, not reported over the save's done message
    always_ff @(posedge clk) advance_q <= file_done && !request_load;
    always_ff @(posedge clk) begin
        info_req <= 0;
        if (rst) begin
            pending <= 0;
            help_time <= 0;
        end else if (!media_ready) begin
            // H1: the halt's own board reset, or a request waiting or arriving as the board goes away, is answered
            if (halt_abort || pending || command_valid || command_busy || file_busy) begin   // H3: the file's too
                info_req <= 1;
                info <= !halt_abort ? t2_state_pkg::INFO_CANCELLED :
                        request_load ? t2_state_pkg::INFO_FAILED : t2_state_pkg::INFO_CPU_BUSY;
            end
            pending <= 0;
            help_time <= 0;
        end else begin
            if (command_valid) begin
                pending <= 1;
                request_slot <= command_slot;
                request_load <= command_load;
            end else if (launch) pending <= 0;
            if (!buttons[13] || claim || slot_update || &help_time) help_time <= 0;
            else help_time <= help_time+1'b1;
            if (rejected || file_failed || halt_abort || file_done || command_busy || (slot_update && !command_valid && !advance_q) ||
                (&help_time && buttons[13])) begin
                info_req <= 1;
                if (halt_abort) info <= request_load ? t2_state_pkg::INFO_LOAD_BUSY : t2_state_pkg::INFO_CPU_BUSY;
                else if (file_failed) info <= fail_live ? t2_state_pkg::INFO_FAILED :
                                               request_load ? t2_state_pkg::INFO_LOAD_TIMEOUT : t2_state_pkg::INFO_TIMEOUT;
                else if (rejected) info <= reject_code;
                else if (file_done) info <= 8'd6+{5'd0,request_slot,request_load};
                else if (command_busy) info <= t2_state_pkg::INFO_BUSY;
                else if (slot_update) info <= 8'd2+{6'd0,selected_slot};
                else info <= 8'd1;
            end
        end
    end

    toaplan_state_file #(.READBACK(READBACK)) slots (
        .clk(clk),.reset(rst || halt_abort || !media_ready),.command(launch),.save(!request_load),.slot(request_slot),.game_id(game_id),
        .payload_words(stream_words),.busy(file_busy),.hold_request(halt_req),.load_active(file_load),
        .held(halt_ready),.done(file_done),.rejected(rejected),.state_index(stream_index),
        .capture_request(stream_capture),.capture_valid(stream_valid),.capture_word(stream_q),
        .restore_valid(stream_restore),.restore_word(stream_data),.restore_ready(stream_ready),
        .mem_request(mem_request),.mem_write(mem_write),.mem_addr(mem_addr),.mem_data(mem_data),
        .mem_ready(mem_ready),.mem_response(mem_response),.mem_result(mem_result),
        .chk_valid(chk_valid),.chk_index(chk_index),.chk_word(chk_word),.chk_refuse(chk_refuse),.chk_code(chk_code),
        .reject_code(reject_code),.stream_fault(stream_fault),.failed(file_failed),.fail_live(fail_live),
        .rb_check(rb_check),.rb_slot(rb_slot)
    );
endmodule
