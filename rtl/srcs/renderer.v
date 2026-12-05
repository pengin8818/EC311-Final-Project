`timescale 1ns / 1ps

// =============================================================================
// renderer: draws the screen one row at a time (no frame buffer, no handshake with the physics)
// -----------------------------------------------------------------------------
// While vga_ball shows a row, this builds the NEXT row in next_row_pixels, one item per clock:
//   items 0-255     particles (radius 8 circles in their own color), read straight from the engine
//   items 256-319   edges (white)
// Each item gives a span (leftmost to rightmost pixel it covers on this row), and the span is
// painted into next_row_pixels in the item's color (later items paint over earlier ones).
// When vga_ball loads its next row, next_row_pixels becomes row_pixels.
// 320 clocks fits easily in the 800 clock row.
// The cursor is a single orange pixel. 3 bit color cant make orange, so it is passed to vga_ball
// separately as a column number (row_has_cursor / row_cursor_column).
// Pixel format: 3 bits per pixel, {red, green, blue}. 000 = black.
// =============================================================================
module renderer (
    input  wire          clock,                //25 MHz
    input  wire          reset_active_low,
    input  wire          vga_loading_row,      //vga_ball is loading its next row (its row_read_enable)
    input  wire [8:0]    vga_row_number,       //which row vga_ball is loading (its row_read_address)
    output reg  [1919:0] row_pixels = 0,       //row vga_ball is showing, 3 bits per pixel (pixel n is bits 3n+2 .. 3n)
    output reg           row_has_cursor = 0,   //the cursor is on the row vga_ball is showing
    output reg  [9:0]    row_cursor_column = 0, //and this is its column
    //particles from the physics engine
    output wire [7:0]    particle_index,       //which particle to read
    input  wire [94:0]   particle_data,        //that particle
    //edges from the physics engine
    input  wire [6:0]    edge_count,           //edges 0 to edge_count-1 are active
    output wire [5:0]    edge_index,           //which edge to read
    input  wire [67:0]   edge_data,            //{A, B, P, Q, x step per row}
    //cursor
    input  wire [9:0]    cursor_x,
    input  wire [8:0]    cursor_y
);
    localparam FRACTION_BITS = 10;             //fraction bits in particle positions (1 pixel = 1024)

    reg          building_row    = 1'b0;       //1 while going through the items for the next row
    reg [8:0]    item_index      = 0;          //which item is being checked this clock (see the list above)
    reg [8:0]    row_being_built = 0;          //row number being built in next_row_pixels
    reg [1919:0] next_row_pixels = 0;
    integer      pixel;

    assign particle_index = item_index[7:0];
    assign edge_index     = item_index[5:0];   //items 256-319 -> edges 0-63

    wire signed [11:0] row_y = {3'b0, row_being_built};

    // ---------------- particle (radius 8 circle) ----------------
    wire        particle_active  = particle_data[94];
    wire [19:0] particle_x_whole = particle_data[93:74] >> FRACTION_BITS;   //drop the fraction to get the pixel
    wire [19:0] particle_y_whole = particle_data[73:54] >> FRACTION_BITS;
    wire [2:0]  particle_color   = particle_data[2:0];
    wire signed [11:0] particle_x       = {1'b0, particle_x_whole[10:0]};
    wire signed [11:0] rows_from_center = row_y - $signed({1'b0, particle_y_whole[10:0]});
    //half the circle width on this row, from x^2 + y^2 < 72. widths top to bottom: 5 9 11 13 15 15 17 17 17 17 17 15 15 13 11 9 5
    wire        [3:0]  rows_from_center_size = (rows_from_center < 0) ? -rows_from_center : rows_from_center;
    wire signed [11:0] circle_half_width = (rows_from_center_size <= 2) ? 12'sd8 :
                                           (rows_from_center_size <= 4) ? 12'sd7 :
                                           (rows_from_center_size == 5) ? 12'sd6 :
                                           (rows_from_center_size == 6) ? 12'sd5 :
                                           (rows_from_center_size == 7) ? 12'sd4 : 12'sd2;
    wire               particle_on_row = particle_active && (rows_from_center >= -8) && (rows_from_center <= 8);
    wire signed [11:0] particle_left   = particle_x - circle_half_width;
    wire signed [11:0] particle_right  = particle_x + circle_half_width;

    // ---------------- edge ----------------
    wire        [9:0]  edge_start_x        = edge_data[67:58];   //A
    wire        [8:0]  edge_start_y        = edge_data[57:49];   //B
    wire signed [10:0] edge_delta_x        = edge_data[48:38];   //P
    wire signed [10:0] edge_delta_y        = edge_data[37:27];   //Q
    wire signed [26:0] edge_x_step_per_row = edge_data[26:0];    //P / Q, 16 fraction bits
    wire signed [11:0] edge_end_x = $signed({2'b0, edge_start_x}) + edge_delta_x;   //A + P
    wire signed [11:0] edge_end_y = $signed({3'b0, edge_start_y}) + edge_delta_y;   //B + Q
    wire signed [11:0] edge_x_min = (edge_delta_x < 0) ? edge_end_x : $signed({2'b0, edge_start_x});
    wire signed [11:0] edge_x_max = (edge_delta_x < 0) ? $signed({2'b0, edge_start_x}) : edge_end_x;
    wire signed [11:0] edge_y_min = (edge_delta_y < 0) ? edge_end_y : $signed({3'b0, edge_start_y});
    wire signed [11:0] edge_y_max = (edge_delta_y < 0) ? $signed({3'b0, edge_start_y}) : edge_end_y;
    //where the edge crosses the top and bottom of this row: A + (row_y - B -+ 0.5) * P/Q (16 fraction bits)
    wire signed [43:0] crossing_top_x    = ($signed({1'b0, edge_start_x}) <<< 16)
                                         + (row_y - $signed({3'b0, edge_start_y})) * edge_x_step_per_row
                                         - (edge_x_step_per_row >>> 1);
    wire signed [43:0] crossing_bottom_x = crossing_top_x + edge_x_step_per_row;
    wire signed [27:0] crossing_top_pixel    = crossing_top_x >>> 16;      //drop the fraction
    wire signed [27:0] crossing_bottom_pixel = crossing_bottom_x >>> 16;
    wire signed [27:0] crossing_left  = (crossing_top_pixel < crossing_bottom_pixel) ? crossing_top_pixel    : crossing_bottom_pixel;
    wire signed [27:0] crossing_right = (crossing_top_pixel < crossing_bottom_pixel) ? crossing_bottom_pixel : crossing_top_pixel;
    wire               edge_is_horizontal = (edge_delta_y == 0);
    wire               edge_on_row = edge_is_horizontal ? (row_y == edge_y_min) : (row_y >= edge_y_min && row_y <= edge_y_max);
    wire signed [11:0] edge_left   = (edge_is_horizontal || crossing_left  < edge_x_min) ? edge_x_min : crossing_left[11:0];  //stay between the ends
    wire signed [11:0] edge_right  = (edge_is_horizontal || crossing_right > edge_x_max) ? edge_x_max : crossing_right[11:0];

    // ---------------- pick whichever item is being checked this clock ----------------
    wire checking_particle = (item_index < 256);
    wire checking_edge     = (item_index >= 256) && (item_index < 256 + edge_count);
    wire item_on_row = checking_particle ? particle_on_row : checking_edge ? edge_on_row : 1'b0;
    wire signed [11:0] span_left  = checking_particle ? particle_left  : edge_left;
    wire signed [11:0] span_right = checking_particle ? particle_right : edge_right;
    wire [2:0]         item_color = checking_particle ? particle_color : 3'b111;   //edges are white

    always @(posedge clock) begin
        if (reset_active_low == 0) begin
            building_row <= 1'b0;
        end else if (vga_loading_row) begin //hand the finished row to vga_ball, start building the one after it
            row_pixels        <= next_row_pixels;
            row_has_cursor    <= (cursor_y == row_being_built);
            row_cursor_column <= cursor_x;
            next_row_pixels   <= 0;
            row_being_built   <= (vga_row_number == 479) ? 9'd0 : vga_row_number + 9'd1; //after the last row, get row 0 ready
            item_index        <= 0;
            building_row      <= 1'b1;
        end else if (building_row) begin
            for (pixel = 0; pixel < 640; pixel = pixel + 1)   //paint the span in the item's color
                if (item_on_row && pixel >= span_left && pixel <= span_right)
                    next_row_pixels[3*pixel +: 3] <= item_color;
            item_index <= item_index + 1;
            if (item_index == 319) building_row <= 1'b0; //that was the last item
        end
    end
endmodule
