// =============================================================================
// Module: uart_tx
// Description: 9600 baud UART transmitter. Sends a 4-byte packet whenever
//              tx_start pulses:
//
//              Byte 0: 0xAA           - frame start marker
//              Byte 1: temp[15:8]     - integer Celsius (e.g. 38 for 38.x C)
//              Byte 2: temp[7:0]      - fractional part  (x/256 C)
//              Byte 3: fever_flag     - 0x00 normal, 0x01 fever
//
//              Each byte: 1 start bit (low) + 8 data bits (LSB first) + 1 stop bit (high)
//              = 10 bits per byte, 4 bytes per packet = 40 bits total
//
//              Baud rate = CLK_FREQ / BAUD_DIV
//              Default: 100 MHz / 10416 = 9600.6 baud (0.006% error)
//              For 50 MHz: set BAUD_DIV = 5208
//
// =============================================================================

module uart_tx #(
    parameter CLK_FREQ = 100_000_000,
    parameter BAUD     = 9600,
    parameter BAUD_DIV = CLK_FREQ / BAUD   // 10416 @ 100MHz, 5208 @ 50MHz
)(
    input  wire        clk,
    input  wire        reset,

    // From temp_reader
    input  wire [15:0] temp_data,     // Q8.8 temperature (temp_output)
    input  wire        fever_flag,    // fever indicator
    input  wire        tx_start,      // pulse from tx_request

    // UART pin
    output reg         tx,            // serial output line

    // Status
    output reg         tx_busy        // 1 while transmitting
);

    // -------------------------------------------------------------------------
    // Baud rate generator
    // -------------------------------------------------------------------------
    integer baud_cnt;
    reg     baud_tick;

    always @(posedge clk) begin
        if (reset) begin
            baud_cnt  <= 0;
            baud_tick <= 0;
        end else if (baud_cnt == BAUD_DIV - 1) begin
            baud_cnt  <= 0;
            baud_tick <= 1;
        end else begin
            baud_cnt  <= baud_cnt + 1;
            baud_tick <= 0;
        end
    end

    // -------------------------------------------------------------------------
    // Packet buffer: [0xAA, temp[15:8], temp[7:0], fever]
    // -------------------------------------------------------------------------
    reg [7:0] packet [0:3];

    // -------------------------------------------------------------------------
    // FSM
    // -------------------------------------------------------------------------
    localparam IDLE      = 3'd0,
               LOAD      = 3'd1,
               START_BIT = 3'd2,
               DATA_BITS = 3'd3,
               STOP_BIT  = 3'd4,
               NEXT_BYTE = 3'd5;

    reg [2:0] state;
    reg [1:0] byte_idx;   // which byte of packet (0-3)
    reg [2:0] bit_idx;    // which bit of current byte (0-7)
    reg [7:0] shift_reg;  // current byte being sent

    always @(posedge clk) begin
        if (reset) begin
            state    <= IDLE;
            tx       <= 1'b1;    // UART idle = high
            tx_busy  <= 1'b0;
            byte_idx <= 2'd0;
            bit_idx  <= 3'd0;
        end else begin
            case (state)

                IDLE: begin
                    tx      <= 1'b1;
                    tx_busy <= 1'b0;
                    if (tx_start) begin
                        state   <= LOAD;
                        tx_busy <= 1'b1;
                    end
                end

                LOAD: begin
                    // Latch packet contents
                    packet[0] <= 8'hAA;            // frame marker
                    packet[1] <= temp_data[15:8];  // integer Celsius
                    packet[2] <= temp_data[7:0];   // fractional
                    packet[3] <= {7'b0, fever_flag}; // 0x00 or 0x01
                    byte_idx  <= 2'd0;
                    state     <= START_BIT;
                end

                START_BIT: begin
                    if (baud_tick) begin
                        tx        <= 1'b0;          // pull low = start bit
                        shift_reg <= packet[byte_idx];
                        bit_idx   <= 3'd0;
                        state     <= DATA_BITS;
                    end
                end

                DATA_BITS: begin
                    if (baud_tick) begin
                        tx        <= shift_reg[0];  // LSB first
                        shift_reg <= {1'b0, shift_reg[7:1]};
                        if (bit_idx == 3'd7)
                            state <= STOP_BIT;
                        else
                            bit_idx <= bit_idx + 1;
                    end
                end

                STOP_BIT: begin
                    if (baud_tick) begin
                        tx    <= 1'b1;              // stop bit high
                        state <= NEXT_BYTE;
                    end
                end

                NEXT_BYTE: begin
                    if (baud_tick) begin
                        if (byte_idx == 2'd3) begin
                            // All 4 bytes sent
                            state   <= IDLE;
                            tx_busy <= 1'b0;
                        end else begin
                            byte_idx <= byte_idx + 1;
                            state    <= START_BIT;
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule