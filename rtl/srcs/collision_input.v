module collision_input (
    input wire clk,
    input wire rst,
    input wire sample_en,

    input wire [7:0] collision_sound,

    output wire signed [23:0] x
);

    // pending excitation
    reg [7:0] pending;

    wire [7:0] limited;

    // keep largest hit
    assign limited = (collision_sound > pending) ? collision_sound : pending;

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