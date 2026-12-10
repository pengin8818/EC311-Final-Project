module resonator_bank #(
    parameter NUM_MODES = 5,
    parameter MEM_FILE = "modal_coeffs.mem",
    parameter ADDR_WIDTH =
        (NUM_MODES <= 1) ? 1 : $clog2(NUM_MODES)
)(
    input wire clk,
    input wire rst,
    input wire sample_en,

    input wire signed [23:0] x, // excitation input

    output reg signed [31:0] mix, // sum of mode outputs
    output reg sample_valid, // =new mix is ready
    output wire busy // processing or clearing
);

    // fsm states
    localparam CLEAR = 3'd0, // initialize RAM
               IDLE  = 3'd1, // wait for sample
               LOAD  = 3'd2, // read mode data
               MAC1  = 3'd3, // c1*y1
               MAC2  = 3'd4, // c2*y2
               MAC3  = 3'd5, // g*x
               WRITE = 3'd6;

    reg [2:0] state;
    reg [ADDR_WIDTH-1:0] mode_idx;

    assign busy = (state != IDLE);

    // coefficient ROM & state RAM
    reg [53:0] coeff_rom [0:NUM_MODES-1];
    reg [47:0] state_ram [0:NUM_MODES-1];

    initial begin
        $readmemh(MEM_FILE, coeff_rom);
    end

    reg [53:0] coeff_word;
    reg [47:0] state_word;

    // unpack coefficients
    wire signed [17:0] c1;
    wire signed [17:0] c2;
    wire signed [17:0] g;

    assign c1 = $signed(coeff_word[53:36]);
    assign c2 = $signed(coeff_word[35:18]);
    assign g  = $signed(coeff_word[17:0]);

    // unpack previous state values
    wire signed [23:0] y1;
    wire signed [23:0] y2;

    assign y1 = $signed(state_word[47:24]);
    assign y2 = $signed(state_word[23:0]);

    // shared excitation registers
    reg signed [23:0] x_delay;
    reg signed [23:0] x_frame;

    // operand multiplexers
    reg signed [17:0] coeff_sel;
    reg signed [23:0] data_sel;

    always @(*) begin
        coeff_sel = 0;
        data_sel  = 0;

        case (state)
            MAC1: begin
                coeff_sel = c1;
                data_sel  = y1;
            end
            MAC2: begin
                coeff_sel = c2;
                data_sel  = y2;
            end
            MAC3: begin
                coeff_sel = g;
                data_sel  = x_frame;
            end
            default: begin
                coeff_sel = 0;
                data_sel  = 0;
            end
        endcase
    end

    // shared multiplier
    wire signed [41:0] product;

    assign product = coeff_sel * data_sel;

    // sign extension
    wire signed [43:0] product_ext;

    assign product_ext = $signed({{2{product[41]}}, product});

    // shared accumulator
    reg signed [43:0] acc; // c1y1+c2y2+gx

    // fixed-point rounding and rescaling
    // MAC result Q8.36->Q24.20
    wire signed [43:0] scaled;
    // scaled = round(acc/2^16)
    // 36->20 bits
    assign scaled =
        (acc + ((acc < 0) ?
        44'sd32767 : 44'sd32768)) >>> 16;

    // saturate/narrow
    // Q24.20->Q4.20
    reg signed [23:0] y_next;

    always @(*) begin
        if (scaled > 44'sd8388607)
            y_next = 24'sh7FFFFF;
        else if (scaled < -44'sd8388608)
            y_next = 24'sh800000;
        else
            y_next = scaled[23:0];
    end

    // accumulator for all modes
    reg signed [31:0] mix_acc;
    wire signed [31:0] mix_next;

    assign mix_next = mix_acc + $signed(y_next);

    // synchronous memory access
    always @(posedge clk) begin
        if (!rst) begin
            case (state)
                CLEAR:
                    state_ram[mode_idx] <= 48'd0;
                LOAD: begin
                    coeff_word <= coeff_rom[mode_idx];
                    state_word <= state_ram[mode_idx];
                end
                WRITE: // for 2nd order y[n]
                    state_ram[mode_idx] <= {y_next, y1};
            endcase
        end
    end

    // sequential controller
    always @(posedge clk) begin
        if (rst) begin
            state        <= CLEAR;
            mode_idx     <= 0;
            acc          <= 0;
            mix_acc      <= 0;
            mix          <= 0;
            x_delay      <= 0;
            x_frame      <= 0;
            sample_valid <= 0;
        end
        else begin
            sample_valid <= 0;

            case (state)
                CLEAR: begin
                    if (mode_idx == NUM_MODES-1) begin
                        mode_idx <= 0;
                        state <= IDLE;
                    end
                    else
                        mode_idx <= mode_idx + 1'b1;
                end
                IDLE: begin
                    if (sample_en) begin
                        mode_idx <= 0;
                        mix_acc  <= 0;

                        x_frame <= x_delay;
                        x_delay <= x;

                        state <= LOAD;
                    end
                end
                LOAD: begin
                    state <= MAC1;
                end
                MAC1: begin
                    acc <= product_ext;
                    state <= MAC2;
                end
                MAC2: begin
                    acc <= acc + product_ext;
                    state <= MAC3;
                end
                MAC3: begin
                    acc <= acc + product_ext;
                    state <= WRITE;
                end
                WRITE: begin
                    mix_acc <= mix_next;

                    if (mode_idx == NUM_MODES-1) begin
                        mix <= mix_next;
                        sample_valid <= 1;
                        state <= IDLE;
                    end
                    else begin
                        mode_idx <= mode_idx + 1'b1;
                        state <= LOAD;
                    end
                end
                default: begin
                    mode_idx <= 0;
                    state <= CLEAR;
                end
            endcase
        end
    end
endmodule