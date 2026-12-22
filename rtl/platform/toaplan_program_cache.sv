// From TheJesusFish/Arcade-ToaplanV25_MiSTer c31e826 rtl/toaplanv25/toaplan_program_cache.sv lines 1-89, TheJesusFish, GPL-3.0-or-later.
// Unmodified.
// SPDX-License-Identifier: GPL-3.0-or-later
// One outstanding read; synchronous tag/data ways with no read/write overlap.
module toaplan_program_cache #(
    parameter int WORDS=2,
    parameter int SET_BITS=9
) (
    input  logic clk, rst,
    input  logic request, consume,
    input  logic [17:0] address,
    output logic ready, response,
    output logic [15:0] data,
    output logic slot_read,
    output logic [17:0] slot_address,
    input  logic slot_busy, slot_done,
    input  logic [16*WORDS-1:0] slot_data
);
    localparam int OFFSET_BITS=$clog2(WORDS);
    localparam int SETS=1<<SET_BITS;
    localparam int SET_WIDTH=SET_BITS==0 ? 1 : SET_BITS;
    localparam int DATA_BITS=16*WORDS;
    localparam int TAG_LOW=SET_BITS+OFFSET_BITS;
    typedef logic [18-TAG_LOW+DATA_BITS-1:0] entry_t;
    typedef enum logic [2:0] {IDLE, LOOKUP, ISSUE, FILL, REPLY} state_t;
    state_t state;
    logic [17:0] requested;
    logic replace_b;
    logic [SETS-1:0] valid_a,valid_b;
    logic recent_b_q;
    entry_t a,b;
    (* ramstyle = "M10K, no_rw_check" *) entry_t way_a [0:SETS-1];
    (* ramstyle = "M10K, no_rw_check" *) entry_t way_b [0:SETS-1];
    (* ramstyle = "M10K, no_rw_check" *) logic recent_b [0:SETS-1];

    wire [SET_WIDTH-1:0] index_in = SET_BITS==0 ? '0 : address[OFFSET_BITS+:SET_WIDTH];
    wire [SET_WIDTH-1:0] index_q = SET_BITS==0 ? '0 : requested[OFFSET_BITS+:SET_WIDTH];
    wire [17:TAG_LOW] tag_q = requested[17:TAG_LOW];
    wire hit_a = valid_a[index_q] && a[$bits(entry_t)-1:DATA_BITS]==tag_q;
    wire hit_b = valid_b[index_q] && b[$bits(entry_t)-1:DATA_BITS]==tag_q;
    wire [OFFSET_BITS+3:0] word_bit = {requested[OFFSET_BITS-1:0],4'd0};
    wire read_entry = request && ready;
    wire filling = !rst && state==FILL && slot_done;
    wire [SET_WIDTH-1:0] ram_index = filling ? index_q : index_in;

    assign ready = !rst && state==IDLE;
    assign response = !rst && state==REPLY;
    assign slot_read = !rst && state==ISSUE && !slot_busy;
    assign slot_address = {requested[17:OFFSET_BITS],{OFFSET_BITS{1'b0}}};

    always_ff @(posedge clk) begin
        if (filling && !replace_b) way_a[ram_index] <= {tag_q,slot_data};
        if (filling &&  replace_b) way_b[ram_index] <= {tag_q,slot_data};
        if (filling || (!rst && state==LOOKUP && (hit_a || hit_b)))
            recent_b[index_q] <= filling ? replace_b : hit_b;
        if (read_entry) begin
            a <= way_a[ram_index];
            b <= way_b[ram_index];
            recent_b_q <= recent_b[ram_index];
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            valid_a <= '0;
            valid_b <= '0;
        end else case (state)
            IDLE: if (read_entry) begin
                requested <= address;
                state <= LOOKUP;
            end
            LOOKUP: if (hit_a || hit_b) begin
                data <= hit_b ? b[word_bit+:16] : a[word_bit+:16];
                state <= REPLY;
            end else begin
                replace_b <= valid_a[index_q] && (!valid_b[index_q] || !recent_b_q);
                state <= ISSUE;
            end
            ISSUE: if (slot_read) state <= FILL;
            FILL: if (filling) begin
                if (replace_b) valid_b[index_q] <= 1'b1;
                else valid_a[index_q] <= 1'b1;
                data <= slot_data[word_bit+:16];
                state <= REPLY;
            end
            REPLY: if (consume) state <= IDLE;
            default: state <= IDLE;
        endcase
    end
endmodule
