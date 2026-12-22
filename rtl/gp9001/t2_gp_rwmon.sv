// SPDX-License-Identifier: GPL-3.0-or-later
// Render-window monitor: per-frame late, skipped and done lines and minimum margins of the builders (PHASE2 plan 6.3, 6.3a).
`default_nettype none

module t2_gp_rwmon (
    input  logic        clk,
    input  logic        reset,
    input  logic        frame_edge,            // one clock at the block's VBLANK rise
    // per builder, 0 sprite and 1 tile: P5's pulses and the deadline strobes
    input  logic [1:0]  late,
    input  logic [1:0]  skip,
    input  logic [1:0]  done,
    input  logic [1:0]  deadline,
    // sticky faults and the epoch's capture counters
    input  logic        spr_fault,
    input  logic        tile_fault,
    input  logic        adapter_fault,
    input  logic [15:0] epoch_overrun,
    input  logic [15:0] epoch_deferred,
    // the record words latched at the frame edge
    output logic [31:0] rec_w10,               // {spr_late, spr_skip, tile_late, tile_skip}
    output logic [31:0] rec_w11,               // {faults sprite, tile, adapter, spr_margin_min, epoch, 2'b00, tile_margin_min}
    output logic [1:0]  line_done,             // the builder's line is done and waits for its deadline
    // state access: read words; clear of the since-reset values
    input  logic [2:0]  st_index,
    input  logic        st_clear,
    output logic [31:0] st_rdata
);
    localparam logic [12:0] NO_LINE = 13'h1FFF;

    function automatic logic [7:0] sat8(input logic [7:0] v, input logic inc);
        return (inc && v != 8'hFF) ? v + 8'd1 : v;
    endfunction
    function automatic logic [15:0] sat16(input logic [15:0] v, input logic inc);
        return (inc && v != 16'hFFFF) ? v + 16'd1 : v;
    endfunction

    // per-frame counts; this clock's pulses start the new frame at the edge
    logic [1:0][7:0] f_late, f_skip, f_done;
    always_ff @(posedge clk) begin
        if (reset) begin
            f_late <= '0; f_skip <= '0; f_done <= '0;
        end else begin
            for (int b = 0; b < 2; b++) begin
                f_late[b] <= sat8(frame_edge ? 8'd0 : f_late[b], late[b]);
                f_skip[b] <= sat8(frame_edge ? 8'd0 : f_skip[b], skip[b]);
                f_done[b] <= sat8(frame_edge ? 8'd0 : f_done[b], done[b]);
            end
        end
    end

    // margin timers: clocks from a line's done to the builder's next deadline
    logic [1:0]       run;
    logic [1:0][12:0] cnt;
    logic [1:0]       smp;                     // a margin sample this clock
    logic [1:0][12:0] smp_v;
    always_comb begin
        for (int b = 0; b < 2; b++) begin
            smp[b] = deadline[b] && (run[b] || done[b]);
            smp_v[b] = done[b] ? 13'd0 : cnt[b];
        end
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            run <= 2'b00; cnt <= '0;
        end else begin
            for (int b = 0; b < 2; b++) begin
                if (deadline[b]) run[b] <= 1'b0;
                else if (done[b]) run[b] <= 1'b1;
                if (done[b]) cnt[b] <= 13'd1;
                else if (run[b] && cnt[b] != NO_LINE - 13'd1) cnt[b] <= cnt[b] + 13'd1;
            end
        end
    end
    assign line_done = run;

    // per-frame minimum margins
    logic [1:0][12:0] f_min;
    always_ff @(posedge clk) begin
        if (reset) f_min <= {NO_LINE, NO_LINE};
        else begin
            for (int b = 0; b < 2; b++) begin
                if (frame_edge) f_min[b] <= smp[b] ? smp_v[b] : NO_LINE;
                else if (smp[b] && smp_v[b] < f_min[b]) f_min[b] <= smp_v[b];
            end
        end
    end

    // per-frame fault flags; the epoch flag is a change of either capture counter
    logic       f_sf, f_tf, f_af, f_ep;
    logic [15:0] ov_q, df_q;
    logic       ep_now;
    assign ep_now = epoch_overrun != ov_q || epoch_deferred != df_q;
    always_ff @(posedge clk) begin
        if (reset) begin
            f_sf <= 1'b0; f_tf <= 1'b0; f_af <= 1'b0; f_ep <= 1'b0; ov_q <= 16'd0; df_q <= 16'd0;
        end else begin
            ov_q <= epoch_overrun;
            df_q <= epoch_deferred;
            f_sf <= (frame_edge ? 1'b0 : f_sf) | spr_fault;
            f_tf <= (frame_edge ? 1'b0 : f_tf) | tile_fault;
            f_af <= (frame_edge ? 1'b0 : f_af) | adapter_fault;
            f_ep <= (frame_edge ? 1'b0 : f_ep) | ep_now;
        end
    end

    // the record, latched at the frame edge
    always_ff @(posedge clk) begin
        if (reset) begin
            rec_w10 <= 32'd0;
            rec_w11 <= {3'b000, NO_LINE, 3'b000, NO_LINE};
        end else if (frame_edge) begin
            rec_w10 <= {f_late[0], f_skip[0], f_late[1], f_skip[1]};
            rec_w11 <= {f_sf, f_tf, f_af, f_min[0], f_ep, 2'b00, f_min[1]};
        end
    end
    logic [15:0] rec_done;
    always_ff @(posedge clk) begin
        if (reset) rec_done <= 16'd0;
        else if (frame_edge) rec_done <= {f_done[0], f_done[1]};
    end

    // since reset (or the last clear): totals, the run's minimum margins and the frame of each
    logic [15:0]      frame_n;                 // frame label, wrapping modulo 65,536
    logic [1:0][15:0] t_late, t_skip, min_frame;
    logic [1:0][12:0] t_min;
    always_ff @(posedge clk) begin
        if (reset) frame_n <= 16'd0;
        else if (frame_edge) frame_n <= frame_n + 16'd1;
    end
    always_ff @(posedge clk) begin
        if (reset || st_clear) begin
            t_late <= '0; t_skip <= '0;
        end else begin
            for (int b = 0; b < 2; b++) begin
                t_late[b] <= sat16(t_late[b], late[b]);
                t_skip[b] <= sat16(t_skip[b], skip[b]);
            end
        end
    end
    always_ff @(posedge clk) begin
        if (reset || st_clear) begin
            t_min <= {NO_LINE, NO_LINE}; min_frame <= '0;
        end else begin
            for (int b = 0; b < 2; b++) begin
                if (smp[b] && smp_v[b] < t_min[b]) begin
                    t_min[b] <= smp_v[b];
                    min_frame[b] <= frame_n;
                end
            end
        end
    end

    always_comb begin
        case (st_index)
            3'd0:    st_rdata = rec_w10;
            3'd1:    st_rdata = rec_w11;
            3'd2:    st_rdata = {16'd0, rec_done};
            3'd3:    st_rdata = {t_late[0], t_late[1]};
            3'd4:    st_rdata = {t_skip[0], t_skip[1]};
            3'd5:    st_rdata = {3'b000, t_min[0], 3'b000, t_min[1]};
            3'd6:    st_rdata = {min_frame[0], min_frame[1]};
            default: st_rdata = {16'd0, frame_n};
        endcase
    end
endmodule

`default_nettype wire
