// SPDX-License-Identifier: BSD-2-Clause
// From ika-musume/IKAOPM 08a5b40 src/IKAOPM_modules/IKAOPM_primitives.v lines 81-153 (primitive_counter), Raki (ika-musume), BSD-2-Clause.
// Modified: Arcade-Toaplan2MD patch IK2 (PHASE9_1_SAVESTATE_PRE_RTL 5.5; see patches/): renamed, state port added, comment lines 95-126 left out.
// IK2's counter: primitive_counter with its count and carry flop readable and written in one clock (i_SS_WE).
module primitive_counter_ik2 #(parameter WIDTH = 4 ) (
    input   wire                    i_EMUCLK,
    input   wire                    i_PCEN_n,
    input   wire                    i_NCEN_n,

    input   wire                    i_CNT,
    input   wire                    i_LD,
    input   wire                    i_RST,

    input   wire    [WIDTH-1:0]     i_D,
    output  wire    [WIDTH-1:0]     o_Q,
    output  wire                    o_CO,

    input   wire                    i_SS_WE, //IK2: write the count and the carry flop
    input   wire    [WIDTH-1:0]     i_SS_Q,
    input   wire                    i_SS_CF,
    output  wire                    o_SS_CF  //IK2: the carry flop
);

localparam COUNTER_MAX = (2**WIDTH) - 1;
reg     [WIDTH-1:0]     counter;
reg                     counter_full;

always @(posedge i_EMUCLK) begin
    if(!i_PCEN_n) begin
        if(i_RST) counter <= {WIDTH{1'b0}};
        else begin
            if(i_LD) counter <= i_D;
            else begin
                if(i_CNT) begin
                    counter <= (counter == COUNTER_MAX) ? {WIDTH{1'b0}} : counter + {{(WIDTH - 1){1'b0}}, 1'b1};
                end
            end
        end
    end

    if(!i_NCEN_n) begin
        counter_full <= counter == COUNTER_MAX;
    end

    if(i_SS_WE) begin
        counter <= i_SS_Q;
        counter_full <= i_SS_CF;
    end
end

assign  o_CO = counter_full & i_CNT;
assign  o_Q = counter;
assign  o_SS_CF = counter_full;

endmodule
