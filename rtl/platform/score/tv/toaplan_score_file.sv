// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_score_file.sv lines 1-140, TheJesusFish, GPL-3.0-or-later.
// Modified: a restore walk that does not match, or an abandoned hold, is a failure; after four in a boot no scan runs, so the table is never marked restored and the file's bank is left alone (H3; patches/toaplan_score_file_h3.patch); the score word for save states, {bank valid, restore pending, initialized}, and its load (S; patches/toaplan_score_file_s.patch).
// SPDX-License-Identifier: GPL-3.0-or-later
// Optional index-2 tail: HSC1, big-endian title ID, and declared score bytes.
// FixEight keeps its legacy 128-byte EEPROM at the front of the file.
module toaplan_score_file (
    input  logic        clk, reset, live, frame_start, prefix_eeprom, scan_block,
    input  logic        restore_initialized, restored_initialized,
    output logic        initialized,
    input  logic        rx, tx, wr,
    input  logic [26:0] host_addr,
    input  logic [7:0]  host_data,
    output logic [7:0]  upload_data,
    input  logic        osd, autosave, save_command,
    output logic        upload_request,
    input  logic        layout_valid,
    input  logic [31:0] title_id,
    input  logic [8:0]  score_bytes,
    input  logic        changed_during_capture,
    input  logic        paused,
    output logic        hold_request,
    output logic        walk_start, walk_restore, walk_check_guards,
    input  logic        walk_done, walk_matched, capture,
    input  logic        abandon,    // H3: the hold not granted in time, or the walk stalled under it
    input  logic        st_load,    // S: the score word of a save-state slot
    input  logic [1:0]  st_in,      // S: {restore pending, initialized} as saved
    output logic [2:0]  st_word,    // S: {bank valid, restore pending, initialized}
    input  logic [7:0]  walk_offset, capture_data,
    output logic [7:0]  walk_data
);
    typedef enum logic [1:0] {IDLE, SCAN, ACQUIRE, APPLY} state_t;
    state_t state;
    logic bank, valid, dirty, restore_pending, collision, differs;
    logic rx_q, tx_q, rx_bad, tx_complete, osd_q, command_q;
    logic [8:0] rx_count;
    logic [7:0] score_ram [0:511];
    logic [7:0] host_q;
    logic [2:0] fails;    // H3: failed restore attempts this boot
    logic gave_up;        // H3: the fourth failed: no scan until the next boot
    wire [26:0] prefix = prefix_eeprom ? 27'd128 : 27'd0;
    wire [26:0] local_addr = host_addr-prefix;
    wire [8:0] file_bytes = score_bytes+9'd8;
    wire [7:0] offset = local_addr[7:0]-8'd8;
    wire [63:0] header = {32'h48534331,title_id};
    wire [7:0] header_byte = header[63-{local_addr[2:0],3'b000}-:8];
    wire rx_tail = rx && layout_valid && host_addr>=prefix && wr;
    wire rx_in_order = local_addr=={18'd0,rx_count} && rx_count<file_bytes;
    wire rx_payload = rx_tail && rx_in_order && local_addr>=27'd8;
    wire scan = state==IDLE && frame_start && live && layout_valid && !scan_block && !rx && !tx && !gave_up;
    wire apply = state==ACQUIRE && paused && live;
    wire publish = state==SCAN && walk_done && walk_matched && !collision &&
                   !changed_during_capture && !tx && !rx;

    assign walk_start = scan || apply;
    assign walk_restore = apply;
    assign walk_check_guards = !initialized;
    assign hold_request = state==ACQUIRE || state==APPLY;
    assign st_word = {valid, restore_pending, initialized};    // S
    assign upload_data = !tx || !valid || !layout_valid || local_addr>={18'd0,file_bytes} ?
                         8'd0 : local_addr<27'd8 ? header_byte : host_q;

    always_ff @(posedge clk) begin
        walk_data <= score_ram[{bank,walk_offset}];
        host_q <= score_ram[{bank,offset}];
        if (rx_payload) score_ram[{!bank,offset}] <= host_data;
        else if (state==SCAN && capture) score_ram[{!bank,walk_offset}] <= capture_data;
    end

    always_ff @(posedge clk) begin
        rx_q <= rx;
        tx_q <= tx;
        osd_q <= osd;
        command_q <= save_command;
        upload_request <= 1'b0;
        if (reset) begin
            state <= IDLE;
            bank <= 1'b0;
            valid <= 1'b0;
            dirty <= 1'b0;
            restore_pending <= 1'b0;
            initialized <= 1'b0;
            collision <= 1'b0;
            differs <= 1'b0;
            rx_count <= 0;
            rx_bad <= 1'b0;
            tx_complete <= 1'b0;
            fails <= '0;       // H3
            gave_up <= 1'b0;   // H3
        end else begin
            if (rx_tail) begin
                if (!rx_in_order || (rx_count<9'd8 && host_data!=header_byte)) rx_bad <= 1'b1;
                if (rx_in_order) rx_count <= rx_count+1'b1;
            end else if (!rx && rx_q) begin
                rx_count <= 0;
                rx_bad <= 1'b0;
                if (layout_valid && !rx_bad && rx_count==file_bytes) begin
                    bank <= !bank;
                    valid <= 1'b1;
                    dirty <= 1'b0;
                    restore_pending <= 1'b1;
                end
            end

            if (!tx) tx_complete <= 1'b0;
            else if (layout_valid && local_addr=={18'd0,file_bytes}) tx_complete <= 1'b1;
            if (!tx && tx_q && tx_complete) dirty <= 1'b0;

            if (live && layout_valid && !tx &&
                ((valid && dirty && autosave && osd && !osd_q) || (save_command && !command_q)))
                upload_request <= 1'b1;

            if (!live) begin
                state <= IDLE;
                initialized <= 1'b0;
                if (valid) restore_pending <= 1'b1;
                fails <= '0;       // H3
                gave_up <= 1'b0;   // H3
            end else case (state)
                IDLE: if (scan) begin
                    state <= SCAN;
                    collision <= changed_during_capture;
                    differs <= 1'b0;
                end
                SCAN: begin
                    if (changed_during_capture) collision <= 1'b1;
                    if (capture && capture_data!=walk_data) differs <= 1'b1;
                    if (walk_done) begin
                        state <= IDLE;
                        if (publish) begin
                            if (restore_pending) state <= ACQUIRE;
                            else begin
                                initialized <= 1'b1;
                                bank <= !bank;
                                valid <= 1'b1;
                                if (valid && differs) dirty <= 1'b1;
                            end
                        end
                    end
                end
                ACQUIRE: if (abandon) begin    // H3: nothing written; one failure
                    state <= IDLE;
                    fails <= fails+3'd1;
                    if (fails==3'd3) gave_up <= 1'b1;
                end else if (apply) state <= APPLY;
                APPLY: if (abandon) begin    // H3: stalled under the hold: give up
                    state <= IDLE;
                    gave_up <= 1'b1;
                end else if (walk_done) begin
                    if (walk_matched) begin
                        restore_pending <= 1'b0;
                        initialized <= 1'b1;
                    end else begin    // H3: a guard moved; one failure
                        fails <= fails+3'd1;
                        if (fails==3'd3) gave_up <= 1'b1;
                    end
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
            if (live && restore_initialized) initialized <= restored_initialized;
            if (live && st_load) begin    // S: a slot taken before its table was ready restores again
                state <= IDLE;
                initialized <= st_in[0];
                restore_pending <= valid && (st_in[1] || !st_in[0]);
            end
        end
    end
endmodule
