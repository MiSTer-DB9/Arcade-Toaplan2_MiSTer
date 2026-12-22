// SPDX-License-Identifier: GPL-3.0-or-later
// Adapted from TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_rom_loader.sv, TheJesusFish, GPL-3.0-or-later.
// Modified: index 1 held until the next index-0 transfer; fixed 4 MB range map; CRC-32; sound byte port; identity port.
`default_nettype none

module t2_rom_loader #(
    parameter logic [23:0] IMAGE_LEN = toaplan_rom_pkg::IMAGE_BYTES   // bytes index 0 must deliver
) (
    input  logic        clk,
    input  logic        reset,            // platform reset
    input  logic        download,
    input  logic        wr,
    input  logic [15:0] index,
    input  logic [26:0] address,
    input  logic [7:0]  data,
    output logic        wait_hps,         // ioctl_wait
    output logic [2:0]  board_id,         // index 1 byte 0, taken when an index-0 transfer starts
    output logic [7:0]  variant,          // index 1 byte 1, taken with it
    output logic        board_hold,       // a transfer or its writes running, no complete image, or an unknown id
    output logic        fault,            // unknown id, a byte out of order, or a wrong length
    output logic [31:0] crc,              // CRC-32 (IEEE) of the last index-0 transfer's bytes
    output logic [23:0] bytes,            // bytes accepted in the last index-0 transfer
    output logic [44:0] st_out,           // read-only identity for the save-state check; never loaded
    input  logic        mem_initialized,
    input  logic        mem_busy,
    output logic        mem_preload,
    output logic        mem_write,
    output logic [25:0] mem_address,
    output logic [15:0] mem_data,
    output logic        snd_wr,           // sound-region bytes for the sound CPUs' program stores
    output logic [18:0] snd_addr,
    output logic [7:0]  snd_data
);
    import toaplan_rom_pkg::*;
    import t2_crc_pkg::*;
    typedef enum logic [1:0] {ST_EMPTY, ST_PRIMARY, ST_MIRROR, ST_FINISH} state_e;
    localparam logic [7:0] NBOARDS = 8'd5;   // board ids 0 to 4 (PLAN 2.3)

    state_e      state, state_d;
    logic        rom, profile, rom_start, accept;
    logic        rom_d, id_seen, id_valid, image_ok, stream_error;
    logic [7:0]  pend_id, pend_variant, byte_low;
    logic [23:0] count;
    logic [25:0] primary_address, mapped_address;
    logic        mapped_valid;
    logic [31:0] crc_reg, crc_next;

    assign rom = download && index == 16'd0;
    assign profile = download && index == 16'd1;
    assign rom_start = rom && !rom_d;
    assign accept = rom && wr && !wait_hps && address == {3'd0, count} && mapped_valid;

    t2_rom_layout map (.byte_addr({address[23:1], 1'b0}), .word_addr(mapped_address), .valid(mapped_valid));

    assign wait_hps = rom && (!mem_initialized || state != ST_EMPTY || mem_busy);
    assign mem_preload = !reset && (rom || state != ST_EMPTY || mem_busy);
    assign mem_write = !reset && mem_initialized && !mem_busy && (state == ST_PRIMARY || state == ST_MIRROR);
    assign mem_address = primary_address ^ (state == ST_MIRROR ? MIRROR : 26'd0);
    assign board_hold = reset || rom || !image_ok || !mem_initialized || state != ST_EMPTY || mem_busy;
    assign crc = ~crc_reg;
    assign bytes = count;
    assign st_out = {fault, image_ok, variant, board_id, crc};
    assign crc_next = crc32_ieee_byte(crc_reg, data);

    // Index 1: board id and variant bytes, pending until the next index-0 transfer starts.
    always_ff @(posedge clk) begin
        if (reset) begin
            pend_id <= 8'd0;
            pend_variant <= 8'd0;
        end else begin
            if (profile && wr && address == 27'd0) pend_id <= data;
            if (profile && wr && address == 27'd1) pend_variant <= data;
        end
    end

    // Index 1 seen since the last index-0 transfer started.
    always_ff @(posedge clk) begin
        if (reset) id_seen <= 1'b0;
        else if (profile && wr && address == 27'd0) id_seen <= 1'b1;
        else if (rom_start) id_seen <= 1'b0;
    end

    // Board identity, taken from the pending bytes when an index-0 transfer starts.
    always_ff @(posedge clk) begin
        if (reset) begin
            board_id <= 3'd0;
            variant <= 8'd0;
            id_valid <= 1'b0;
        end else if (rom_start) begin
            board_id <= pend_id[2:0];
            variant <= pend_variant;
            id_valid <= id_seen && pend_id < NBOARDS;
        end
    end

    // Index-0 level of the last clock, for the transfer's start and end.
    always_ff @(posedge clk) begin
        if (reset) rom_d <= 1'b0;
        else rom_d <= rom;
    end

    // Bytes accepted in this transfer.
    always_ff @(posedge clk) begin
        if (reset || rom_start) count <= 24'd0;
        else if (accept) count <= count + 24'd1;
    end

    // CRC-32 of the accepted bytes.
    always_ff @(posedge clk) begin
        if (reset || rom_start) crc_reg <= 32'hFFFFFFFF;
        else if (accept) crc_reg <= crc_next;
    end

    // A byte out of order or out of range in this transfer.
    always_ff @(posedge clk) begin
        if (reset || rom_start) stream_error <= 1'b0;
        else if (rom && wr && !accept) stream_error <= 1'b1;
    end

    // Verdict: the image is good when the transfer ends with every byte in order, a known id and the full length.
    always_ff @(posedge clk) begin
        if (reset) image_ok <= 1'b0;
        else if (rom_start) image_ok <= 1'b0;
        else if (!rom && rom_d) image_ok <= !stream_error && id_valid && count == IMAGE_LEN;
    end

    // Fault: an unknown id at the start, a bad byte at once, or a bad verdict at the end.
    always_ff @(posedge clk) begin
        if (reset) fault <= 1'b0;
        else if (rom_start) fault <= !(id_seen && pend_id < NBOARDS);
        else if (rom && wr && !accept) fault <= 1'b1;
        else if (!rom && rom_d) fault <= stream_error || !id_valid || count != IMAGE_LEN;
    end

    // Word assembly: the even byte waits for the odd one.
    always_ff @(posedge clk) begin
        if (accept && !address[0]) byte_low <= data;
    end

    // The assembled word and its address, for one primary and one mirror write.
    always_ff @(posedge clk) begin
        if (accept && address[0]) begin
            primary_address <= mapped_address;
            mem_data <= {data, byte_low};
        end
    end

    // Next write state: a new word starts the primary write, then the mirror, then the wait for the controller.
    always_comb begin
        state_d = state;
        if (accept && address[0]) state_d = ST_PRIMARY;
        else case (state)
            ST_PRIMARY: if (mem_write) state_d = ST_MIRROR;
            ST_MIRROR:  if (mem_write) state_d = ST_FINISH;
            ST_FINISH:  if (!mem_busy) state_d = ST_EMPTY;
            default:    ;
        endcase
    end

    // Write state register.
    always_ff @(posedge clk) begin
        if (reset) state <= ST_EMPTY;
        else state <= state_d;
    end

    // Sound-region bytes (0x380000 to 0x3FFFFF), one strobe per accepted byte.
    always_ff @(posedge clk) begin
        if (reset) snd_wr <= 1'b0;
        else snd_wr <= accept && address[23:19] == 5'b00111;
        snd_addr <= address[18:0];
        snd_data <= data;
    end
endmodule

`default_nettype wire
