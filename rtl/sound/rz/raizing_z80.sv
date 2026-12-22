// From MiSTer-devel/Arcade-RaizingMD_MiSTer b718fb0 rtl/sound/raizing_sound.sv lines 1780-1998, TheJesusFish, BSD-3-Clause.
// Modified: patches R3 (Z180 in, Z_MCE out, no refresh MREQ at Z180 = 1) and R4 (no T80 enable on the clock after a register restore); see patches/.
// SPDX-License-Identifier: BSD-3-Clause
// The raizing_z80 module below is distributed under BSD-3-Clause.
// T80 wrapper: T80s-style bus strobes, canonical-boundary hold, register-image restore via REG/DIR.
module raizing_z80 #(
    parameter integer CANONICAL_TIMEOUT_CYCLES=8100000,
    parameter integer RESTORE_TIMEOUT_CYCLES=16384
) (
    input clk,reset,cen,wait_n,int_n,hold_request,
    input Z180,
    input tri1 nmi_n,busrq_n,
    output busak_n,
    input canonical_hold,
    output held,held_base,stop_ready,canonical_ready,canonical_service,restore_busy,
    output reg canonical_fault,
    input restore,
    input [255:0] restore_state,
    output [255:0] capture_state,
    output reg restore_done,
    output [15:0] address,
    input [7:0] data_in,
    output [7:0] data_out,
    output reg rd_n,wr_n,mreq_n,iorq_n,
    output m1_n,halt_n,
    output Z_MCE
);
    localparam [2:0] RUN=0, RESET_CORE=1, PRIME_REGISTERS=2, INJECT_JP=3,
        FINAL_REGISTERS=4, RESTORE_FINISH=5, RESTORE_FAILED=6;
    localparam integer CW=$clog2(CANONICAL_TIMEOUT_CYCLES+1);
    localparam integer RW=$clog2(RESTORE_TIMEOUT_CYCLES+1);
    wire [211:0] registers;
    wire [2:0] mc,ts;
    wire no_read,write_cycle,io_cycle,int_cycle_n;
    wire [15:0] core_address;
    wire [7:0] core_data_out;
    wire core_m1_n,core_halt_n,core_busak_n;
    reg [1:0] nmi_rearmed;
    reg [7:0] read_data;
    reg hold_latched,canonical_latched,reset_nmi_rearm;
    reg [1:0] prefix;
    reg jp_pending;
    reg [1:0] jp_operands;
    reg [15:0] jp_target;
    reg jr_pending,jr_unconditional,jr_operand,jr_stop_eligible;
    reg [15:0] jr_sequential,jr_target;
    reg [2:0] restore_phase;
    reg [255:0] restore_image;
    reg [1:0] private_progress;
    reg [CW-1:0] canonical_timer;
    reg [RW-1:0] restore_timer;
    reg pending_ei;
    reg dirset_q;
    wire private_bus=restore_phase!=RUN;
    assign restore_busy=private_bus;
    wire core_reset=reset || restore_phase==RESET_CORE;
    wire register_restore=restore_phase==PRIME_REGISTERS || restore_phase==FINAL_REGISTERS;
    wire boundary_pre=mc==1 && ts==2 && int_cycle_n && (prefix==0 || prefix==3);
    wire boundary=boundary_pre && wait_n;
    wire absolute_complete=jp_pending && jp_operands==2 && core_address==jp_target && registers[79:64]==jp_target;
    // Operand capture qualifies the JR; the PC match confirms the branch was taken.
    wire relative_complete=jr_pending && jr_stop_eligible &&
        core_address==jr_target && registers[79:64]==jr_target;
    wire canonical_terms=core_halt_n && nmi_n && nmi_rearmed==3 &&
        busrq_n && core_busak_n && (absolute_complete || relative_complete);
    wire canonical_boundary=boundary && canonical_terms;
    wire acquire=canonical_hold && !canonical_latched && !canonical_fault && restore_phase==RUN;
    wire ordinary_stop=hold_request && !acquire;
    wire stop_now=(ordinary_stop && boundary) || (acquire && canonical_boundary);
    wire private_complete=restore_phase==INJECT_JP && private_progress==3 &&
        mc==1 && ts==2 && int_cycle_n && core_address==restore_image[79:64];
    wire cpu_cen=cen && !dirset_q && ((restore_phase==RUN && !(hold_latched && !acquire) && !stop_now) ||
        (restore_phase==INJECT_JP && !private_complete));
    wire [7:0] private_data=core_address==16'd1 ? restore_image[71:64] :
        core_address==16'd2 ? restore_image[79:72] : 8'hc3;
    wire [7:0] bus_data=private_bus ? private_data : data_in;
    wire [211:0] architectural_state=
        {registers[211:210] | {2{pending_ei && boundary}},registers[209:0]};
    wire valid_image=restore_state[255:214]==0 && restore_state[213] && !restore_state[212];
    reg [211:0] register_image;
    always @* begin
        register_image=restore_image[211:0];
        if(restore_phase==PRIME_REGISTERS) register_image[79:64]=0;
    end
    assign canonical_ready=canonical_hold && canonical_latched && hold_latched &&
        restore_phase==RUN && !canonical_fault;
    assign canonical_service=acquire && restore_phase==RUN;
    assign held=(hold_latched && !acquire) || (stop_now && restore_phase==RUN);
    // held split around wait_n; boards rebuild held from their own wait_n.
    assign held_base=hold_latched && !acquire;
    assign stop_ready=restore_phase==RUN && boundary_pre && (ordinary_stop || (acquire && canonical_terms));
`ifdef SIMULATION
    always @(posedge clk)
        if(held !== (held_base || (wait_n && stop_ready))) $fatal(1, "Z80_HELD_SPLIT_MISMATCH");
`endif
    // Bit 213 is a required canonical-image marker; bit 212 remains HALT status.
    assign capture_state={42'd0,canonical_ready,!core_halt_n,architectural_state};
    assign address=private_bus ? restore_image[79:64] : core_address;
    assign data_out=private_bus ? 8'd0 : core_data_out;
    assign m1_n=private_bus ? 1'b1 : core_m1_n;
    assign halt_n=private_bus ? 1'b1 : core_halt_n;
    assign busak_n=private_bus ? 1'b1 : core_busak_n;

    T80 #(.Mode(0),.IOWait(1)) chip (
        .RESET_n(!core_reset),.CLK_n(clk),.CEN(cpu_cen),.WAIT_n(private_bus ? 1'b1 : wait_n),
        .INT_n(private_bus ? 1'b1 : int_n),.NMI_n(private_bus || reset_nmi_rearm ? 1'b1 : nmi_n),
        .BUSRQ_n(private_bus ? 1'b1 : busrq_n),.M1_n(core_m1_n),
        .IORQ(io_cycle),.NoRead(no_read),.Write(write_cycle),.RFSH_n(),.HALT_n(core_halt_n),
        .BUSAK_n(core_busak_n),.A(core_address),.DInst(private_bus ? 8'hc3 : data_in),.DI(read_data),
        .DO(core_data_out),.MC(mc),.TS(ts),.IntCycle_n(int_cycle_n),.IntE(),.Stop(),
        .R800_mode(1'b0),.out0(1'b0),.REG(registers),.DIRSet(register_restore),.DIR(register_image),
        .Z180(Z180),.Z_MCE(Z_MCE)
    );

    // R4: the clock after a DIRSet load gives the T80 no enable.
    always @(posedge clk) dirset_q<=register_restore;
    always @(posedge clk) begin
        if(core_reset || !nmi_n) nmi_rearmed<=0;
        else if(cen && nmi_rearmed!=3) nmi_rearmed<=nmi_rearmed+1'b1;
    end
    always @(posedge clk) begin
        restore_done<=0;
        // T80 keeps NMI edge history across reset; hold NMI high one edge after reset.
        reset_nmi_rearm<=reset;
        if(reset) begin
            restore_phase<=RUN; hold_latched<=0; canonical_latched<=0;
            canonical_fault<=0; canonical_timer<=0; restore_timer<=0;
            prefix<=0; pending_ei<=0; jp_pending<=0; jp_operands<=0; jp_target<=0;
            jr_pending<=0; jr_unconditional<=0; jr_operand<=0; jr_stop_eligible<=0; jr_sequential<=0; jr_target<=0;
            restore_image<=0; private_progress<=0;
        end else begin
            if(!canonical_hold && restore_phase==RUN) begin
                canonical_latched<=0; canonical_timer<=0; canonical_fault<=0;
            end
            if(restore && restore_phase==RUN) begin
                if(canonical_ready && valid_image) begin
                    restore_image<=restore_state; restore_phase<=RESET_CORE;
                    hold_latched<=1; canonical_latched<=0; restore_timer<=0;
                    prefix<=0; pending_ei<=0; jp_pending<=0; jp_operands<=0; private_progress<=0;
                    jr_pending<=0; jr_operand<=0; jr_stop_eligible<=0;
                end else canonical_fault<=1;
            end else if(restore_phase!=RUN) begin
                if(restore_phase!=RESTORE_FAILED && restore_timer>=RESTORE_TIMEOUT_CYCLES-1) begin
                    canonical_fault<=1; restore_phase<=RESTORE_FAILED;
                end else begin
                    restore_timer<=restore_timer+1'b1;
                    case(restore_phase)
                        RESET_CORE: restore_phase<=PRIME_REGISTERS;
                        PRIME_REGISTERS: restore_phase<=INJECT_JP;
                        INJECT_JP: begin
                            if(private_complete) restore_phase<=FINAL_REGISTERS;
                            else if(cpu_cen && ts==2) begin
                                if(mc==1 && private_progress==0) private_progress<=1;
                                if(mc==2 && private_progress==1) private_progress<=2;
                                if(mc==3 && private_progress==2) private_progress<=3;
                            end
                        end
                        FINAL_REGISTERS: restore_phase<=RESTORE_FINISH;
                        RESTORE_FINISH: begin
                            restore_phase<=RUN; restore_done<=1; canonical_latched<=1;
                            jp_pending<=1; jp_operands<=2; jp_target<=restore_image[79:64];
                        end
                        default: begin end
                    endcase
                end
            end else begin
                if(acquire) begin
                    if(canonical_boundary) begin hold_latched<=1; canonical_latched<=1; end
                    else begin
                        hold_latched<=0;
                        if(canonical_timer>=CANONICAL_TIMEOUT_CYCLES-1) canonical_fault<=1;
                        else canonical_timer<=canonical_timer+1'b1;
                    end
                end else if(!hold_request && !canonical_latched) hold_latched<=0;
                else if(boundary) hold_latched<=1;
                if(cpu_cen) begin
                    // Any interrupt acknowledgement invalidates the preceding JP.
                    if(!int_cycle_n) begin jp_pending<=0; jp_operands<=0; jr_pending<=0; jr_operand<=0; jr_stop_eligible<=0; end
                    if(mc==1 && ts==2 && wait_n && int_cycle_n) begin
                        pending_ei<=core_halt_n && prefix!=2 && data_in==8'hfb;
                        jp_pending<=core_halt_n && prefix!=2 && data_in==8'hc3;
                        jp_operands<=0;
                        jr_pending<=core_halt_n && prefix!=2 &&
                            (data_in==8'h18 || data_in==8'h20 || data_in==8'h28 || data_in==8'h30 || data_in==8'h38);
                        jr_unconditional<=data_in==8'h18;
                        jr_operand<=0; jr_stop_eligible<=0; jr_sequential<=core_address+16'd2;
                        if(prefix==2) prefix<=0;
                        else if(data_in==8'hdd || data_in==8'hfd) prefix<=1;
                        else if(data_in==8'hed) prefix<=2;
                        else if(data_in==8'hcb) prefix<=prefix==1 ? 2'd3 : 2'd2;
                        else prefix<=0;
                    end else if(jp_pending && ts==2 && wait_n) begin
                        if(mc==2 && jp_operands==0) begin jp_target[7:0]<=data_in; jp_operands<=1; end
                        if(mc==3 && jp_operands==1) begin jp_target[15:8]<=data_in; jp_operands<=2; end
                    end else if(jr_pending && mc==2 && ts==2 && wait_n && !jr_operand) begin
                        jr_target<=jr_sequential+{{8{data_in[7]}},data_in}; jr_operand<=1; jr_stop_eligible<=jr_unconditional || (|data_in);
                    end
                end
            end
        end
    end

    always @(posedge clk) begin
        if(!reset && restore_phase==RESTORE_FINISH) begin
            // Re-present the saved-PC fetch as private service ends; WAIT owns its completion.
            rd_n<=0; wr_n<=1; mreq_n<=0; iorq_n<=1;
        end else if(core_reset || private_bus || !core_busak_n || (restore && canonical_ready && valid_image)) begin
            rd_n<=1; wr_n<=1; mreq_n<=1; iorq_n<=1;
            if(core_reset) read_data<=0;
            else if(cpu_cen && ts==2) read_data<=bus_data;
        end else if(cpu_cen) begin
            rd_n<=1; wr_n<=1; mreq_n<=1; iorq_n<=1;
            if(mc==1) begin
                if(ts==1 || (ts==2 && !wait_n)) begin
                    rd_n<=!int_cycle_n; mreq_n<=!int_cycle_n; iorq_n<=int_cycle_n;
                end
                if(ts==3 && !Z180) mreq_n<=0;
            end else if(ts==1 || (ts==2 && !wait_n)) begin
                if(!no_read && !write_cycle) rd_n<=0;
                if(write_cycle) wr_n<=0;
                if((!no_read && !write_cycle) || write_cycle) begin
                    iorq_n<=!io_cycle; mreq_n<=io_cycle;
                end
            end
            if(ts==2 && wait_n) read_data<=data_in;
        end
    end
endmodule
