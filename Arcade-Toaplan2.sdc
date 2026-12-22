# Derives the PLL clocks and their uncertainty.
derive_pll_clocks
derive_clock_uncertainty

# The SDRAM clock pin: the 2469 ps output inverted by the DDR output cell.
create_generated_clock -name SDRAM_CLK -divide_by 1 -invert \
    -source [get_pins {emu|pll|pll_inst|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}] \
    [get_ports SDRAM_CLK]
if {[get_collection_size [get_clocks SDRAM_CLK]] != 1} {
    error "SDRAM_CLK generated clock not created"
}

# SDRAM pin delays (AS4C32M16SB-7 and the module trace), as RaizingMD and ToaplanV25 use.
set_input_delay -clock SDRAM_CLK -max 8.0 [get_ports {SDRAM_DQ[*]}]
set_input_delay -clock SDRAM_CLK -min 2.5 [get_ports {SDRAM_DQ[*]}]
set_output_delay -clock SDRAM_CLK -max 2.5 \
    [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nCS SDRAM_nRAS SDRAM_nCAS SDRAM_nWE SDRAM_CKE}]
set_output_delay -clock SDRAM_CLK -min -1.8 \
    [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nCS SDRAM_nRAS SDRAM_nCAS SDRAM_nWE SDRAM_CKE}]

# DQ capture: rdata_reg is read only through the CAP_DELAY=1 capture pipe, so its data is taken at the second edge.
# A build with no SDRAM read path has no rdata_reg anywhere; one with a read path must match all sixteen exactly.
set t2_dq [get_ports {SDRAM_DQ[*]}]
set t2_any_capture [get_registers -nowarn {*rdata_reg[*]}]
if {[get_collection_size $t2_any_capture] == 0} {
    post_message -type warning "No SDRAM read path in this build: DQ capture multicycle not applied"
} else {
    set t2_capture [get_registers {emu|sdram|ram|rdata_reg[*]}]
    if {[get_collection_size $t2_dq] != 16 || [get_collection_size $t2_capture] != 16} {
        error "Expected exactly sixteen SDRAM DQ capture registers"
    }
    set_multicycle_path -setup -end 2 -from $t2_dq -to $t2_capture
    set_multicycle_path -hold -end 0 -from $t2_dq -to $t2_capture
}

# JTAG hub clock (debug builds only; a release has no hub): 33 MHz as the USB-Blaster II runs, asynchronous to the
# core. Created here only if nothing else has constrained it; the message records which (JTAG_RECORDER_PLAN 5).
if {[get_collection_size [get_ports -nowarn altera_reserved_tck]] > 0} {
    if {[get_collection_size [get_clocks -nowarn altera_reserved_tck]] == 0} {
        create_clock -name altera_reserved_tck -period 30.303 [get_ports altera_reserved_tck]
        post_message -type info "T2: altera_reserved_tck was unconstrained; constrained here at 33 MHz"
    } else {
        post_message -type info "T2: altera_reserved_tck already constrained before this SDC"
    }
    set_clock_groups -asynchronous -group [get_clocks altera_reserved_tck]
}

# T80: its registers, z180_q and the MCU helper's WAIT into T80's registers get 2 clocks (no T80 enable on the clock after any of them changes); proved by tb_t80_mc (Z180 0/1, helper cen).
set t2_t80 {*t2_snd_z80:snd_z80|raizing_z80:z80|T80:chip|}
if {[get_collection_size [get_registers -nowarn "${t2_t80}*"]] == 0} {
    post_message -type warning "No T80 in this build: T80 multicycle not applied"
} else {
    set t2_cen_only {WZ[*]* IR[*]* ISet[*]* XY_State[*]* MCycles[*]* DO[*]* Alternate* Read_To_Reg_r[*]* Arith16_r* BTR_r*
        Z16_r* ALU_Op_r[*]* Save_ALU_r* PreserveC_r* XY_Ind* I_RXDD* Z_IOX* MULU_Prod32[*]* MULU_Fakt1[*]* RegAddrA_r[*]*
        RegAddrB_r[*]* RegAddrC[*]* IncDecZ* RegBusA_r[*]* BusA[*]* BusB[*]* RFSH_n* TState[*]* MCycle[*]* Pre_XY_F_M[*]*
        Halt_FF* NMICycle* IntCycle* No_BTR* Auto_Wait_t1* Auto_Wait_t2* M1_n* BusReq_s* BusAck*}
    set t2_dirset {ACC[*]* F[*]* Ap[*]* Fp[*]* I[*]* R[*]* SP[*]* PC[*]* A[*]* IStatus[*]* IntE_FF1* IntE_FF2*
        T80_Reg:Regs|RegsH[*]* T80_Reg:Regs|RegsL[*]*}
    set t2_from {}
    foreach n $t2_cen_only { lappend t2_from "$t2_t80$n" }
    set t2_to $t2_from
    foreach n $t2_dirset { lappend t2_to "$t2_t80$n" }
    # DIRSet registers (raizing_z80 R4), z180_q and the helper's wreg as sources too: proved by tb_t80_mc (Z180 0/1, helper cen)
    foreach n $t2_dirset { lappend t2_from "$t2_t80$n" }
    lappend t2_from {*t2_snd_z80:snd_z80|z180_q*} {*t2_hd647180:mcu|hd647180_bus:helper|wreg*}
    set t2_mc_from [get_registers -nowarn $t2_from]
    set t2_mc_to [get_registers -nowarn $t2_to]
    if {[get_collection_size $t2_mc_from] == 0 || [get_collection_size $t2_mc_to] == 0} {
        error "T80 multicycle: no source or destination register found"
    }
    set_multicycle_path -setup -end 2 -from $t2_mc_from -to $t2_mc_to
    set_multicycle_path -hold -end 1 -from $t2_mc_from -to $t2_mc_to
    post_message -type info "T2: T80 multicycle on [get_collection_size $t2_mc_from] source and [get_collection_size $t2_mc_to] destination registers"
}
