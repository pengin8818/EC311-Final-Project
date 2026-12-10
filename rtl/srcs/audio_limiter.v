// =============================================================================
// audio_limiter: peak limiter between resonator_bank and pwm_audio
// -----------------------------------------------------------------------------
// Keeps the output inside the PWM range to avoid clipping and leaves quieter
// sound untouched. For each sample:
//   envelope = max(|mix|, envelope - envelope / 2^RELEASE_SHIFT)   (instant attack, ~43 ms release)
//   envelope > THRESHOLD:  output = mix * THRESHOLD / envelope      (so |output| <= THRESHOLD)
//   otherwise:             output = mix
// The gain THRESHOLD / envelope comes from seq_div (35 clocks; one sample is 521 clocks), as a
// Q.14 number so THRESHOLD * 2^14 fits seq_div's 34 bits (THRESHOLD must stay below 2^20).
// =============================================================================
module audio_limiter #(
    parameter THRESHOLD     = 120 << 13,  // largest output: 120 of pwm_audio's 128 steps (20 fraction bits)
    parameter RELEASE_SHIFT = 11          // envelope falls by 1/2048 per sample (~43 ms)
)(
    input  wire               clk,
    input  wire               rst,
    input  wire signed [31:0] sample,             // resonator_bank mix
    input  wire               sample_valid,       // 1 clock pulse: sample is new
    output reg  signed [31:0] limited = 0,        // to pwm_audio
    output reg                limited_valid = 0   // 1 clock pulse: limited is new
);
    localparam [33:0] GAIN_NUMERATOR = THRESHOLD * 34'd16384;   // THRESHOLD in Q.14

    reg        [31:0] envelope      = 0;
    reg signed [31:0] held          = 0;      // the sample waiting for its gain
    reg        [33:0] divisor       = 0;
    reg               dividing      = 0;
    reg               divider_start = 0;

    wire [31:0] sample_size   = sample[31] ? -sample : sample;
    wire [31:0] decayed       = envelope - (envelope >> RELEASE_SHIFT);
    wire [31:0] next_envelope = (sample_size > decayed) ? sample_size : decayed;

    wire        [33:0] gain;                  // THRESHOLD * 2^14 / envelope: below 2^14 (= 1.0)
    wire               divider_busy;
    wire signed [47:0] scaled      = held * $signed({1'b0, gain[15:0]});
    wire signed [47:0] scaled_down = scaled >>> 14;   // |scaled_down| <= THRESHOLD, fits in 32 bits

    seq_div gain_divider (
        .clock(clk), .start(divider_start),
        .numerator(GAIN_NUMERATOR), .denominator(divisor),
        .quotient(gain), .busy(divider_busy)
    );

    always @(posedge clk) begin
        divider_start <= 1'b0;
        limited_valid <= 1'b0;
        if (rst) begin
            envelope <= 0;
            limited  <= 0;
            held     <= 0;
            divisor  <= 0;
            dividing <= 1'b0;
        end else if (sample_valid) begin
            envelope <= next_envelope;
            if (next_envelope > THRESHOLD) begin   // too loud: work out the gain first
                held          <= sample;
                divisor       <= {2'b00, next_envelope};
                divider_start <= 1'b1;
                dividing      <= 1'b1;
            end else begin                         // quiet enough: pass it straight through
                limited       <= sample;
                limited_valid <= 1'b1;
            end
        end else if (dividing && !divider_start && !divider_busy) begin   // gain ready
            limited       <= scaled_down[31:0];
            limited_valid <= 1'b1;
            dividing      <= 1'b0;
        end
    end
endmodule