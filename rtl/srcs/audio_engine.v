module audio_engine #(
    parameter NUM_MODES = 5,
    parameter MEM_FILE = "modal_coeffs.mem",
    parameter OUTPUT_SHIFT = 13
)(
    input wire clk,
    input wire rst,

    input wire [7:0] collision_sound,

    output wire pwm
);
    wire sample_en;
    wire frame_start;

    wire signed [23:0] x;
    wire signed [31:0] mix;
    wire signed [31:0] mix_limited;

    wire busy;
    wire sample_valid;

    // only accept sample when bank is ready
    assign frame_start = sample_en && !busy;

    // audio sample timing
    sample_enable #(
        .DIVISOR(521)
    ) timing (
        .clk(clk),
        .rst(rst),
        .sample_en(sample_en)
    );

    collision_input excitation (
        .clk(clk),
        .rst(rst),
        .sample_en(frame_start),
        .collision_sound(collision_sound),
        .x(x)
    );

    // time multiplexed
    resonator_bank #(
        .NUM_MODES(NUM_MODES),
        .MEM_FILE(MEM_FILE)
    ) bank (
        .clk(clk),
        .rst(rst),
        .sample_en(frame_start),
        .x(x),
        .mix(mix),
        .sample_valid(sample_valid),
        .busy(busy)
    );

    audio_limiter #(
        .THRESHOLD(120 << OUTPUT_SHIFT)
    ) limiter (
        .clk(clk),
        .rst(rst),
        .sample(mix),
        .sample_valid(sample_valid),
        .limited(mix_limited),
        .limited_valid()
    );

    // PWM conversion
    pwm_audio #(
        .OUTPUT_SHIFT(OUTPUT_SHIFT)
    ) audio_out (
        .clk(clk),
        .rst(rst),
        .sample(mix_limited),
        .pwm(pwm)
    );

endmodule