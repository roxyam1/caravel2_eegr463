// =============================================================================
// Module: temp_conversion
// Description: Converts 10-bit SAR ADC voltage output to temperature using
//              T = voltage * gain + offset. Gain and offset are supplied
//              by the calibration register block (cal_regs).
//
//              Bit-width rationale:
//                - adc_data:    10 bits  (matches sar_adc digital_out)
//                - cal_gain:    16 bits  (Q8.8 fixed-point, allows fine gain steps)
//                - cal_offset:  16 bits  (Q8.8 fixed-point, unsigned positive only)
//                - product:     26 bits  (10 + 16 = 26, no overflow)
//                - product_sc:  26 bits  after >> 8 to re-align to Q8.8
//                - temp_raw:    26 bits  before truncation
//                - temp_out:    16 bits  Q8.8 (divide by 256 for real Celsius)
//
//              Fixed-point convention (Q8.8):
//                - gain   = desired_gain   * 256  (e.g. 0.322 -> 82)
//                - offset = desired_offset * 256  (e.g. 36.0  -> 9216)
//                - output: temp_out / 256 = temperature in Celsius
// =============================================================================

module temp_conversion (
    input  wire        clk,
    input  wire        reset,

    // From sar_adc
    input  wire [9:0]  adc_data,      // Raw 10-bit ADC result
    input  wire        adc_eoc,       // End-of-conversion strobe from sar_adc

    // From cal_regs (calibration block)
    input  wire [15:0] cal_gain,      // Q8.8 gain  (unsigned)
    input  wire [15:0] cal_offset,    // Q8.8 offset (unsigned, positive Celsius shift)
    input  wire        cal_enable,    // 1 = apply calibration, 0 = pass gain=1,offset=0

    // To temp_filter / temp_reader
    output reg  [15:0] temp_out,      // Q8.8 temperature (divide by 256 for Celsius)
    output reg         temp_valid     // Pulses 1 for one clock when temp_out is updated
);

    // Mux calibration values: if cal_enable=0, use unity gain / zero offset
    wire [15:0] eff_gain   = cal_enable ? cal_gain   : 16'h0100; // 1.0 in Q8.8
    wire [15:0] eff_offset = cal_enable ? cal_offset : 16'h0000;

    // Combinational intermediate calculations (chained, same-cycle)
    wire [25:0] product    = {{10{1'b0}}, adc_data} * {{10{1'b0}}, eff_gain};  // WIDTHEXPAND fix: explicit zero-extend both operands
    wire [25:0] product_sc = product >> 8;
    wire [25:0] temp_raw   = product_sc + {{10{1'b0}}, eff_offset};            // WIDTHEXPAND fix: explicit zero-extend eff_offset

    always @(posedge clk) begin
        temp_valid <= 1'b0;  // default: no new data

        if (reset) begin
            temp_out   <= 16'd0;
            temp_valid <= 1'b0;
        end else if (adc_eoc) begin
            // Register the final result on the clock edge
            temp_out   <= temp_raw[15:0];
            temp_valid <= 1'b1;
        end
    end

endmodule