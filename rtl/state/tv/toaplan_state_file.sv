// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_state_file.sv lines 1-187, TheJesusFish, GPL-3.0-or-later.
// Modified: the header words and their positions from t2_state_pkg (F1), a pass-1 tap with a refusal code per check
// (F2), a bound on every wait and a failure exit (F3); see patches/toaplan_state_file_f.patch. A debug-only third
// pass reading a load back (F4); see patches/toaplan_state_file_f4.patch. The wait timer cleared at every hand-over (F5);
// see patches/toaplan_state_file_f5.patch. A save clears the slot's size before its first data write (F6); see
// patches/toaplan_state_file_f6.patch.
// SPDX-License-Identifier: GPL-3.0-or-later
module toaplan_state_file #(
    parameter [28:0] BASE = 29'h07c00000, // 0x3e000000 in byte addresses
    parameter integer SLOT_BITS = 19, // log2 of 64-bit words in each slot
    parameter integer READBACK = 0 // F4: 1 reads every word back after a load's last write
) (
    input  wire clk, reset,
    input  wire command, save,
    input  wire [1:0] slot,
    input  wire [31:0] game_id,
    input  wire [SLOT_BITS-1:0] payload_words,
    output wire busy, hold_request, load_active,
    input  wire held,
    output reg  done, rejected,

    output wire [SLOT_BITS-1:0] state_index,
    output wire capture_request,
    input  wire capture_valid,
    input  wire [63:0] capture_word,
    output wire restore_valid,
    output wire [63:0] restore_word,
    input  wire restore_ready,

    output wire mem_request, mem_write,
    output wire [28:0] mem_addr,
    output wire [63:0] mem_data,
    input  wire mem_ready, mem_response,
    input  wire [63:0] mem_result,
    // F2: each payload word of the verify pass, and the checker's verdict at its end
    output wire chk_valid,
    output wire [SLOT_BITS-1:0] chk_index,
    output wire [63:0] chk_word,
    input  wire chk_refuse,
    input  wire [7:0] chk_code,
    output reg  [7:0] reject_code,
    // F3: the stream's fault, and the failure exit (fail_live: after the first live write)
    input  wire stream_fault,
    output reg  failed, fail_live,
    // F4: pass 3's compare: the owner's word on capture_word against the slot's
    output wire rb_check,
    output wire [63:0] rb_slot
);
    localparam [63:0] SIGNATURE = {t2_state_pkg::SCHEMA, t2_state_pkg::MAGIC};
    localparam [SLOT_BITS-1:0] FIRST_WORD = SLOT_BITS'(t2_state_pkg::H_PAYLOAD);
    localparam [SLOT_BITS-1:0] W_CONTROL = SLOT_BITS'(t2_state_pkg::H_CONTROL);
    localparam [SLOT_BITS-1:0] W_SIGNATURE = SLOT_BITS'(t2_state_pkg::H_SIGNATURE);
    localparam [SLOT_BITS-1:0] W_CHECK = SLOT_BITS'(t2_state_pkg::H_CHECK);
    localparam [SLOT_BITS-1:0] MAX_WORDS = {SLOT_BITS{1'b1}} - 2'd2;
    typedef enum logic [3:0] {
        IDLE, READ_WORD, RECEIVE, WAIT_HOLD, CAPTURE, WRITE_WORD,
        CRC_BYTES, APPLY_WORD, WRITE_SIGNATURE, WRITE_CHECK,
        PUBLISH, CLEAR_SIZE
    } phase_t;
    phase_t phase;
    reg saving, applying;
    reg [28:0] slot_base;
    reg [SLOT_BITS-1:0] addr, words, index;
    reg [31:0] id, marker, crc, check_crc;
    reg [63:0] word_data;
    reg [2:0] byte_count;
    reg [25:0] wait_t;    // F3: clocks in the current wait
    reg wrote;            // F3: pass 2 has issued a live write
    reg verifying;        // F4: pass 3 runs
    wire waiting = phase == READ_WORD || phase == RECEIVE || phase == WRITE_WORD || phase == WRITE_SIGNATURE ||
                   phase == WRITE_CHECK || phase == PUBLISH || phase == WAIT_HOLD || phase == CAPTURE ||
                   phase == APPLY_WORD || phase == CLEAR_SIZE;
    wire [25:0] bound = (phase == WAIT_HOLD || phase == CAPTURE || phase == APPLY_WORD) ? 26'h3FFFFFF :
                        26'(t2_state_pkg::DDR_BOUND);   // F3: the stream's waits behind the transport's own bounds
    wire timeout = waiting && wait_t == bound;
    assign chk_valid = phase == RECEIVE && mem_response && !saving && !applying && addr >= FIRST_WORD;
    assign chk_index = index;
    assign chk_word = mem_result;
    assign rb_check = verifying && phase == CAPTURE && capture_valid;
    assign rb_slot = word_data;

    // DDR returns a read on a later cycle and preserves accepted write order.
    assign busy = phase != IDLE;
    assign hold_request = busy && (saving || applying);
    assign load_active = busy && applying;
    assign state_index = index;
    assign capture_request = phase == CAPTURE;
    assign restore_valid = phase == APPLY_WORD;
    assign restore_word = word_data;
    assign mem_write = phase == WRITE_WORD || phase == WRITE_SIGNATURE ||
                       phase == WRITE_CHECK || phase == PUBLISH || phase == CLEAR_SIZE;
    assign mem_request = mem_write || phase == READ_WORD;
    assign mem_addr = slot_base | {{(29-SLOT_BITS){1'b0}}, phase == CLEAR_SIZE ? W_CONTROL : addr};
    wire [31:0] size32 = (32'(words) + 32'd2) << 1;
    // F6: the old count with size 0, so the host never copies a half-written slot
    assign mem_data = (phase == CLEAR_SIZE) ? {32'd0,marker - 32'd1} :
                      (phase == PUBLISH) ? {size32,marker} :
                      (phase == WRITE_SIGNATURE) ? SIGNATURE :
                      (phase == WRITE_CHECK) ? {id,~crc} : word_data;

    function automatic [31:0] crc8(input [31:0] previous, input [7:0] data);
        reg [31:0] value;
        value = previous ^ {24'd0,data};
        for (integer b = 0; b < 8; b = b + 1)
            value = (value >> 1) ^ (value[0] ? 32'hedb88320 : 32'd0);
        return value;
    endfunction
    wire [31:0] crc_next = crc8(crc,word_data[7:0]);

    always @(posedge clk) begin
        if (reset || !waiting || (phase == READ_WORD && mem_ready) || (phase == RECEIVE && mem_response) ||
            (phase == CAPTURE && capture_valid) || (phase == APPLY_WORD && restore_ready) ||
            (phase == WAIT_HOLD && held) || (mem_write && mem_ready)) wait_t <= 26'd0;   // F5: every hand-over
        else wait_t <= wait_t + 26'd1;
    end

    always @(posedge clk) begin
        done <= 0;
        rejected <= 0;
        failed <= 0;
        if (reset) begin
            phase <= IDLE;
            saving <= 0;
            applying <= 0;
            wrote <= 0;
            verifying <= 0;
            fail_live <= 0;
            reject_code <= 8'd0;
        end else if (timeout || (stream_fault && ((phase == CAPTURE && !verifying) || phase == APPLY_WORD))) begin
            // F3: a wait past its bound or a stream fault ends the attempt; nothing is published
            failed <= 1;
            fail_live <= wrote;
            wrote <= 0;
            verifying <= 0;
            phase <= IDLE;
        end else case (phase)
            IDLE: if (command) begin
                if (payload_words == 0 || payload_words > MAX_WORDS) begin
                    rejected <= 1;
                    reject_code <= t2_state_pkg::INFO_OTHER_VER;
                end else begin
                    wrote <= 0;
                    saving <= save;
                    applying <= 0;
                    slot_base <= BASE | (29'(slot) << SLOT_BITS);
                    id <= game_id;
                    words <= payload_words;
                    addr <= 0;
                    index <= 0;
                    crc <= '1;
                    phase <= READ_WORD;
                end
            end
            READ_WORD: if (mem_ready) phase <= RECEIVE;
            RECEIVE: if (mem_response) begin
                case (addr)
                    W_CONTROL: if (saving) begin
                        marker <= mem_result[31:0] + 32'd1;
                        addr <= FIRST_WORD;
                        phase <= WAIT_HOLD;
                    end else if (mem_result[63:32] == size32) begin
                        addr <= W_SIGNATURE;
                        phase <= READ_WORD;
                    end else begin
                        rejected <= 1;
                        reject_code <= mem_result[63:32] == 32'd0 ? t2_state_pkg::INFO_EMPTY : t2_state_pkg::INFO_OTHER_VER;
                        phase <= IDLE;
                    end
                    W_SIGNATURE: if (mem_result == SIGNATURE) begin
                        addr <= W_CHECK;
                        phase <= READ_WORD;
                    end else begin
                        rejected <= 1;
                        reject_code <= t2_state_pkg::INFO_OTHER_VER;
                        phase <= IDLE;
                    end
                    W_CHECK: if (mem_result[63:32] == id) begin
                        check_crc <= mem_result[31:0];
                        addr <= FIRST_WORD;
                        phase <= READ_WORD;
                    end else begin
                        rejected <= 1;
                        reject_code <= t2_state_pkg::INFO_OTHER_GAME;
                        phase <= IDLE;
                    end
                    default: begin
                        word_data <= mem_result;
                        byte_count <= 0;
                        phase <= verifying ? CAPTURE : applying ? APPLY_WORD : CRC_BYTES;
                    end
                endcase
            end
            WAIT_HOLD: if (held) phase <= saving ? CAPTURE : READ_WORD;
            CAPTURE: if (capture_valid && verifying) begin
                // F4: the compare is outside (rb_check); the next word, or done after the last
                if (index == words - 1'd1) begin
                    done <= 1;
                    verifying <= 0;
                    phase <= IDLE;
                end else begin
                    index <= index + 1'd1;
                    addr <= addr + 1'd1;
                    phase <= READ_WORD;
                end
            end else if (capture_valid) begin
                word_data <= capture_word;
                byte_count <= 0;
                phase <= index == 0 ? CLEAR_SIZE : WRITE_WORD;
            end
            CLEAR_SIZE: if (mem_ready) phase <= WRITE_WORD;
            WRITE_WORD: if (mem_ready) phase <= CRC_BYTES;
            CRC_BYTES: begin
                crc <= crc_next;
                word_data <= word_data >> 8;
                byte_count <= byte_count + 1'd1;
                if (byte_count == 3'd7) begin
                    if (index != words - 1'd1) begin
                        index <= index + 1'd1;
                        addr <= addr + 1'd1;
                        phase <= saving ? CAPTURE : READ_WORD;
                    end else if (saving) begin
                        addr <= W_SIGNATURE;
                        phase <= WRITE_SIGNATURE;
                    end else if (~crc_next != check_crc) begin
                        rejected <= 1;
                        reject_code <= t2_state_pkg::INFO_BAD_DATA;
                        phase <= IDLE;
                    end else if (!chk_refuse) begin
                        // Only the second pass may write live state. The host
                        // fills the slots at launch, never during a transaction.
                        applying <= 1;
                        index <= 0;
                        addr <= FIRST_WORD;
                        phase <= WAIT_HOLD;
                    end else begin
                        rejected <= 1;
                        reject_code <= chk_code;
                        phase <= IDLE;
                    end
                end
            end
            APPLY_WORD: if (restore_ready) begin
                wrote <= 1;
                if (index == words - 1'd1 && READBACK != 0) begin
                    // F4: pass 3 reads every word back before done releases the board
                    verifying <= 1;
                    index <= 0;
                    addr <= FIRST_WORD;
                    phase <= READ_WORD;
                end else if (index == words - 1'd1) begin
                    done <= 1;
                    phase <= IDLE;
                end else begin
                    index <= index + 1'd1;
                    addr <= addr + 1'd1;
                    phase <= READ_WORD;
                end
            end
            WRITE_SIGNATURE: if (mem_ready) begin
                addr <= W_CHECK;
                phase <= WRITE_CHECK;
            end
            WRITE_CHECK: if (mem_ready) begin
                addr <= W_CONTROL;
                phase <= PUBLISH;
            end
            PUBLISH: if (mem_ready) begin
                done <= 1;
                phase <= IDLE;
            end
            default: phase <= IDLE;
        endcase
    end
endmodule
