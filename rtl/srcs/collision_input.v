module collision_input (
    input wire clk,
    input wire rst,
    input wire sample_en,

    input wire [7:0] collision_sound,

    output wire signed [23:0] x
);

    // pending excitation
    reg [7:0] pending;

    // extra bit for overflow
    wire [8:0] total;
    wire [7:0] limited;

    assign total =
        {1'b0, pending} +
        {1'b0, collision_sound};

    // saturating accumulator
    assign limited =
        total[8] ? 8'hFF : total[7:0];

    always @(posedge clk) begin
        if (rst)
            pending <= 0;
        else if (sample_en)
            pending <= 0;
        else
            pending <= limited;
    end

    // convert unsigned 8-bit fractional input
    // to signed 24-bit, 20 fractional bits
    assign x = $signed({
        4'b0000,
        limited,
        12'b0
    });

endmodule