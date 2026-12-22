// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_fx68k_state.sv lines 1-137, TheJesusFish, GPL-3.0-or-later.
// Modified: a CPU in STOP parked and resumed at its STOP, the drain's phase count kept in the image (FS1); see patches/toaplan_fx68k_state_fs1.patch.
// SPDX-License-Identifier: GPL-3.0-or-later
module toaplan_fx68k_state (
    input  logic        clk, rst,
    input  logic        start, resume, private_entry, game_idle,
    output logic        nmi, owns_bus, held, fault,
    input  logic        as_n, uds_n, lds_n, rw_n,
    input  logic [2:0]  fc,
    input  logic [23:0] addr,
    input  logic [15:0] cpu_data,
    output logic        dtack_n, vpa_n,
    output logic [15:0] bus_data,
    input  logic [3:0]  word_index,
    input  logic        capture_request, restore_valid,
    input  logic [63:0] restore_word,
    output logic        capture_valid, restore_ready,
    output logic [63:0] capture_word,
    input  logic        stop_decided,   // FS1: the level-7 decision was taken in a STOP (one clock)
    input  logic [2:0]  drain_phases,   // FS1: the board phases the game's last write took after the decision
    input  logic        drain_valid,    // FS1: drain_phases is final (one clock, at the hold)
    output logic        stopped,        // FS1: the image is of a CPU in STOP
    output logic [2:0]  debt            // FS1: the image's drain phases, owed to the 68000 at the release
);
    localparam [23:0] CODE=24'he00000, RESTART=CODE+24'h40, IMAGE=24'he00200;
    // Stored words: D0-D7, A0-A6, SSP minus 6, USP, SR, resume PC.
    // The last three halfwords of the final file qword are zero.
    logic [15:0] image [0:37];                // FS1: halfword 37 {stopped, drain phases}
    logic [23:0] frame_address;
    logic [2:0] frame_seen;
    logic [5:0] image_count;
    logic served;
    typedef enum logic [2:0] {IDLE, ARMED, DRAIN, ACQUIRE, PARKED, RETURNING} phase_t;
    phase_t phase;
    wire bus_read = !as_n && rw_n && !(uds_n && lds_n);
    wire bus_access = !as_n && !(uds_n && lds_n);
    wire program_read = bus_read && fc[1:0]==2'b10;
    wire iack = !as_n && fc==3'b111;
    // FS1: a stopped CPU resumes at its STOP, four bytes before the pushed PC
    wire [23:0] resume_pc = {image[35][7:0],image[36]} - (image[37][3] ? 24'd4 : 24'd0);
    wire rejoin = phase==RETURNING && program_read && addr==resume_pc;
    wire park_fetch = phase==ACQUIRE && program_read && addr==RESTART;
    wire read_image = addr>=IMAGE && addr<IMAGE+24'd68;
    wire [5:0] image_index = addr[6:1];
    wire slot_access = held && word_index<4'd10;
    assign nmi = phase==ARMED || phase==DRAIN;
    assign owns_bus = phase==ACQUIRE || phase==PARKED || (phase==RETURNING && !rejoin);
    assign held = phase==PARKED;
    assign dtack_n = !(owns_bus && bus_access && served);
    assign vpa_n = !(owns_bus && iack);
    assign restore_ready = slot_access && restore_valid;
    assign capture_valid = slot_access && capture_request;
    genvar lane;
    generate for (lane=0; lane<4; lane=lane+1) begin : file_lane
        wire [5:0] halfword = {word_index,2'(lane)};
        assign capture_word[lane*16+:16] = slot_access && halfword<=6'd37 ? image[halfword] : 16'd0;
    end endgenerate

    function automatic [15:0] bootstrap(input [6:1] index);
        case (index)
            0: return 16'h48f9; // MOVEM.L D0-D7/A0-A7,(IMAGE).L
            1: return 16'hffff;
            2,6: return {8'd0,IMAGE[23:16]};
            3: return IMAGE[15:0];
            4: return 16'h4e68; // MOVE USP,A0
            5: return 16'h23c8; // MOVE.L A0,(IMAGE+64).L
            7: return IMAGE[15:0]+16'd64;
            8: return 16'h4ef9; // JMP RESTART
            9: return {8'd0,RESTART[23:16]};
            10: return RESTART[15:0];
            32: return 16'h2079; // MOVEA.L (IMAGE+64).L,A0
            33,38,41: return {8'd0,IMAGE[23:16]};
            34: return IMAGE[15:0]+16'd64;
            35: return 16'h4e60; // MOVE A0,USP
            36: return 16'h4cf9; // MOVEM.L (IMAGE).L,D0-D7/A0-A6
            37: return 16'h7fff;
            39: return IMAGE[15:0];
            40: return 16'h2e79; // MOVEA.L (IMAGE+60).L,A7
            42: return IMAGE[15:0]+16'd60;
            43: return 16'h4e73; // RTE from private frame
            default: return 16'h4e71;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            fault <= 0;
        end else case (phase)
            IDLE: if (start) begin
                image[37] <= 16'd0;
                frame_seen <= 0;
                image_count <= 0;
                fault <= 0;
                phase <= ARMED;
            end
            ARMED: begin
                if (stop_decided) image[37][3] <= 1'b1;
                if (private_entry) phase <= game_idle && as_n ? ACQUIRE : DRAIN;
            end
            DRAIN: if (game_idle && as_n) phase <= ACQUIRE;
            ACQUIRE: if (park_fetch) begin
                if ((&frame_seen) && image_count==6'd34 &&
                    {image[30][7:0],image[31]}==frame_address && !fault) phase <= PARKED;
                else fault <= 1;
            end
            PARKED: if (resume && !restore_valid) phase <= RETURNING;
            RETURNING: if (rejoin) phase <= IDLE;
            default: phase <= IDLE;
        endcase

        if (rst || !owns_bus || !bus_access || iack) served <= 0;
        else if (!served && !park_fetch && phase!=PARKED) begin
            served <= 1;
            if (rw_n) begin
                if (phase==ACQUIRE && addr==24'h00007c) bus_data <= {8'd0,CODE[23:16]};
                else if (phase==ACQUIRE && addr==24'h00007e) bus_data <= CODE[15:0];
                else if (phase==RETURNING && addr=={image[30][7:0],image[31]}) bus_data <= image[34];
                else if (phase==RETURNING && addr=={image[30][7:0],image[31]}+24'd2) bus_data <= {8'd0, resume_pc[23:16]};
                else if (phase==RETURNING && addr=={image[30][7:0],image[31]}+24'd4) bus_data <= resume_pc[15:0];
                else if (read_image) bus_data <= image[image_index];
                else if (addr>=CODE && addr<CODE+24'd128) bus_data <= bootstrap(addr[6:1]);
                else begin
                    bus_data <= 16'hffff;
                    fault <= 1;
                end
            end else if (phase!=ACQUIRE || uds_n || lds_n) fault <= 1;
            else if (!frame_seen[2]) begin
                // The interrupt microsequence pushes PC low *before* IACK.
                frame_address <= addr-24'd4;
                image[36] <= cpu_data;
                frame_seen[2] <= 1;
            end else if (addr==frame_address && !frame_seen[0]) begin
                image[34] <= cpu_data;
                frame_seen[0] <= 1;
            end else if (addr==frame_address+24'd2 && !frame_seen[1]) begin
                image[35] <= cpu_data;
                frame_seen[1] <= 1;
            end else if ((&frame_seen) && read_image && image_index==image_count) begin
                image[image_index] <= cpu_data;
                image_count <= image_count+1'b1;
            end else fault <= 1;
        end
        if (!rst && drain_valid) image[37][2:0] <= drain_phases;
        if (!rst && restore_ready) begin
            for (int lane=0; lane<4; lane++) begin
                if ({word_index,2'(lane)}<=6'd37) image[{word_index,2'(lane)}] <= restore_word[lane*16+:16];
            end
        end
    end
    assign stopped = image[37][3];
    assign debt = image[37][2:0];
endmodule
