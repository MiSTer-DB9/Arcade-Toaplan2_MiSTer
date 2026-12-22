// SPDX-License-Identifier: GPL-3.0-or-later
// Debug build only: reads both SDRAM copies of the image back through the preload port and CRCs each like the loader.
`default_nettype none

module t2_readback #(
    parameter int          SAMPLE_DELAY = 2,                          // clocks after BUSY falls until o_PRELOAD_DO holds the word
    parameter logic [23:0] IMAGE_LEN    = toaplan_rom_pkg::IMAGE_BYTES
) (
    input  logic        clk,
    input  logic        reset,          // platform reset
    input  logic        start,          // one clock: begin a read-back (only while allowed)
    input  logic        allowed,        // the board is held and the loader is idle
    output logic        busy,           // running: drives the preload port and holds the board
    output logic        mem_read,       // i_PRELOAD_RD strobe (same-cycle handshake with the controller's registered BUSY)
    output logic [25:0] mem_address,
    input  logic        mem_busy,       // o_PRELOAD_BUSY
    input  logic [15:0] mem_q,          // o_PRELOAD_DO
    output logic        done,           // one clock when both CRCs are final
    output logic [31:0] crc_a,          // primary copy, CRC-32 (IEEE) over the image bytes in download order
    output logic [31:0] crc_b           // mirror copy
);
    import toaplan_rom_pkg::*;
    import t2_crc_pkg::*;
    typedef enum logic [2:0] {RB_IDLE, RB_ISSUE, RB_WAIT_BUSY, RB_WAIT_DONE, RB_DELAY, RB_TAKE} rb_e;
    localparam int DW = (SAMPLE_DELAY > 1) ? $clog2(SAMPLE_DELAY + 1) : 1;   // delay counter width

    rb_e           state, state_d;
    logic [23:0]   offset;              // even byte offset of the word in the image
    logic          mirror;              // reading the mirror copy of this word
    logic [DW-1:0] delay;
    logic [31:0]   crc_a_reg, crc_b_reg;
    logic [25:0]   word_addr;
    logic          go, last;

    t2_rom_layout map (.byte_addr(offset), .word_addr(word_addr), .valid());

    assign go = state == RB_IDLE && start && allowed;
    assign last = mirror && offset + 24'd2 >= IMAGE_LEN;
    assign busy = state != RB_IDLE;
    assign mem_read = state == RB_ISSUE && !mem_busy;
    assign mem_address = word_addr ^ (mirror ? MIRROR : 26'd0);
    assign crc_a = ~crc_a_reg;
    assign crc_b = ~crc_b_reg;

    // Next state: issue, wait for the controller to take it and finish, wait the sample delay, take the word.
    always_comb begin
        state_d = state;
        case (state)
            RB_IDLE:      if (go) state_d = RB_ISSUE;
            RB_ISSUE:     if (!mem_busy) state_d = RB_WAIT_BUSY;
            RB_WAIT_BUSY: if (mem_busy) state_d = RB_WAIT_DONE;
            RB_WAIT_DONE: if (!mem_busy) state_d = (SAMPLE_DELAY == 0) ? RB_TAKE : RB_DELAY;
            RB_DELAY:     if (delay == DW'(1)) state_d = RB_TAKE;
            RB_TAKE:      state_d = last ? RB_IDLE : RB_ISSUE;
            default:      state_d = RB_IDLE;
        endcase
    end

    // State register.
    always_ff @(posedge clk) begin
        if (reset) state <= RB_IDLE;
        else state <= state_d;
    end

    // Word position: 0 at a start, then the mirror copy of each word after its primary, then the next word.
    always_ff @(posedge clk) begin
        if (reset || go) begin
            offset <= 24'd0;
            mirror <= 1'b0;
        end else if (state == RB_TAKE) begin
            mirror <= !mirror;
            if (mirror) offset <= offset + 24'd2;
        end
    end

    // Sample delay, loaded when the controller finishes a read.
    always_ff @(posedge clk) begin
        if (reset) delay <= '0;
        else if (state == RB_WAIT_DONE && !mem_busy) delay <= DW'(SAMPLE_DELAY);
        else if (state == RB_DELAY) delay <= delay - DW'(1);
    end

    // Done strobe after the last word's mirror copy.
    always_ff @(posedge clk) begin
        if (reset) done <= 1'b0;
        else done <= state == RB_TAKE && last;
    end

    // CRCs: the word's even byte (DQ 7:0) first, then its odd byte, into the copy's CRC.
    always_ff @(posedge clk) begin
        if (reset || go) begin
            crc_a_reg <= 32'hFFFFFFFF;
            crc_b_reg <= 32'hFFFFFFFF;
        end else if (state == RB_TAKE) begin
            if (mirror) crc_b_reg <= crc32_ieee_byte(crc32_ieee_byte(crc_b_reg, mem_q[7:0]), mem_q[15:8]);
            else crc_a_reg <= crc32_ieee_byte(crc32_ieee_byte(crc_a_reg, mem_q[7:0]), mem_q[15:8]);
        end
    end
endmodule

`default_nettype wire
