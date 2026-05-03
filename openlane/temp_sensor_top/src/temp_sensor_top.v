`default_nettype none

 

module user_proj_temp_sensor (

 

`ifdef USE_POWER_PINS
    inout vccd1,
    inout vssd1,
`endif

 

    // Wishbone Slave ports
    input         wb_clk_i,
    input         wb_rst_i,
    input         wbs_stb_i,
    input         wbs_cyc_i,
    input         wbs_we_i,
    input  [3:0]  wbs_sel_i,
    input  [31:0] wbs_dat_i,
    input  [31:0] wbs_adr_i,
    output        wbs_ack_o,
    output [31:0] wbs_dat_o,

 

    // Logic Analyzer Signals
    input  [127:0] la_data_in,
    output [127:0] la_data_out,
    input  [127:0] la_oenb,

 

    // IOs
    input  [37:0] io_in,
    output [37:0] io_out,
    output [37:0] io_oeb,

 

    // IRQ
    output [2:0] irq

 

);

 

    // ── Clock divider ──────────────────────────────────────────────────
    // Divides wb_clk_i by 4 to ease max-capacitance and skew errors
    // wb_clk_i=100MHz → clk=25MHz
    // wb_clk_i=50MHz  → clk=12.5MHz
    // To go slower: change 2'd1 to 3'd3 (÷8) or 4'd7 (÷16)
    reg [1:0] clk_div_cnt;
    reg       clk_slow;

 

    always @(posedge wb_clk_i or posedge wb_rst_i) begin
        if (wb_rst_i) begin
            clk_div_cnt <= 2'd0;
            clk_slow    <= 1'b0;
        end else begin
            if (clk_div_cnt == 2'd1) begin
                clk_div_cnt <= 2'd0;
                clk_slow    <= ~clk_slow;
            end else begin
                clk_div_cnt <= clk_div_cnt + 1;
            end
        end
    end

 

    // All submodules run on slow clock
    // Wishbone ack still uses wb_clk_i so management core stays in sync
    wire clk = clk_slow;
    wire rst  = wb_rst_i;

 

    // ── Internal wires ────────────────────────────────────────────────
    wire        comp_out;
    wire        fever_flag;
    wire [9:0]  adc_data;
    wire        adc_eoc;
    wire [15:0] cal_gain;
    wire [15:0] cal_offset;
    wire        cal_enable;
    wire [15:0] temp_out;
    wire        temp_valid;
    wire [15:0] temp_avg;
    wire        avg_valid;
    wire [15:0] temp_output;
    wire        fever_flag_int;
    wire        data_valid;
    wire        tx_request;

 

    // ── Wishbone registers ─────────────────────────────────────────────
    reg        wb_ack;
    wire       wb_valid;
    reg        cal_wr_en;
    reg [1:0]  cal_addr;
    reg [15:0] cal_wr_data;

 

    assign fever_flag = fever_flag_int;
    assign wb_valid   = wbs_cyc_i & wbs_stb_i;
    assign wbs_ack_o  = wb_ack;
    assign irq        = 3'b0;

 

    // ── Logic Analyzer outputs — expose internals for debug ────────────
    assign la_data_out[15:0]   = temp_output;
    assign la_data_out[31:16]  = temp_avg;
    assign la_data_out[41:32]  = adc_data;
    assign la_data_out[42]     = fever_flag_int;
    assign la_data_out[43]     = adc_eoc;
    assign la_data_out[44]     = data_valid;
    assign la_data_out[45]     = tx_request;
    assign la_data_out[46]     = cal_enable;
    assign la_data_out[127:47] = 81'b0;

 

    // ── Logic Analyzer inputs — terminate unused ───────────────────────
    wire _unused_la = &{la_data_in[127:0], la_oenb[127:0], 1'b0};

 

    // ── IO direction ───────────────────────────────────────────────────
    // oeb: 0 = output, 1 = input
    assign io_oeb[4:0]   = 5'b11111;  // inputs  — reserved
    assign io_oeb[20:5]  = 16'h0000;  // outputs — temp_output[15:0]
    assign io_oeb[21]    = 1'b1;      // input   — comp_out
    assign io_oeb[22]    = 1'b0;      // output  — adc_eoc
    assign io_oeb[23]    = 1'b0;      // output  — fever_flag
    assign io_oeb[24]    = 1'b0;      // output  — data_valid
    assign io_oeb[25]    = 1'b0;      // output  — tx_request
    assign io_oeb[37:26] = 12'hFFF;  // inputs  — unused (pin 6 = mgmt UART)

 

    // ── IO connections ─────────────────────────────────────────────────
    assign comp_out      = io_in[21];

 

    assign io_out[4:0]   = 5'b00000;
    assign io_out[20:5]  = temp_output;
    assign io_out[21]    = 1'b0;
    assign io_out[22]    = adc_eoc;
    assign io_out[23]    = fever_flag;
    assign io_out[24]    = data_valid;
    assign io_out[25]    = tx_request;
    assign io_out[37:26] = 12'h000;

 

    // Terminate unused io_in bits
    wire _unused_io = &{io_in[4:0], io_in[37:26], 1'b0};

 

    // Terminate unused wishbone bits
    wire _unused_wbs = &{wbs_adr_i[31:5], wbs_adr_i[1:0],
                         wbs_dat_i[31:16],
                         wbs_sel_i, 1'b0};

 

    // ── Wishbone read mux ──────────────────────────────────────────────
    // Management RISC-V reads these to send via management UART (pin 6)
    //   REG 0x00 → cal_gain
    //   REG 0x04 → cal_offset
    //   REG 0x08 → adc_data (raw)
    //   REG 0x0C → temp_out (pre-filter Q8.8)
    //   REG 0x10 → temp_output (final latched Q8.8)
    //   REG 0x14 → status {tx_request, data_valid, fever_flag}
    //   REG 0x18 → temp_avg (filter output Q8.8)
    //   REG 0x1C → adc_data (alias)
    assign wbs_dat_o =
        (wbs_adr_i[4:2] == 3'b000) ? {16'b0, cal_gain}    :
        (wbs_adr_i[4:2] == 3'b001) ? {16'b0, cal_offset}  :
        (wbs_adr_i[4:2] == 3'b010) ? {22'b0, adc_data}    :
        (wbs_adr_i[4:2] == 3'b011) ? {16'b0, temp_out}    :
        (wbs_adr_i[4:2] == 3'b100) ? {16'b0, temp_output} :
        (wbs_adr_i[4:2] == 3'b101) ? {29'b0, tx_request,
                                              data_valid,
                                              fever_flag}  :
        (wbs_adr_i[4:2] == 3'b110) ? {16'b0, temp_avg}    :
        (wbs_adr_i[4:2] == 3'b111) ? {22'b0, adc_data}    :
        32'hDEAD_BEEF;

 

    // ── Wishbone write logic — runs on wb_clk_i for mgmt core sync ────
    always @(posedge wb_clk_i) begin
        if (wb_rst_i) begin
            wb_ack      <= 1'b0;
            cal_wr_en   <= 1'b0;
            cal_addr    <= 2'b00;
            cal_wr_data <= 16'h0000;
        end else begin
            wb_ack    <= 1'b0;
            cal_wr_en <= 1'b0;

 

            if (wb_valid && !wb_ack) begin
                wb_ack <= 1'b1;
                if (wbs_we_i) begin
                    case (wbs_adr_i[4:2])
                        3'b000: begin
                            cal_wr_en   <= 1'b1;
                            cal_addr    <= 2'b00;
                            cal_wr_data <= wbs_dat_i[15:0];
                        end
                        3'b001: begin
                            cal_wr_en   <= 1'b1;
                            cal_addr    <= 2'b01;
                            cal_wr_data <= wbs_dat_i[15:0];
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

 

    // ── Submodule instantiations ───────────────────────────────────────
    sar_adc u_sar_adc (
        .clk         (clk),
        .rst         (rst),
        .comp_out    (comp_out),
        .digital_out (adc_data),
        .EOC         (adc_eoc)
    );

 

    cal_regs u_cal_regs (
        .clk         (clk),
        .reset       (rst),
        .cal_wr_en   (cal_wr_en),
        .cal_addr    (cal_addr),
        .cal_wr_data (cal_wr_data),
        .cal_gain    (cal_gain),
        .cal_offset  (cal_offset),
        .cal_enable  (cal_enable)
    );

 

    temp_conversion u_temp_conversion (
        .clk        (clk),
        .reset      (rst),
        .adc_data   (adc_data),
        .adc_eoc    (adc_eoc),
        .cal_gain   (cal_gain),
        .cal_offset (cal_offset),
        .cal_enable (cal_enable),
        .temp_out   (temp_out),
        .temp_valid (temp_valid)
    );

 

    temp_filter u_temp_filter (
        .clk        (clk),
        .reset      (rst),
        .temp_in    (temp_out),
        .temp_valid (temp_valid),
        .temp_avg   (temp_avg),
        .avg_valid  (avg_valid)
    );

 

    temp_reader u_temp_reader (
        .clk         (clk),
        .reset       (rst),
        .temp_input  (temp_avg),
        .data_ready  (avg_valid),
        .temp_output (temp_output),
        .fever_flag  (fever_flag_int),
        .data_valid  (data_valid),
        .tx_request  (tx_request)
    );

 

endmodule