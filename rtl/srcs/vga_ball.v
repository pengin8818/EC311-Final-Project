`timescale 1ns / 1ps

// =============================================================================
// vga_ball: 640x480 VGA output, 60 Hz
// -----------------------------------------------------------------------------
// Counts through every pixel of the frame (800 per row including blanking, 525 rows)
// and makes the sync pulses. Each row's pixels come in on row_pixels (3 bits per pixel,
// {red, green, blue}): at the end of every row it asks for the next one with
// row_read_enable / row_read_address. The cursor is drawn as one orange pixel.
//   horizontal: 640 visible, 16 front porch, 96 sync, 48 back porch = 800
//   vertical:   480 visible, 10 front porch,  2 sync, 33 back porch = 525
// =============================================================================
module vga_ball (
    input  wire pixel_clock,             //25 MHz
    input  wire reset_active_low,
    input  wire [1919:0] row_pixels,     //pixels for the row being shown, 3 bits each {red, green, blue}
    input  wire row_has_cursor,          //the cursor is on this row
    input  wire [9:0] row_cursor_column, //and this is its column
    output wire row_read_enable,         //1 at the end of a row: load the next row
    output wire [8:0] row_read_address,  //which row to load next
    output reg  visible_area_done = 1'b0, //1 clock pulse when the last visible row is done (blanking starts)
    output reg [3:0] VGA_R,
    output reg [3:0] VGA_G,
    output reg [3:0] VGA_B,
    output reg VGA_HS,                   //horizontal sync
    output reg VGA_VS                    //vertical sync
);
    localparam HORIZONTAL_PIXELS = 640;
    localparam VERTICAL_PIXELS   = 480;
    reg can_have_pixels = 1'b0;          //1 while the current row is a visible row
    reg [9:0] current_vertical = 10'b0;  //row counter, 0-524
    reg [9:0] current_horizontal = 10'b0; //pixel counter, 0-799

    //load the next row at the end of each row: row 0 at the end of the frame, otherwise the row after this one
    assign row_read_enable  = reset_active_low && (current_horizontal >= 799) && (current_vertical == 524 || current_vertical < 479);
    assign row_read_address = (current_vertical == 524) ? 9'd0 : current_vertical[8:0] + 9'd1;

    always @(posedge pixel_clock) begin
        visible_area_done <= 1'b0;
        if (reset_active_low == 0) begin
            VGA_HS <= 1'b1;
            VGA_VS <= 1'b1;
            VGA_R  <= 4'h0;
            VGA_G  <= 4'h0;
            VGA_B  <= 4'h0;
        end else begin
            //begin vertical
            if (current_vertical < 480) begin //pixels
                VGA_VS <= 1'b1;
                can_have_pixels <= 1'b1;
            end else if (current_vertical >= 480 & current_vertical < 490) begin //front porch
                VGA_VS <= 1'b1;
                can_have_pixels <= 1'b0;
            end else if (current_vertical >= 490 & current_vertical < 492) begin //vs_sync
                VGA_VS <= 1'b0;
                can_have_pixels <= 1'b0;
            end else if (current_vertical >= 492 & current_vertical < 525) begin //back porch
                VGA_VS <= 1'b1;
                can_have_pixels <= 1'b0;
            end else begin //reset
                //the horizontal will reset
            end
            //end vertical
            //begin horizontal
            if (current_horizontal < 640) begin //pixels
                current_horizontal <= current_horizontal + 1;
                VGA_HS <= 1'b1;

                if (can_have_pixels == 1'b1) begin //check if the vertical position allows for pixels to be drawn
                    if (row_has_cursor && current_horizontal == row_cursor_column) begin //CURSOR: ORANGE
                        VGA_R <= 4'hF;
                        VGA_G <= 4'h7;
                        VGA_B <= 4'h0;
                    end else begin //EACH COLOR BIT TURNS ITS CHANNEL ALL THE WAY ON OR OFF
                        VGA_R <= {4{row_pixels[3*current_horizontal + 2]}};
                        VGA_G <= {4{row_pixels[3*current_horizontal + 1]}};
                        VGA_B <= {4{row_pixels[3*current_horizontal]}};
                    end
                end else begin
                    VGA_R <= 1'b0;
                    VGA_G <= 1'b0;
                    VGA_B <= 1'b0;
                end
            end else if (current_horizontal >= 640 & current_horizontal < 656) begin //front porch
                current_horizontal <= current_horizontal + 1;
                VGA_HS <= 1'b1;
                VGA_R <= 1'b0;
                VGA_G <= 1'b0;
                VGA_B <= 1'b0;
            end else if (current_horizontal >= 656 & current_horizontal < 752) begin //HSYNC TIME
                current_horizontal <= current_horizontal + 1;
                VGA_HS <= 1'b0;
                VGA_R <= 1'b0;
                VGA_G <= 1'b0;
                VGA_B <= 1'b0;
            end else if (current_horizontal >= 752 & current_horizontal < 799) begin //BACK PORCH
                current_horizontal <= current_horizontal + 1;
                VGA_HS <= 1'b1;
                VGA_R <= 1'b0;
                VGA_G <= 1'b0;
                VGA_B <= 1'b0;
            end else begin //If current is 799, which is the end, needs to reset
                current_horizontal <= 10'b0;
                VGA_HS <= 1'b1;
                VGA_R <= 1'b0;
                VGA_G <= 1'b0;
                VGA_B <= 1'b0;
                if (current_vertical == 524) begin //need to do this one cycle before because it has a delay of one cycle
                    current_vertical <= 10'b0;
                end else begin
                    current_vertical <= current_vertical + 1;
                end
                if (current_vertical == 479) begin //last visible row done, blanking starts now
                    visible_area_done <= 1'b1;
                end
            end
        end
    end
endmodule
