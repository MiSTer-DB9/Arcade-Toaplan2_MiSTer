// SPDX-License-Identifier: BSD-2-Clause
// From ika-musume/IKAOPM 08a5b40 src/IKAOPM_modules/IKAOPM_timer.v lines 1-132, Raki (ika-musume), BSD-2-Clause.
// Modified: our patches IK1 (PHASE7_GHOX_PLAN 12, PLAN D63) and IK2 (state access); see patches/.
// Arcade-Toaplan2MD patch IK1: timer A takes LOAD A only as registered at count 2, Nuked-OPM's cycle 1 (PLAN D63)
// Arcade-Toaplan2MD patch IK2: every timer flop read on o_SS_Q and written from i_SS_D while i_SS_WE
module IKAOPM_timer #(parameter IK1 = 1) (
    //master clock
    input   wire            i_EMUCLK, //emulator master clock

    //core internal reset
    input   wire            i_MRST_n,

    //internal clock
    input   wire            i_phi1_PCEN_n, //positive edge clock enable for emulation
    input   wire            i_phi1_NCEN_n, //negative edge clock enable for emulation

    //timings
    input   wire            i_CYCLE_01,
    input   wire            i_CYCLE_31,

    //control input
    input   wire    [7:0]   i_CLKA1,
    input   wire    [1:0]   i_CLKA2,
    input   wire    [7:0]   i_CLKB,
    input   wire            i_TIMERA_RUN,
    input   wire            i_TIMERB_RUN,
    input   wire            i_TIMERA_IRQ_EN,
    input   wire            i_TIMERB_IRQ_EN,
    input   wire            i_TIMERA_FRST,
    input   wire            i_TIMERB_FRST,
    input   wire            i_TEST_D2, //test register

    //timer output
    output  wire            o_TIMERA_OVFL,
    output  reg             o_TIMERA_FLAG,
    output  reg             o_TIMERB_FLAG,
    output  reg             o_IRQ_n,

    //IK2: state access
    input   wire            i_SS_WE,
    input   wire    [38:0]  i_SS_D,
    output  wire    [38:0]  o_SS_Q
);



///////////////////////////////////////////////////////////
//////  Clock and reset
////

wire            phi1pcen_n = i_phi1_PCEN_n;
wire            phi1ncen_n = i_phi1_NCEN_n;
wire            mrst_n = i_MRST_n;



///////////////////////////////////////////////////////////
//////  Timer A
////

reg             timera_cnt, timera_ld, timera_rst, timera_ovfl_z;
wire            timera_ovfl;
reg             cycle_02, timera_run_ik1; //IK1: count 2 (Nuked-OPM's cycle 1) and LOAD A registered there
wire            timera_run = IK1 ? timera_run_ik1 : i_TIMERA_RUN; //IK1 = 0: upstream's rule
always @(posedge i_EMUCLK) if(!phi1ncen_n) begin
    cycle_02 <= i_CYCLE_01;
    if(cycle_02) timera_run_ik1 <= i_TIMERA_RUN;
end else if(i_SS_WE) timera_run_ik1 <= i_SS_D[0]; //IK2

always @(posedge i_EMUCLK) if(!phi1ncen_n) begin
    timera_cnt <= (i_CYCLE_31 & timera_run) | i_TEST_D2;
    timera_ld  <= (timera_run & timera_rst) | timera_ovfl_z; //run reg postive edge detector
    timera_rst <= ~timera_run;

    timera_ovfl_z <= timera_ovfl;
end else if(i_SS_WE) {timera_cnt, timera_ld, timera_rst, timera_ovfl_z} <= i_SS_D[4:1]; //IK2

wire    [9:0]   timera_q; //IK2
wire            timera_cf; //IK2
primitive_counter_ik2 #(.WIDTH(10)) u_timera (
    .i_EMUCLK(i_EMUCLK), .i_PCEN_n(phi1pcen_n), .i_NCEN_n(phi1ncen_n),
    .i_CNT(timera_cnt), .i_LD(timera_ld), .i_RST(~mrst_n | timera_rst),
    .i_D({i_CLKA1, i_CLKA2}), .o_Q(timera_q), .o_CO(timera_ovfl),
    .i_SS_WE(i_SS_WE), .i_SS_Q(i_SS_D[15:6]), .i_SS_CF(i_SS_D[5]), .o_SS_CF(timera_cf)
);

assign  o_TIMERA_OVFL = timera_ld; //for CSM



///////////////////////////////////////////////////////////
//////  Timer B
////

//Prescaler
reg             timerb_prescaler_cnt, timerb_prescaler_ovfl_z;
wire            timerb_prescaler_ovfl;
always @(posedge i_EMUCLK) if(!phi1ncen_n) begin
    timerb_prescaler_ovfl_z <= timerb_prescaler_ovfl; //save carry

    timerb_prescaler_cnt <= i_CYCLE_31;
end else if(i_SS_WE) {timerb_prescaler_ovfl_z, timerb_prescaler_cnt} <= i_SS_D[17:16]; //IK2

wire    [3:0]   timerb_prescaler_q; //IK2
wire            timerb_prescaler_cf; //IK2
primitive_counter_ik2 #(.WIDTH(4)) u_timerb_prescaler (
    .i_EMUCLK(i_EMUCLK), .i_PCEN_n(phi1pcen_n), .i_NCEN_n(phi1ncen_n),
    .i_CNT(timerb_prescaler_cnt), .i_LD(1'b0), .i_RST(~mrst_n),
    .i_D(4'd0), .o_Q(timerb_prescaler_q), .o_CO(timerb_prescaler_ovfl),
    .i_SS_WE(i_SS_WE), .i_SS_Q(i_SS_D[22:19]), .i_SS_CF(i_SS_D[18]), .o_SS_CF(timerb_prescaler_cf)
);

//Timer B
reg             timerb_cnt, timerb_ld, timerb_rst, timerb_ovfl_z;
wire            timerb_ovfl;
always @(posedge i_EMUCLK) if(!phi1ncen_n) begin
    timerb_cnt <= (timerb_prescaler_ovfl_z & i_TIMERB_RUN) | i_TEST_D2;
    timerb_ld  <= (i_TIMERB_RUN & timerb_rst) | timerb_ovfl_z; //run reg postive edge detector
    timerb_rst <= ~i_TIMERB_RUN;

    timerb_ovfl_z <= timerb_ovfl;
end else if(i_SS_WE) {timerb_cnt, timerb_ld, timerb_rst, timerb_ovfl_z} <= i_SS_D[26:23]; //IK2

wire    [7:0]   timerb_q; //IK2
wire            timerb_cf; //IK2
primitive_counter_ik2 #(.WIDTH(8)) u_timerb (
    .i_EMUCLK(i_EMUCLK), .i_PCEN_n(phi1pcen_n), .i_NCEN_n(phi1ncen_n),
    .i_CNT(timerb_cnt), .i_LD(timerb_ld), .i_RST(~mrst_n | timerb_rst),
    .i_D(i_CLKB), .o_Q(timerb_q), .o_CO(timerb_ovfl),
    .i_SS_WE(i_SS_WE), .i_SS_Q(i_SS_D[35:28]), .i_SS_CF(i_SS_D[27]), .o_SS_CF(timerb_cf)
);



///////////////////////////////////////////////////////////
//////  Flag and IRQ generator
////

always @(posedge i_EMUCLK) if(!phi1ncen_n) begin
    if(~mrst_n || i_TIMERA_FRST) begin
        o_TIMERA_FLAG <= 1'b0;
    end
    else begin
        if(i_TIMERA_IRQ_EN) o_TIMERA_FLAG <= timera_ovfl_z | o_TIMERA_FLAG;
        else o_TIMERA_FLAG <= 1'b0;
    end

    if(~mrst_n || i_TIMERB_FRST) begin
        o_TIMERB_FLAG <= 1'b0;
    end
    else begin
        if(i_TIMERB_IRQ_EN) o_TIMERB_FLAG <= timerb_ovfl_z | o_TIMERB_FLAG;
        else o_TIMERB_FLAG <= 1'b0;
    end

    o_IRQ_n <= ~(o_TIMERA_FLAG | o_TIMERB_FLAG);
end else if(i_SS_WE) {o_TIMERA_FLAG, o_TIMERB_FLAG, o_IRQ_n} <= i_SS_D[38:36]; //IK2

//IK2: the timer state vector
assign  o_SS_Q = {o_TIMERA_FLAG, o_TIMERB_FLAG, o_IRQ_n,
                  timerb_q, timerb_cf, timerb_cnt, timerb_ld, timerb_rst, timerb_ovfl_z,
                  timerb_prescaler_q, timerb_prescaler_cf, timerb_prescaler_ovfl_z, timerb_prescaler_cnt,
                  timera_q, timera_cf, timera_cnt, timera_ld, timera_rst, timera_ovfl_z, timera_run_ik1};

endmodule
