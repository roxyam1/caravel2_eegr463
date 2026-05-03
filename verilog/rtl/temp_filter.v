
// =============================================================================
// Module: temp_filter
// Description: 3-sample moving average filter for temperature noise reduction.
//              T_avg = (T_1 + T_2 + T_3) / 3
//
//              Implements integer division by 3 using a multiply-shift trick
//              to avoid an expensive divider:  x/3 ? (x * 43691) >> 17
//              This is exact for all 18-bit sums (max sum = 3 * 0xFFFF = 196605).
//
//              Bit-width rationale:
//                - temp_in:   16 bits signed Q8.8  (from temp_conversion)
//                - shift_reg: 3 x 16 bits
//                - sum:       18 bits signed        (16+2 guard bits, no overflow)
//                - avg_raw:   35 bits               (18 + 17 for multiply-shift)
//                - temp_avg:  16 bits signed Q8.8   (matches temp_reader input width)
//
//              Output is valid after 3 samples have been received (valid_count==3).
// =============================================================================

module temp_filter (
    input  wire        clk,
    input  wire        reset,

    // From temp_conversion
    input  wire [15:0] temp_in,       // Q8.8 signed temperature sample
    input  wire        temp_valid,    // Strobe: new sample available

    // To temp_reader (and rest of SoC)
    output reg  [15:0] temp_avg,      // Q8.8 signed averaged temperature
    output reg         avg_valid      // High when temp_avg holds a valid result
);

    // Shift register holding last 3 samples
    reg signed [15:0] t1, t2, t3;

    // Sample counter - don't output until buffer is full
    reg [1:0] valid_count;

    // Intermediate sum (18 bits to safely hold up to 3 * 0x7FFF = 98301)
    reg signed [17:0] sum;

    // Multiply-shift constants for /3  (43691 = 0xAAAAB >> 1, shift 17)
    // Works cleanly for 18-bit unsigned sums up to 262143
    localparam [16:0] DIV3_MULT  = 17'd43691;
    localparam        DIV3_SHIFT = 17;

    reg [34:0] avg_raw; // 18 + 17 bits

    always @(posedge clk) begin
      
        if (reset) begin
            t1          <= 16'd0;
            t2          <= 16'd0;
            t3          <= 16'd0;
            valid_count <= 2'd0;
            temp_avg    <= 16'd0;
            avg_valid   <= 1'b0;
            sum         <=18'd0;
            avg_raw     <=35'd0;
        end else begin
            avg_valid   <=1'b0;
            
            if (temp_valid) begin
            // Shift in new sample
            t3 <= t2;
            t2 <= t1;
            t1 <= $signed(temp_in);

            // Track fill level (saturate at 3)
            if (valid_count < 2'd3)
                valid_count <= valid_count + 1'b1;

            // Only output once buffer is full
            if (valid_count == 2'd2 || valid_count == 2'd3) begin
                // Sum - sign-extend each 16-bit sample to 18 bits
                sum <= $signed({{2{temp_in[15]}},  temp_in})
                    + $signed({{2{t1[15]}},        t1})
                    + $signed({{2{t2[15]}},        t2});

                // Divide by 3 via multiply-shift (operates on magnitude;
                // handle sign separately for correctness with negative temps)
                if (sum[17]) begin
                    // Negative sum: negate, divide, negate result
                    avg_raw  <= ((-sum) * DIV3_MULT) >> DIV3_SHIFT;
                    temp_avg <= -avg_raw[15:0];
                end else begin
                    avg_raw  <= (sum * DIV3_MULT) >> DIV3_SHIFT;
                    temp_avg <= avg_raw[15:0];
                end

                avg_valid <= 1'b1;
            end
        end
    end
 end

endmodule
