`timescale 1ns / 1ps

// =============================================================================
// top: connects everything to the board pins
// -----------------------------------------------------------------------------
// The VGA side and the physics side run independently. The only things they share are
// the physics engine's read ports (particles and edges).
//   vga_ball          drives the monitor, asks for one row of pixels per row
//   renderer          builds each row just before vga_ball needs it, reading from the engine
//   collision_engine  4 substeps per frame: particle collisions, gravity, edge bounces, movement, screen edges
//   physics timer     starts the engine 60 times a second
//   controls          buttons and switches
// Controls (from the spec):
//   up/down/left/right buttons: move the cursor (one orange pixel)
//   center button: first press stores the edge start, second press adds an edge to the cursor.
//                  if the cursor didnt move between the presses, the last edge is removed instead (undo)
//   switch 0 up: spawn a particle at the cursor every 0.1 seconds (256 max)
//   switch 1 up: reset. removes every particle and edge, and nothing can be added until it is back down
// =============================================================================
module top (
    input  wire clock_100mhz,         //board clock
    input  wire reset_active_low,     //CPU RESET button (restarts the VGA timing)
    input  wire button_center,        //place an edge start / end, or undo
    input  wire button_up,            //up/down/left/right: move the cursor
    input  wire button_down,
    input  wire button_left,
    input  wire button_right,
    input  wire switch_spawn,         //switch 0: up = spawn particles at the cursor
    input  wire switch_reset,         //switch 1: up = reset everything
    output wire [3:0] VGA_R,
    output wire [3:0] VGA_G,
    output wire [3:0] VGA_B,
    output wire VGA_HS,               //horizontal sync
    output wire VGA_VS,                //vertical sync
    // audio
    output wire AUD_PWM,
    output wire AUD_SD
);
    localparam signed [19:0] GRAVITY = 20'sd8;   //added to vy every substep: ~450 pixels/s^2 at 4 substeps, 60 fps
    localparam PHYSICS_PERIOD = 416667;          //25 MHz / 60 = clocks between physics frames
    localparam SPAWN_PERIOD   = 2500000;         //25 MHz * 0.1 s = clocks between spawns

    // ---------------- 100 MHz -> 25 MHz ----------------
    localparam clock_divider_constant = 2;  //toggle every 2 clocks, so one 25 MHz cycle every 4 clocks
    reg clock_25mhz = 1'b0;
    reg [1:0] clock_divider_counter = 2'b0;
    always @(posedge clock_100mhz) begin
        if (clock_divider_counter == clock_divider_constant - 1) begin
            clock_25mhz <= ~clock_25mhz;
            clock_divider_counter <= 2'b0;
        end else begin
            clock_divider_counter <= clock_divider_counter + 1;
        end
    end

    // ---------------- buttons and switches ----------------
    wire center_pressed, up_held, down_held, left_held, right_held;
    debounce debounce_center (.clock(clock_25mhz), .button(button_center), .held(),          .pressed(center_pressed));
    debounce debounce_up     (.clock(clock_25mhz), .button(button_up),     .held(up_held),    .pressed());
    debounce debounce_down   (.clock(clock_25mhz), .button(button_down),   .held(down_held),  .pressed());
    debounce debounce_left   (.clock(clock_25mhz), .button(button_left),   .held(left_held),  .pressed());
    debounce debounce_right  (.clock(clock_25mhz), .button(button_right),  .held(right_held), .pressed());

    reg [1:0] spawn_switch_sync = 0;   //two flip flops to synchronize each switch to the clock
    reg [1:0] reset_switch_sync = 0;
    always @(posedge clock_25mhz) begin
        spawn_switch_sync <= {spawn_switch_sync[0], switch_spawn};
        reset_switch_sync <= {reset_switch_sync[0], switch_reset};
    end
    wire spawning_on = spawn_switch_sync[1];
    wire reset_on    = reset_switch_sync[1];

    // ---------------- cursor ----------------
    //1 pixel per step (250 steps a second), 4 pixels per step after holding for half a second
    localparam CURSOR_STEP_PERIOD = 100000;    //clocks per step
    localparam CURSOR_FAST_AFTER  = 12500000;  //clocks held before going fast
    reg [9:0]  cursor_x = 320;
    reg [8:0]  cursor_y = 240;
    reg [16:0] cursor_step_count    = 0;   //counts to the next step
    reg [23:0] direction_hold_count = 0;   //how long a direction has been held
    wire       any_direction_held = up_held || down_held || left_held || right_held;
    wire [2:0] cursor_step_size   = (direction_hold_count >= CURSOR_FAST_AFTER) ? 3'd4 : 3'd1;
    always @(posedge clock_25mhz) begin
        if (!any_direction_held) begin
            cursor_step_count    <= 0;
            direction_hold_count <= 0;
        end else begin
            if (direction_hold_count < CURSOR_FAST_AFTER) direction_hold_count <= direction_hold_count + 1;
            cursor_step_count <= (cursor_step_count == CURSOR_STEP_PERIOD - 1) ? 17'd0 : cursor_step_count + 1;
            if (cursor_step_count == 0) begin //move right away on a press, then every CURSOR_STEP_PERIOD
                if (left_held)  cursor_x <= (cursor_x < cursor_step_size)       ? 10'd0   : cursor_x - cursor_step_size;
                if (right_held) cursor_x <= (cursor_x > 639 - cursor_step_size) ? 10'd639 : cursor_x + cursor_step_size;
                if (up_held)    cursor_y <= (cursor_y < cursor_step_size)       ? 9'd0    : cursor_y - cursor_step_size;
                if (down_held)  cursor_y <= (cursor_y > 479 - cursor_step_size) ? 9'd479  : cursor_y + cursor_step_size;
            end
        end
    end

    // ---------------- center button: edges ----------------
    reg       edge_start_stored = 1'b0;   //first press done, waiting for the second
    reg [9:0] stored_x = 0;
    reg [8:0] stored_y = 0;
    reg       add_edge  = 1'b0;
    reg       undo_edge = 1'b0;
    always @(posedge clock_25mhz) begin
        add_edge  <= 1'b0;
        undo_edge <= 1'b0;
        if (reset_on) begin                       //no edges during a reset
            edge_start_stored <= 1'b0;
        end else if (center_pressed) begin
            if (!edge_start_stored) begin         //first press: remember where the edge starts
                stored_x          <= cursor_x;
                stored_y          <= cursor_y;
                edge_start_stored <= 1'b1;
            end else begin                        //second press
                if (cursor_x == stored_x && cursor_y == stored_y) undo_edge <= 1'b1; //didnt move: remove the last edge
                else                                              add_edge  <= 1'b1; //moved: add the edge
                edge_start_stored <= 1'b0;
            end
        end
    end

    // ---------------- switch 0: spawn a particle at the cursor every 0.1 s ----------------
    reg [21:0] spawn_timer_count = 0;
    reg        spawn_particle    = 1'b0;
    always @(posedge clock_25mhz) begin
        spawn_particle <= 1'b0;
        if (spawning_on && !reset_on) begin
            spawn_timer_count <= (spawn_timer_count == SPAWN_PERIOD - 1) ? 22'd0 : spawn_timer_count + 1;
            if (spawn_timer_count == 0) spawn_particle <= 1'b1;   //right away when the switch goes up, then every 0.1 s
        end else begin
            spawn_timer_count <= 0;
        end
    end

    // ---------------- vga side ----------------
    wire          vga_row_read_enable;
    wire [8:0]    vga_row_read_address;
    wire [1919:0] vga_row_pixels;
    wire          vga_row_has_cursor;
    wire [9:0]    vga_row_cursor_column;
    wire [7:0]    particle_read_index;
    wire [94:0]   particle_read_data;
    wire [6:0]    edge_count;
    wire [5:0]    edge_read_index;
    wire [67:0]   edge_read_data;

    vga_ball vga_output (
        .pixel_clock(clock_25mhz), .reset_active_low(reset_active_low),
        .row_pixels(vga_row_pixels), .row_has_cursor(vga_row_has_cursor), .row_cursor_column(vga_row_cursor_column),
        .row_read_enable(vga_row_read_enable), .row_read_address(vga_row_read_address),
        .visible_area_done(),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B), .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

    renderer row_renderer (
        .clock(clock_25mhz), .reset_active_low(reset_active_low),
        .vga_loading_row(vga_row_read_enable), .vga_row_number(vga_row_read_address),
        .row_pixels(vga_row_pixels), .row_has_cursor(vga_row_has_cursor), .row_cursor_column(vga_row_cursor_column),
        .particle_index(particle_read_index), .particle_data(particle_read_data),
        .edge_count(edge_count), .edge_index(edge_read_index), .edge_data(edge_read_data),
        .cursor_x(cursor_x), .cursor_y(cursor_y)
    );

    // ---------------- physics side ----------------
    reg  [18:0] physics_timer_count = 0;
    reg         physics_start       = 1'b0;
    wire        physics_busy, physics_done;
    wire [7:0]  collision_sound;   //bounce pulse for the audio side

    always @(posedge clock_25mhz) begin //start the physics 60 times a second
        physics_start <= 1'b0;
        if (reset_active_low == 0) begin
            physics_timer_count <= 0;
        end else if (physics_timer_count == PHYSICS_PERIOD - 1) begin
            physics_timer_count <= 0;
            physics_start       <= 1'b1;   //ignored if the engine is somehow still busy
        end else begin
            physics_timer_count <= physics_timer_count + 1;
        end
    end

    collision_engine physics (
        .clock(clock_25mhz), .start_frame(physics_start),
        .spawn_particle(spawn_particle), .spawn_x(cursor_x), .spawn_y(cursor_y),
        .reset_everything(reset_on),
        .gravity_x(20'sd0),       //accelerometer x goes here later
        .gravity_y(GRAVITY),      //accelerometer y goes here later
        .busy(physics_busy),
        .particle_read_index(particle_read_index), .particle_read_data(particle_read_data),
        .add_edge(add_edge), .undo_edge(undo_edge),
        .new_edge_start_x(stored_x), .new_edge_start_y(stored_y),
        .new_edge_end_x(cursor_x),   .new_edge_end_y(cursor_y),
        .edge_count(edge_count), .edge_read_index(edge_read_index), .edge_read_data(edge_read_data),
        .collision_sound(collision_sound), .frame_done(physics_done)
    );
    
    // ---------------- audio side ----------------
    wire pwm;

    // synchronize reset into 25 MHz domain
    reg [1:0] audio_reset_sync = 2'b11;
    
    always @(posedge clock_25mhz) begin
        audio_reset_sync <= {
            audio_reset_sync[0],
            !reset_active_low
        };
    end
    
    wire audio_reset = audio_reset_sync[1] || reset_on;
    
    audio_engine #(
        .NUM_MODES(5),
        .MEM_FILE("modal_coeffs.mem"),
        .OUTPUT_SHIFT(13)
    ) audio (
        .clk(clock_25mhz),
        .rst(audio_reset),
        .collision_sound(collision_sound),
        .pwm(pwm)
    );
    
    // open-drain physical audio output
    assign AUD_PWM = pwm ? 1'bz : 1'b0;
    
    // enable onboard audio amplifier
    assign AUD_SD = !audio_reset;
endmodule
