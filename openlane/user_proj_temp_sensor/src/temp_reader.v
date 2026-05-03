// =============================================================================
// Module: temp_reader
// Description: Final output register in the temperature sensing pipeline.
//              Receives filtered Q8.8 temperature from temp_filter,
//              latches it, asserts fever_flag above 38.0 C, and pulses
//              tx_request whenever the value changes.
//
//              Interface change from original:
//                - temp_input/output widened to [15:0] to match Q8.8
//                  pipeline (was [7:0] which lost the fractional byte)
//                - fever threshold changed from 8'd98 (Fahrenheit) to
//                  16'd9728 which is 38.0 C in Q8.8 (38 * 256 = 9728)
//
//              Fever zones (Q8.8):
//                Normal:   temp_input <= 9600  (≤ 37.5 C)
//                Elevated: temp_input <= 9728  (≤ 38.0 C)
//                Fever:    temp_input >  9728  (> 38.0 C)
//
//              To read output in Celsius: temp_output / 256.0
// =============================================================================

module temp_reader (
    input  wire        clk,
    input  wire        reset,
    input  wire [15:0] temp_input,    // Q8.8 from temp_filter.temp_avg
    input  wire        data_ready,    // avg_valid from temp_filter

    output reg  [15:0] temp_output,   // latched Q8.8 temperature
    output reg         fever_flag,    // 1 when temp > 38.0 C
    output reg         data_valid,    // pulses 1 when new value latched
    output reg         tx_request     // pulses 1 to request transmission
);

    // 38.0 C in Q8.8 = 38 * 256 = 9728
    localparam FEVER_THRESHOLD = 16'd9728;

    always @(posedge clk) begin
        data_valid <= 1'b0;
        tx_request <= 1'b0;

        if (reset) begin
            temp_output <= 16'd0;
            fever_flag  <= 1'b0;
            data_valid  <= 1'b0;
            tx_request  <= 1'b0;
        end else begin
            // Only latch when temp_filter signals a new averaged result
            if (data_ready) begin
                if (temp_input != temp_output) begin
                    temp_output <= temp_input;
                    data_valid  <= 1'b1;
                    tx_request  <= 1'b1;
                end
                // Fever flag updates on every valid sample
                fever_flag <= (temp_input > FEVER_THRESHOLD) ? 1'b1 : 1'b0;
            end
        end
    end

endmodule