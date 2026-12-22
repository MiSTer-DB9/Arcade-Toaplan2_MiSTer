// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_state_controls.sv lines 1-91, TheJesusFish, GPL-3.0-or-later.
// Modified: F1 loads and Alt+F1 saves the selected slot, F2-F4 unused, a save by key auto-increments as by pad, and a
// command offered while unavailable is reported (K1); see patches/toaplan_state_controls_k1.patch. Auto-increment only
// after a save completes (K2); see patches/toaplan_state_controls_k2.patch.
// SPDX-License-Identifier: GPL-3.0-or-later
module toaplan_state_controls (
    input  logic        clk, reset, available,
    input  logic        advance,        // K2: a save to advance_slot completed (one clock)
    input  logic [1:0]  advance_slot,
    input  logic [10:0] ps2_key,
    input  logic [31:0] buttons,
    input  logic [1:0]  menu_slot,
    input  logic        auto_next, menu_save, menu_load,
    output logic [1:0]  selected_slot,
    output logic        slot_update,
    output logic        command_valid, command_load,
    output logic [1:0]  command_slot,
    output logic        command_busy    // K1: a command offered while unavailable (one clock)
);
    logic last_key, left_alt, right_alt;
    logic [3:0] last_directions;
    logic [1:0] last_menu_slot, last_menu_action;
    wire [3:0] direction = buttons[3:0] & ~last_directions;
    wire modifier = buttons[13];
    wire event_edge = ps2_key[10]!=last_key;
    wire [1:0] action = {menu_load,menu_save} & ~last_menu_action;
    wire menu_change = menu_slot!=last_menu_slot;
    wire [1:0] current_slot = menu_change ? menu_slot : selected_slot;
    // K1: F1 loads, Alt+F1 saves, the selected slot
    wire key_slot_valid = ps2_key[8:0] == 9'h005;
    wire key_cmd = event_edge && ps2_key[9] && key_slot_valid;
    wire pad_cmd = modifier && (direction == 4'b1000 || direction == 4'b0100);

    always_ff @(posedge clk) begin
        last_key <= ps2_key[10];
        last_directions <= buttons[3:0];
        last_menu_slot <= menu_slot;
        last_menu_action <= {menu_load,menu_save};
        slot_update <= 1'b0;
        command_valid <= 1'b0;
        command_busy <= !reset && !available && (action == 2'b01 || action == 2'b10 || key_cmd || pad_cmd);
        if (reset) begin
            {left_alt,right_alt} <= '0;
            selected_slot <= menu_slot;
            command_slot <= '0;
            command_load <= 1'b0;
        end else begin
            if (event_edge && ps2_key[8:0]==9'h011) left_alt <= ps2_key[9];
            if (event_edge && ps2_key[8:0]==9'h111) right_alt <= ps2_key[9];
            if (menu_change) selected_slot <= menu_slot;
            if (advance && auto_next) begin     // K2: a failed save keeps its slot
                selected_slot <= advance_slot+1'b1;
                slot_update <= 1'b1;
            end
            if (available) begin
                if (action==2'b01 || action==2'b10) begin
                    command_valid <= 1'b1;
                    command_load <= action[1];
                    command_slot <= current_slot;
                end else if (key_cmd) begin
                    command_valid <= 1'b1;
                    command_load <= !(left_alt || right_alt);
                    command_slot <= current_slot;
                end else if (modifier) begin
                    case (direction)
                        4'b1000,4'b0100: begin
                            command_valid <= 1'b1;
                            command_load <= direction[3];
                            command_slot <= current_slot;
                        end
                        4'b0001: if (current_slot<3) begin
                            selected_slot <= current_slot+1'b1;
                            slot_update <= 1'b1;
                        end
                        4'b0010: if (current_slot>0) begin
                            selected_slot <= current_slot-1'b1;
                            slot_update <= 1'b1;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
