`timescale 1ns / 1ps

// =============================================================================
// seq_sqrt: slow square root, one result bit per clock (16 clocks)
// -----------------------------------------------------------------------------
// Works like long division: each clock brings down the next two bits of the input
// and decides whether the next bit of the root is a 1 or a 0.
// Only used when an edge gets added (to find the edge length), so being slow doesnt matter.
// root = floor(sqrt(radicand))
// =============================================================================
module seq_sqrt (
    input  wire        clock,
    input  wire        start,           //1 clock pulse: start
    input  wire [31:0] radicand,        //number to take the square root of
    output reg  [15:0] root = 0,        //the answer, valid once busy goes back to 0
    output reg         busy = 0         //1 while working
);
    reg [31:0] radicand_bits_left = 0;  //input, shifted left two bits at a time as they get used
    reg [17:0] remainder          = 0;
    reg [4:0]  bits_left          = 0;  //root bits still to work out
    wire [17:0] remainder_with_next_bits = {remainder[15:0], radicand_bits_left[31:30]}; //bring down the next two bits
    wire [17:0] trial                    = {root, 2'b01};                                 //4 * root + 1

    always @(posedge clock) begin
        if (start && !busy) begin
            busy               <= 1'b1;
            radicand_bits_left <= radicand;
            remainder          <= 0;
            root               <= 0;
            bits_left          <= 16;
        end else if (busy) begin
            if (remainder_with_next_bits >= trial) begin   //next root bit is 1
                remainder <= remainder_with_next_bits - trial;
                root      <= {root[14:0], 1'b1};
            end else begin                                 //next root bit is 0
                remainder <= remainder_with_next_bits;
                root      <= {root[14:0], 1'b0};
            end
            radicand_bits_left <= {radicand_bits_left[29:0], 2'b00};
            bits_left          <= bits_left - 1;
            if (bits_left == 1) busy <= 1'b0;              //that was the last bit
        end
    end
endmodule
