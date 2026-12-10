module pwm_audio #(
    parameter OUTPUT_SHIFT = 13
)(  input wire clk,
    input wire rst,

    input wire signed [31:0] sample,

    output wire pwm
);
    reg [7:0] counter;
    reg [7:0] duty;
    reg [7:0] duty_next;

    wire signed [31:0] scaled;

    // scale frac bits to PWM amplitude
    assign scaled = (sample + (32'sd1 <<< (OUTPUT_SHIFT - 1))) >>> OUTPUT_SHIFT;

    // saturate & convert signed to unsigned
    always @(*) begin
        if (scaled > 32'sd127)
            duty_next = 8'd255;
        else if (scaled < -32'sd128)
            duty_next = 8'd0;
        else
            duty_next = scaled[7:0] ^ 8'h80;
    end

    always @(posedge clk) begin
        if (rst) begin
            counter <= 0;
            duty <= 8'd128;
        end
        else begin
            counter <= counter + 1'b1;

            // update at PWM period boundary
            if (counter == 8'hFF)
                duty <= duty_next;
        end
    end

    assign pwm = (counter < duty);

endmodule