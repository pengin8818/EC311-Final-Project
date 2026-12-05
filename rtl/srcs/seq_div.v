`timescale 1ns / 1ps

// =============================================================================
// seq_div: slow divider, numerator / denominator, one quotient bit per clock (34 clocks)
// -----------------------------------------------------------------------------
// Long division the way you do it on paper: bring down the next bit of the numerator,
// and if the remainder is now at least the denominator, subtract it and write a 1.
// Only used when a line obstacle gets added, so being slow doesnt matter.
// If the denominator is 0 the answer is all 1s (dont use it then).
// =============================================================================
module seq_div (
    input  wire        clock,
    input  wire        start,          //1 clock pulse: start dividing
    input  wire [33:0] numerator,
    input  wire [33:0] denominator,
    output reg  [33:0] quotient = 0,   //the answer, valid once busy goes back to 0
    output reg         busy     = 0    //1 while dividing
);
    localparam WIDTH = 34;
    reg [WIDTH-1:0] remainder            = 0;
    reg [WIDTH-1:0] numerator_bits_left  = 0;   //numerator, shifted left as its bits get used
    reg [WIDTH-1:0] denominator_held     = 0;   //denominator, held while dividing
    reg [5:0]       bits_left            = 0;   //quotient bits still to work out
    wire [WIDTH-1:0] remainder_with_next_bit = {remainder[WIDTH-2:0], numerator_bits_left[WIDTH-1]}; //bring down the next bit

    always @(posedge clock) begin
        if (start && !busy) begin
            busy                <= 1'b1;
            remainder           <= 0;
            quotient            <= 0;
            numerator_bits_left <= numerator;
            denominator_held    <= denominator;
            bits_left           <= WIDTH;
        end else if (busy) begin
            if (remainder_with_next_bit >= denominator_held) begin //it fits: subtract, quotient bit is 1
                remainder <= remainder_with_next_bit - denominator_held;
                quotient  <= {quotient[WIDTH-2:0], 1'b1};
            end else begin                                         //doesnt fit: quotient bit is 0
                remainder <= remainder_with_next_bit;
                quotient  <= {quotient[WIDTH-2:0], 1'b0};
            end
            numerator_bits_left <= {numerator_bits_left[WIDTH-2:0], 1'b0};
            bits_left           <= bits_left - 1;
            if (bits_left == 1) busy <= 1'b0;                      //that was the last bit
        end
    end
endmodule
