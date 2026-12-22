// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_state_ddr.sv lines 1-79, TheJesusFish, GPL-3.0-or-later.
// Modified: the overflow flag cleared at each frame's end, a set winning (D1); see patches/toaplan_state_ddr_d1.patch.
// SPDX-License-Identifier: GPL-3.0-or-later
// Both clients and the MiSTer DDR port use the 81 MHz system/video clock.
module toaplan_state_ddr #(
    parameter integer VIDEO_BITS=3
) (
    input  logic        clk, reset,
    input  logic        frame_end,      // D1: one clock at the rotator's frame end
    input  logic        video_write,
    input  logic [28:0] video_addr,
    input  logic [63:0] video_data,
    input  logic [7:0]  video_be,
    output logic        video_overflow, video_drained,

    input  logic        slot_window,
    input  logic        slot_request, slot_write,
    input  logic [28:0] slot_addr,
    input  logic [63:0] slot_data,
    output logic        slot_ready, slot_response,
    output logic [63:0] slot_result,

    input  logic        ddr_busy, ddr_valid,
    input  logic [63:0] ddr_input,
    output logic        ddr_read, ddr_write,
    output logic [28:0] ddr_addr,
    output logic [63:0] ddr_output,
    output logic [7:0]  ddr_be
);
    // The stock rotator pulses writes without waiting. Bypass the queue in
    // the usual case, and retain outstanding pixels in order under stalls.
    logic [100:0] video_queue [0:(1<<VIDEO_BITS)-1];
    logic [VIDEO_BITS:0] head,tail;
    wire queued = head!=tail;
    wire full = head==(tail ^ {1'b1,{VIDEO_BITS{1'b0}}});
    wire video_valid = queued || video_write;
    assign video_drained = !video_valid;
    wire video_fire = !reset && video_valid && !ddr_busy;
    wire pop = queued && video_fire;
    wire need_queue = video_write && (queued || !video_fire);
    wire push = need_queue && (!full || pop);

    // A reset aborts the file operation, not an Avalon read already in flight.
    // Drain that reply before admitting a request from the next operation.
    logic read_pending=1'b0,discard_read=1'b0;
    assign slot_ready = !reset && !read_pending && !video_valid && slot_window && !ddr_busy;
    wire slot_fire = slot_request && slot_ready;
    assign ddr_read = slot_fire && !slot_write;
    assign ddr_write = video_fire || (slot_fire && slot_write);
    assign {ddr_addr,ddr_output,ddr_be} = queued ? video_queue[head[VIDEO_BITS-1:0]] :
        video_write ? {video_addr,video_data,video_be} : {slot_addr,slot_data,8'hff};

    always_ff @(posedge clk) begin
        if (reset) begin
            head <= '0;
            tail <= '0;
            video_overflow <= 0;
        end else begin
            if (pop) head <= head+1'b1;
            if (push) begin
                video_queue[tail[VIDEO_BITS-1:0]] <= {video_addr,video_data,video_be};
                tail <= tail+1'b1;
            end
            if (need_queue && !push) video_overflow <= 1;
            else if (frame_end) video_overflow <= 0;   // D1: a damaged frame stays unpublished, not every later one
        end

        slot_response <= 0;
        if (ddr_read) begin
            read_pending <= 1;
            discard_read <= 0;
        end
        if (reset && read_pending) discard_read <= 1;
        if (ddr_valid && (read_pending || ddr_read)) begin
            read_pending <= 0;
            if (!reset && !discard_read) begin
                slot_response <= 1;
                slot_result <= ddr_input;
            end
            discard_read <= 0;
        end
    end
endmodule
