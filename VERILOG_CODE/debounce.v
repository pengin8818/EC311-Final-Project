`timescale 1ns / 1ps

// =============================================================================
// debounce: cleans up a push button
// -----------------------------------------------------------------------------
// A real button bounces between 0 and 1 for a few milliseconds when pressed or released.
// This passes the button through two flip flops (so it is synchronized to the clock),
// then only accepts a new value once it has stayed the same for 10 ms (250000 clocks at 25 MHz).
// =============================================================================
module debounce (
    input  wire clock,          //25 MHz
    input  wire button,         //raw button from the board
    output reg  held    = 0,    //cleaned up button: 1 while held
    output reg  pressed = 0     //1 clock pulse when it gets pressed
);
    localparam STABLE_CLOCKS = 18'd250000;  //10 ms at 25 MHz

    reg [1:0]  button_sync  = 0;   //two flip flops to synchronize the button to the clock
    reg [17:0] stable_count = 0;   //how long the button has been different from held

    always @(posedge clock) begin
        button_sync <= {button_sync[0], button};
        pressed     <= 1'b0;
        if (button_sync[1] == held) begin            //same as before, nothing to do
            stable_count <= 0;
        end else if (stable_count == STABLE_CLOCKS) begin //different for 10 ms straight: accept it
            held         <= button_sync[1];
            stable_count <= 0;
            if (button_sync[1]) pressed <= 1'b1;
        end else begin
            stable_count <= stable_count + 1;
        end
    end
endmodule
