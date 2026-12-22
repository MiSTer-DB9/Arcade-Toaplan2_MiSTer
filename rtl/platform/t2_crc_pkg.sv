// SPDX-License-Identifier: GPL-3.0-or-later
// CRC steps shared by the loader, the read-back engine and the recorder.
`default_nettype none

package t2_crc_pkg;
    // CRC-32/IEEE byte step (reflected 0xEDB88320): the ROM image CRC.
    function automatic logic [31:0] crc32_ieee_byte(input logic [31:0] c, input logic [7:0] d);
        logic [31:0] r;
        r = c ^ {24'd0, d};
        for (int i = 0; i < 8; i++) r = r[0] ? (r >> 1) ^ 32'hEDB88320 : r >> 1;
        return r;
    endfunction

    // CRC-32 MSB first (0x04C11DB7, not reflected, init 0) over 96 bits: the recorder's event CRC.
    function automatic logic [31:0] crc32_msb96(input logic [31:0] c, input logic [95:0] d);
        logic [31:0] r;
        r = c;
        for (int i = 95; i >= 0; i--) r = {r[30:0], 1'b0} ^ ((r[31] ^ d[i]) ? 32'h04C11DB7 : 32'h0);
        return r;
    endfunction
endpackage

`default_nettype wire
