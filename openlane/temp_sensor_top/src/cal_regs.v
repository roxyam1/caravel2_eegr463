// =============================================================================
// Module: cal_regs
// Description: Calibration register file. Stores gain, offset, and enable
//              parameters used by temp_conversion. Configured via a simple
//              3-signal write bus (cal_wr_en, cal_addr, cal_wr_data) which
//              can be driven by:
//                - An on-chip processor (AHB/APB slave wrapper added externally)
//                - A scan/JTAG test interface
//                - A top-level testbench stimulus (used in tb_cal_regs)
//
//              No second ADC or analog hardware needed - gain and offset are
//              pure digital values written by firmware or test vectors.
//
//              Register Map (cal_addr):
//                2'b00  ? cal_gain   [15:0]  (Q8.8, unsigned)
//                2'b01  ? cal_offset [15:0]  (Q8.8, signed 2's complement)
//                2'b10  ? cal_enable [0]     (bit 0 only; rest ignored on write)
//
//              Default power-on values: gain=1.0 (0x0100), offset=0, enable=1
// =============================================================================

module cal_regs (
    input  wire        clk,
    input  wire        reset,

    // Write interface (from processor / external config)
    input  wire        cal_wr_en,     // Write enable (active high, one-cycle pulse)
    input  wire [1:0]  cal_addr,      // Register select (see map above)
    input  wire [15:0] cal_wr_data,   // Data to write

    // Calibration outputs ? temp_conversion
    output reg  [15:0] cal_gain,      // Q8.8 gain
    output reg  [15:0] cal_offset,    // Q8.8 signed offset
    output reg         cal_enable     // Enable calibration application
);

    always @(posedge clk) begin
        if (reset) begin
            cal_gain   <= 16'h0100;   // Default: 1.0 in Q8.8
            cal_offset <= 16'h0000;   // Default: 0
            cal_enable <= 1'b1;       // Default: calibration on
        end else if (cal_wr_en) begin
            case (cal_addr)
                2'b00: cal_gain   <= cal_wr_data;
                2'b01: cal_offset <= cal_wr_data;
                2'b10: cal_enable <= cal_wr_data[0];
                default: ; // ignore undefined addresses
            endcase
        end
    end

endmodule