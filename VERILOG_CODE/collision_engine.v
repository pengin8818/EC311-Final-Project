`timescale 1ns / 1ps

// =============================================================================
// collision_engine
// -----------------------------------------------------------------------------
// The physics. After a start_frame pulse it runs SUBSTEPS substeps, then goes idle.
// Each substep has two passes:
//   1. collision pass: every pair of particles is checked, one pair per clock.
//      particle_in_question is checked against every particle before it, then the
//      next particle becomes particle_in_question.
//   2. move pass: for every active particle: add gravity to its velocity, check it against
//      every edge (one edge per clock), bounce it off the edge it hit, then move it
//      (position += velocity), bouncing off the screen edges.
// While idle it adds spawned particles, and clears everything while reset_everything is 1.
// The drawing logic reads particles and edges at any time through the read ports.
//
// Number format: positions and velocities are fixed point with 10 fraction bits,
// so 1 pixel = 1024. Velocities are in pixels per substep.
//
// Particle format (95 bits):
//   [94]    active       (1 = in the simulation, 0 = empty slot)
//   [93:74] x            (10.10 unsigned)
//   [73:54] y            (10.10 unsigned)
//   [53:34] vx           (10.10 signed)
//   [33:14] vy           (10.10 signed)
//   [13:3]  restitution  (1.10 unsigned: fraction of the velocity kept on a bounce)
//   [2:0]   color        (red, green, blue)
//
// Particle-particle collision (radius R = 8 pixels). Two particles bounce if they overlap
// and are moving toward each other:
//   (x2-x1)^2 + (y2-y1)^2 <= (2R)^2                  overlapping since squared distance is less than squared radius
//   (vx2-vx1)(x2-x1) + (vy2-vy1)(y2-y1) < 0          moving toward each other
// Equal mass elastic bounce:
//   vx1' = vx1 + [(vx2-vx1)(x2-x1) + (vy2-vy1)(y2-y1)](x2-x1) / (2R)^2 
//   vy1' = vy1 + [(vx2-vx1)(x2-x1) + (vy2-vy1)(y2-y1)](y2-y1) / (2R)^2
//   vx2' = vx2 - [same](x2-x1) / (2R)^2
//   vy2' = vy2 - [same](y2-y1) / (2R)^2
// (2R)^2 = 256 = 2^8, so the divide is a shift by 8 + 20.
// The math only uses as many bits as an overlapping pair can need (they are at most 16 pixels
// apart), which keeps the multipliers small.
//
// Edge collision (from the spec). An edge starts at (A, B) and goes in direction (P, Q).
// The particle moves from (X, Y) along (Vx, Vy) this substep. Cross products:
//   velocity_across  = P*Vy - Q*Vx
//   distance_term    = Q(X-A) + P(B-Y)      = (distance from the edge line) * |edge length|
//   crossing_term    = Vy(X-A) + Vx(B-Y)
// The path crosses the edge between its ends this substep when, if velocity_across < 0:
//   velocity_across < distance_term < 0  and  velocity_across < crossing_term < 0
// (and the same with > when velocity_across > 0). No division needed.
// Two changes for round particles: the particle bounces when its edge touches the line, so
// distance_term is moved by R * |edge length| (contact_term). And a particle already
// touching the line and moving toward it bounces right away.
//
// Reflection off an edge, normal form (fewer multiplies than the matrix form, and it
// reuses velocity_across from the hit test). normal = (-Q, P):
//   v' = v - 2 (v . normal) normal / (P^2 + Q^2)
//   vx' = vx + 2 * velocity_across * Q / (P^2 + Q^2)
//   vy' = vy - 2 * velocity_across * P / (P^2 + Q^2)
// then v' is multiplied by the particle's restitution. 1/(P^2 + Q^2) is worked out once,
// when the edge is added.
//
// Timing at 25 MHz, 4 substeps:
//   one substep = 32640 pairs + 256 row switches + move pass (2 clocks per slot,
//                 +1 per edge and +4 for a bounce for each active particle)
//   worst case (256 particles, 64 edges) = ~50000 clocks per substep, ~200000 per frame
//   the physics timer starts a frame every 416667 clocks, so it always finishes in time
// =============================================================================

module collision_engine (
  input  wire        clock,                   //25 MHz
  input  wire        start_frame,             //1 clock pulse: run all the substeps for one frame
  input  wire        spawn_particle,          //1 clock pulse: add a particle at (spawn_x, spawn_y)
  input  wire [9:0]  spawn_x,                 //pixels (the cursor)
  input  wire [8:0]  spawn_y,
  input  wire        reset_everything,        //while 1: every particle and edge is removed, nothing can be added
  input  wire signed [19:0] gravity_x,        //added to vx every substep. the accelerometer can drive these later
  input  wire signed [19:0] gravity_y,        //added to vy every substep. positive = down
  output wire        busy,                    //1 while running substeps
  input  wire [7:0]  particle_read_index,     //read port for the drawing logic: which particle
  output wire [94:0] particle_read_data,      //that particle
  input  wire        add_edge,                //1 clock pulse: add an edge from start to end (pixels)
  input  wire        undo_edge,               //1 clock pulse: remove the most recently added edge
  input  wire [9:0]  new_edge_start_x,
  input  wire [8:0]  new_edge_start_y,
  input  wire [9:0]  new_edge_end_x,
  input  wire [8:0]  new_edge_end_y,
  output reg  [6:0]  edge_count = 0,          //how many edges are active (0-64). edges 0 to edge_count-1 are active
  input  wire [5:0]  edge_read_index,         //read port for drawing the edges: which edge
  output wire [67:0] edge_read_data,          //that edge: {A, B, P, Q, x step per row}
  output reg  [7:0]  collision_sound = 0,     //hit strength input for audio engine
  output reg         frame_done      = 0      //1 clock pulse when all the substeps are finished
);

  localparam FRACTION_BITS        = 10;     //1 pixel = 1024
  localparam SUBSTEPS             = 4;      //substeps per frame
  localparam LAST_PARTICLE_INDEX  = 255;    //256 particle slots, modifiable here
  localparam MAX_EDGES            = 64;
  localparam RADIUS               = 8;      //particle radius in pixels, a power of 2 for performance increases
  localparam RADIUS_SHIFT         = 3;      //RADIUS = 2^3      (change these with RADIUS,
  localparam DIAMETER_SQUARED_SHIFT = 8;    //(2R)^2 = 256 = 2^8  the radius has to be a power of 2)
  localparam CONTACT_DISTANCE     = (2 * RADIUS) << FRACTION_BITS;  //16 pixels: centers closer than this are overlapping
  localparam DEFAULT_RESTITUTION  = 11'd922;  //0.9: particles keep 90% of their speed on a bounce off an edge or the screen
  localparam SCREEN_WIDTH         = 640;
  localparam SCREEN_HEIGHT        = 480;

  integer index;

  function signed [19:0] saturate_20_bits; //clamp to the 20 bit signed range so a velocity can never wrap around
    input signed [63:0] value;
    saturate_20_bits = (value > 64'sd524287) ? 20'h7FFFF : (value < -64'sd524288) ? 20'h80000 : value[19:0];
  endfunction

  function signed [19:0] apply_restitution; //velocity * restitution (restitution is 1.10, so 1024 = 1.0)
    input signed [19:0] velocity;
    input        [10:0] restitution;
    reg   signed [31:0] product;
    begin
      product           = velocity * $signed({1'b0, restitution});
      apply_restitution = product >>> FRACTION_BITS;
    end
  endfunction
  //---------for figuring out how loud a bounce is (collision_sound) ----------
  localparam HIT_GATE  = 192;
  localparam HIT_SHIFT = 3;

  function [7:0] hit_strength;
    input [25:0] size;
    hit_strength = (size < HIT_GATE) ? 8'd0 : (size >= (256 << HIT_SHIFT)) ? 8'd255 : size[HIT_SHIFT +: 8];
  endfunction

  function [24:0] magnitude;
    input signed [24:0] value;
    magnitude = value[24] ? -value : value;
  endfunction

  // ===========================================================================
  // spawn table: 256 random starting velocities and permanent colors (one per particle slot)
  // ===========================================================================
  reg signed [10:0] spawn_velocity_x_table [0:255];  //-1 .. +1 pixels per substep
  reg signed [10:0] spawn_velocity_y_table [0:255];
  reg        [2:0]  spawn_color_table      [0:255];  //never 000 (black would be invisible)
  reg        [31:0] table_random_number;
  integer           table_step;
  initial begin
    table_random_number = 32'hACE1_2345;
    for (index = 0; index < 256; index = index + 1) begin
      for (table_step = 0; table_step < 32; table_step = table_step + 1)   //step a shift register to get a new random number
        table_random_number = {table_random_number[30:0],
                               table_random_number[31] ^ table_random_number[21] ^ table_random_number[1] ^ table_random_number[0]};
      spawn_velocity_x_table[index] = table_random_number[10:0];
      spawn_velocity_y_table[index] = table_random_number[26:16];
      spawn_color_table[index]      = (table_random_number[31:29] == 3'b000) ? 3'b111 : table_random_number[31:29];
    end
  end

  // ===========================================================================
  // particle memory (distributed ram: one write port, four read ports)
  // ===========================================================================
  (* ram_style = "distributed" *)
  reg [94:0] particle_data [255:0];
  initial for (index = 0; index < 256; index = index + 1) particle_data[index] = 95'b0; //all inactive

  reg [94:0] particle_in_question = 0;    //the particle we are pairing up the other particles with (index = current_particle_index)
  reg [94:0] other_particle       = 0;    //the particle we are pairing with particle_in_question right now (index = other_particle_index)

  //fields of the two particles being compared (x1, y1, vx1, vy1 are particle 1 in the formula above)
  wire               active1 = particle_in_question[94];
  wire        [19:0] x1      = particle_in_question[93:74];
  wire        [19:0] y1      = particle_in_question[73:54];
  wire signed [19:0] vx1     = particle_in_question[53:34];
  wire signed [19:0] vy1     = particle_in_question[33:14];
  wire               active2 = other_particle[94];
  wire        [19:0] x2      = other_particle[93:74];
  wire        [19:0] y2      = other_particle[73:54];
  wire signed [19:0] vx2     = other_particle[53:34];
  wire signed [19:0] vy2     = other_particle[33:14];

  reg [7:0] current_particle_index = 0;   //index of particle_in_question
  reg [7:0] other_particle_index   = 0;   //index of other_particle
  reg       physics_running        = 0;   //1 while doing substeps
  reg       move_pass              = 0;   //0 = collision pass, 1 = move pass
  reg [2:0] substep_number         = 0;
  reg [7:0] move_index             = 0;   //particle being moved in the move pass

  //spawning and clearing
  reg       spawn_waiting   = 0;          //a spawn was requested, add the particle when the engine is idle
  reg [9:0] spawn_waiting_x = 0;          //where to put it
  reg [8:0] spawn_waiting_y = 0;
  reg [8:0] next_empty_slot = 0;          //next free slot (256 = full)
  reg       clearing        = 0;          //clearing every particle slot (one per clock)
  reg [7:0] clear_index     = 0;

  assign busy               = physics_running;
  assign particle_read_data = particle_data[particle_read_index];

  // ===========================================================================
  // edge memory: 64 edges, one write port, two read ports (the engine and the drawing logic)
  // ===========================================================================
  reg        [9:0]  edge_start_x                [0:63];   //A
  reg        [8:0]  edge_start_y                [0:63];   //B
  reg signed [10:0] edge_delta_x                [0:63];   //P = end x - start x
  reg signed [10:0] edge_delta_y                [0:63];   //Q = end y - start y
  reg        [19:0] edge_length_squared         [0:63];   //P^2 + Q^2
  reg        [33:0] edge_inverse_length_squared [0:63];   //2^32 / (P^2 + Q^2)
  reg        [22:0] edge_contact_term           [0:63];   //R * |edge length| * 2^10: distance_term when the particle just touches the line
  reg signed [26:0] edge_x_step_per_row         [0:63];   //P / Q with 16 fraction bits, for drawing
  initial for (index = 0; index < 64; index = index + 1) begin
    edge_start_x[index] = 0; edge_start_y[index] = 0; edge_delta_x[index] = 0; edge_delta_y[index] = 0;
    edge_length_squared[index] = 0; edge_inverse_length_squared[index] = 0; edge_contact_term[index] = 0;
    edge_x_step_per_row[index] = 0;
  end

  assign edge_read_data = {edge_start_x[edge_read_index], edge_start_y[edge_read_index],
                           edge_delta_x[edge_read_index], edge_delta_y[edge_read_index],
                           edge_x_step_per_row[edge_read_index]};

  //---------------- adding, removing and clearing edges ----------------
  reg               adding_edge         = 0;   //busy working out a new edge
  reg               start_dividing_next = 0;   //next clock: start the dividers and the square root
  reg               divider_start       = 0;   //1 clock pulse to the dividers and the square root
  reg               waiting_for_divider = 0;
  reg        [9:0]  pending_start_x = 0;
  reg        [8:0]  pending_start_y = 0;
  reg signed [10:0] pending_delta_x = 0, pending_delta_y = 0;
  reg        [19:0] pending_length_squared = 0;
  reg        [5:0]  edge_clear_index = 0;
  wire signed [10:0] input_delta_x = $signed({1'b0, new_edge_end_x}) - $signed({1'b0, new_edge_start_x});
  wire signed [10:0] input_delta_y = $signed({2'b0, new_edge_end_y}) - $signed({2'b0, new_edge_start_y});
  wire        [10:0] pending_delta_x_size = pending_delta_x[10] ? -pending_delta_x : pending_delta_x; //the divider only does positive numbers
  wire        [10:0] pending_delta_y_size = pending_delta_y[10] ? -pending_delta_y : pending_delta_y;
  wire        [33:0] inverse_length_result, x_step_result;
  wire        [15:0] length_result;           //|edge length| with 6 fraction bits
  wire               inverse_divider_busy, x_step_divider_busy, length_root_busy;

  seq_div inverse_length_divider (    //2^32 / length squared
    .clock(clock), .start(divider_start),
    .numerator(34'h1_0000_0000), .denominator({14'd0, pending_length_squared}),
    .quotient(inverse_length_result), .busy(inverse_divider_busy)
  );
  seq_div x_step_divider (            //|P| * 2^16 / |Q|
    .clock(clock), .start(divider_start),
    .numerator({7'd0, pending_delta_x_size, 16'd0}), .denominator({23'd0, pending_delta_y_size}),
    .quotient(x_step_result), .busy(x_step_divider_busy)
  );
  seq_sqrt length_root (               //sqrt(length squared * 2^12) = length * 2^6
    .clock(clock), .start(divider_start),
    .radicand({pending_length_squared, 12'd0}),
    .root(length_result), .busy(length_root_busy)
  );

  //edge write port: one write per clock (clearing or saving a new edge)
  reg        edge_write_enable;
  reg [5:0]  edge_write_address;
  reg [9:0]  edge_write_start_x;
  reg [8:0]  edge_write_start_y;
  reg [10:0] edge_write_delta_x, edge_write_delta_y;
  reg [19:0] edge_write_length_squared;
  reg [33:0] edge_write_inverse_length_squared;
  reg [22:0] edge_write_contact_term;
  reg [26:0] edge_write_x_step_per_row;
  wire       saving_edge = !reset_everything && adding_edge && !start_dividing_next && !divider_start && waiting_for_divider
                           && !inverse_divider_busy && !x_step_divider_busy && !length_root_busy;
  always @(*) begin
    edge_write_enable                 = 1'b0;
    edge_write_address                = 6'd0;
    edge_write_start_x                = 10'd0;
    edge_write_start_y                = 9'd0;
    edge_write_delta_x                = 11'd0;
    edge_write_delta_y                = 11'd0;
    edge_write_length_squared         = 20'd0;
    edge_write_inverse_length_squared = 34'd0;
    edge_write_contact_term           = 23'd0;
    edge_write_x_step_per_row         = 27'd0;
    if (reset_everything) begin          //reset: set this edge back to all zeros
      edge_write_enable  = 1'b1;
      edge_write_address = edge_clear_index;
    end else if (saving_edge) begin      //all divides done: save the new edge
      edge_write_enable                 = 1'b1;
      edge_write_address                = edge_count[5:0];
      edge_write_start_x                = pending_start_x;
      edge_write_start_y                = pending_start_y;
      edge_write_delta_x                = pending_delta_x;
      edge_write_delta_y                = pending_delta_y;
      edge_write_length_squared         = pending_length_squared;
      edge_write_inverse_length_squared = inverse_length_result;
      edge_write_contact_term           = {3'd0, length_result, 4'd0} << RADIUS_SHIFT; //R * length * 2^10 (length has 6 fraction bits)
      edge_write_x_step_per_row         = (pending_delta_x[10] ^ pending_delta_y[10]) ? -$signed({1'b0, x_step_result[25:0]})
                                                                                      :  $signed({1'b0, x_step_result[25:0]});
    end
  end

  always @(posedge clock) begin
    if (edge_write_enable) begin
      edge_start_x[edge_write_address]                <= edge_write_start_x;
      edge_start_y[edge_write_address]                <= edge_write_start_y;
      edge_delta_x[edge_write_address]                <= edge_write_delta_x;
      edge_delta_y[edge_write_address]                <= edge_write_delta_y;
      edge_length_squared[edge_write_address]         <= edge_write_length_squared;
      edge_inverse_length_squared[edge_write_address] <= edge_write_inverse_length_squared;
      edge_contact_term[edge_write_address]           <= edge_write_contact_term;
      edge_x_step_per_row[edge_write_address]         <= edge_write_x_step_per_row;
    end
  end

  always @(posedge clock) begin
    divider_start <= 1'b0;
    if (reset_everything) begin                //remove every edge, forget an edge being added
      edge_count          <= 0;
      adding_edge         <= 1'b0;
      start_dividing_next <= 1'b0;
      waiting_for_divider <= 1'b0;
      edge_clear_index    <= edge_clear_index + 1;
    end else if (!adding_edge) begin
      if (add_edge && edge_count < MAX_EDGES) begin //save the new edge and work out its delta and length squared
        pending_start_x        <= new_edge_start_x;
        pending_start_y        <= new_edge_start_y;
        pending_delta_x        <= input_delta_x;
        pending_delta_y        <= input_delta_y;
        pending_length_squared <= input_delta_x*input_delta_x + input_delta_y*input_delta_y;
        adding_edge            <= 1'b1;
        start_dividing_next    <= 1'b1;
      end else if (undo_edge && edge_count != 0) begin //undo: the most recent edge becomes inactive
        edge_count <= edge_count - 1;
      end
    end else if (start_dividing_next) begin
      start_dividing_next <= 1'b0;
      if (pending_length_squared == 0) adding_edge   <= 1'b0; //both ends on the same pixel, thats not an edge
      else                             divider_start <= 1'b1;
    end else if (divider_start) begin
      waiting_for_divider <= 1'b1;                            //dividers start this clock
    end else if (saving_edge) begin                           //(the edge write port saves it)
      edge_count          <= edge_count + 1;
      adding_edge         <= 1'b0;
      waiting_for_divider <= 1'b0;
    end
  end

  // ===========================================================================
  // move pass: the particle being moved
  // ===========================================================================
  wire        [94:0] moving_particle    = particle_data[move_index];
  wire               moving_active      = moving_particle[94];
  wire        [19:0] moving_x           = moving_particle[93:74];
  wire        [19:0] moving_y           = moving_particle[73:54];
  wire        [10:0] moving_restitution = moving_particle[13:3];
  //gravity goes into the velocity first, then the new velocity moves the particle (more stable than the other order)
  wire signed [19:0] gravity_velocity_x = saturate_20_bits($signed(moving_particle[53:34]) + gravity_x);
  wire signed [19:0] gravity_velocity_y = saturate_20_bits($signed(moving_particle[33:14]) + gravity_y);

  reg               move_loading       = 1'b1;   //1 = load the particle this clock
  reg               move_checking      = 1'b0;   //1 = checking edges (one per clock)
  reg               move_reflecting    = 1'b0;   //1 = bouncing off the edge that was hit (4 clocks)
  reg        [1:0]  reflect_step       = 0;
  reg        [5:0]  checking_edge_index = 0;     //edge being checked
  reg        [5:0]  hit_edge_index     = 0;      //edge the particle hit
  reg               edge_was_hit       = 0;      //this particle hit an edge this substep
  reg signed [19:0] working_velocity_x = 0;      //velocity of the particle being moved (after gravity and bounces)
  reg signed [19:0] working_velocity_y = 0;

  //the edge being read by the engine: the one being checked, or the one that was hit while bouncing
  wire [5:0]         engine_edge_index    = move_reflecting ? hit_edge_index : checking_edge_index;
  wire        [9:0]  engine_edge_start_x  = edge_start_x[engine_edge_index];                   //A
  wire        [8:0]  engine_edge_start_y  = edge_start_y[engine_edge_index];                   //B
  wire signed [10:0] engine_edge_delta_x  = edge_delta_x[engine_edge_index];                   //P
  wire signed [10:0] engine_edge_delta_y  = edge_delta_y[engine_edge_index];                   //Q
  wire        [19:0] engine_edge_length_squared         = edge_length_squared[engine_edge_index];
  wire        [33:0] engine_edge_inverse_length_squared = edge_inverse_length_squared[engine_edge_index];
  wire signed [23:0] engine_edge_contact_term           = {1'b0, edge_contact_term[engine_edge_index]};

  //edge hit test (cross products, one edge per clock)
  wire signed [21:0] offset_x = $signed({2'b0, moving_x}) - $signed({2'b0, engine_edge_start_x, 10'b0});  //X - A (10'b0 = the fraction bits)
  wire signed [21:0] offset_y_flipped = $signed({3'b0, engine_edge_start_y, 10'b0}) - $signed({2'b0, moving_y});  //B - Y
  wire signed [31:0] velocity_across = engine_edge_delta_x * working_velocity_y - engine_edge_delta_y * working_velocity_x; //P*Vy - Q*Vx
  wire signed [33:0] distance_term = engine_edge_delta_y * offset_x + engine_edge_delta_x * offset_y_flipped;          //Q(X-A) + P(B-Y)
  wire signed [42:0] crossing_term = working_velocity_y * offset_x + working_velocity_x * offset_y_flipped;            //Vy(X-A) + Vx(B-Y)
  wire signed [33:0] along_edge_term  = engine_edge_delta_x * offset_x - engine_edge_delta_y * offset_y_flipped;          //P(X-A) + Q(Y-B): where along the edge
  wire signed [42:0] velocity_across_wide = velocity_across <<< FRACTION_BITS;   //crossing_term has 20 fraction bits, so line up velocity_across with it

  //distance_term moved by R * |edge length|, so it hits zero when the particle's edge touches the line
  wire signed [34:0] contact_distance_term = (distance_term < 0) ? distance_term + engine_edge_contact_term
                                                                 : distance_term - engine_edge_contact_term;
  wire touching_line = (distance_term >= -engine_edge_contact_term) && (distance_term <= engine_edge_contact_term);

  //the particle reaches the line this substep (or is touching it already) while moving toward it
  wire reaches_line = (velocity_across < 0) ? (distance_term < 0) && (touching_line || velocity_across < contact_distance_term)
                    : (velocity_across > 0) ? (distance_term > 0) && (touching_line || velocity_across > contact_distance_term)
                    : 1'b0;
  //and it is between the edge's ends: where its path crosses the line, or (if touching) where it is now
  wire between_edge_ends = ((velocity_across < 0) ? (velocity_across_wide < crossing_term) && (crossing_term < 0)
                                                  : (velocity_across_wide > crossing_term) && (crossing_term > 0))
                        || (touching_line && (along_edge_term > 0) && (along_edge_term < $signed({4'd0, engine_edge_length_squared, 10'd0})));
  wire hits_edge = (checking_edge_index < edge_count) && reaches_line && between_edge_ends;

  //---------------- bounce off the hit edge: v' = v - 2 (v . normal) normal / |edge|^2, then * restitution ----------------
  reg  signed [31:0] reflect_velocity_across = 0;   //P*Vy - Q*Vx for the hit edge
  reg  signed [52:0] reflect_scaled          = 0;   //velocity_across * 2^16 / |edge|^2
  reg         [25:0] edge_hit_size           = 0;   //|dvx| + |dvy| of edge bounce for collision_sound
  wire signed [66:0] velocity_across_times_inverse = reflect_velocity_across * $signed({1'b0, engine_edge_inverse_length_squared});
  wire signed [63:0] scaled_times_delta_y = reflect_scaled * engine_edge_delta_y;
  wire signed [63:0] scaled_times_delta_x = reflect_scaled * engine_edge_delta_x;
  wire signed [63:0] reflect_change_x     = scaled_times_delta_y >>> 15;
  wire signed [63:0] reflect_change_y     = scaled_times_delta_x >>> 15;

  //---------------- move: position after the bounce, then the screen edges ----------------
  wire signed [21:0] new_x = $signed({2'b0, moving_x}) + working_velocity_x;   //x + vx
  wire signed [21:0] new_y = $signed({2'b0, moving_y}) + working_velocity_y;   //y + vy
  wire hits_side_wall       = (new_x < (RADIUS << FRACTION_BITS)) || (new_x > ((SCREEN_WIDTH  - 1 - RADIUS) << FRACTION_BITS)); //would go past the left or right edge
  wire hits_top_bottom_wall = (new_y < (RADIUS << FRACTION_BITS)) || (new_y > ((SCREEN_HEIGHT - 1 - RADIUS) << FRACTION_BITS)); //would go past the top or bottom edge
  wire [94:0] moved_particle =
      !moving_active ? moving_particle :                                   //empty slots dont change
      edge_was_hit   ? {moving_particle[94:54], working_velocity_x, working_velocity_y, moving_particle[13:0]} : //bounced off an edge: new velocity, dont move this substep
                       {moving_particle[94],
                        hits_side_wall       ? moving_x : new_x[19:0],     //hit the screen edge: stay put this substep
                        hits_top_bottom_wall ? moving_y : new_y[19:0],
                        hits_side_wall       ? apply_restitution(-working_velocity_x, moving_restitution) : working_velocity_x, //and bounce
                        hits_top_bottom_wall ? apply_restitution(-working_velocity_y, moving_restitution) : working_velocity_y,
                        moving_particle[13:0]};

  // ===========================================================================
  // particle-particle collision for the pair being compared this clock
  // ===========================================================================
  wire comparing_pair = physics_running && !move_pass && (other_particle_index < current_particle_index);

  wire signed [20:0] difference_x = $signed({1'b0, x2}) - $signed({1'b0, x1});   //x2 - x1
  wire signed [20:0] difference_y = $signed({1'b0, y2}) - $signed({1'b0, y1});   //y2 - y1
  wire signed [20:0] velocity_difference_x = vx2 - vx1;                                   //vx2 - vx1
  wire signed [20:0] velocity_difference_y = vy2 - vy1;                                   //vy2 - vy1
  //only pairs within 16 pixels on both axes can overlap, thus the difference fits within 16 bits
  wire               close_together = (difference_x >= -CONTACT_DISTANCE) && (difference_x <= CONTACT_DISTANCE)
                                   && (difference_y >= -CONTACT_DISTANCE) && (difference_y <= CONTACT_DISTANCE); //CONTACT_DISTANCE is a bounding box check
  wire signed [15:0] close_difference_x = difference_x[15:0]; //when particles are within collision threshold, they are 'close'
  wire signed [15:0] close_difference_y = difference_y[15:0]; //this saves bit width since we know the range of this value
  wire signed [30:0] distance_squared = close_difference_x * close_difference_x + close_difference_y * close_difference_y;
  wire signed [37:0] closing_speed = velocity_difference_x * close_difference_x + velocity_difference_y * close_difference_y; //(v2-v1).(p2-p1), performs the dot product
  wire signed [53:0] impulse_x_full = closing_speed * close_difference_x;
  wire signed [53:0] impulse_y_full = closing_speed * close_difference_y; //CODE HIGHLIGHT: We can do a bitshift bc R^2 is a power of 2
  wire signed [53:0] impulse_x = impulse_x_full >>> (DIAMETER_SQUARED_SHIFT + 2*FRACTION_BITS);  //divide by (2R)^2, which is a power of 2
  wire signed [53:0] impulse_y = impulse_y_full >>> (DIAMETER_SQUARED_SHIFT + 2*FRACTION_BITS);
  wire        [25:0] pair_hit_size = magnitude(impulse_x[24:0]) + magnitude(impulse_y[24:0]); //|dvx| + |dvy|

  wire particles_collide = comparing_pair && active1 && active2 && close_together
                        && (distance_squared <= CONTACT_DISTANCE * CONTACT_DISTANCE)  //overlapping
                        && (closing_speed < 0);                                       //moving toward each other when dot product is negative
  wire signed [19:0] new_vx1 = saturate_20_bits(vx1 + impulse_x);
  wire signed [19:0] new_vy1 = saturate_20_bits(vy1 + impulse_y);
  wire signed [19:0] new_vx2 = saturate_20_bits(vx2 - impulse_x);
  wire signed [19:0] new_vy2 = saturate_20_bits(vy2 - impulse_y);

  /*
  For reference, the python code is as follows:

  def repulse2(data1, data2, radius):
    x1 = data1[2]
    y1 = data1[3]
    x2 = data2[2]
    y2 = data2[3]
    Vx1 = data1[4]
    Vy1 = data1[5]
    Vx2 = data2[4]
    Vy2 = data2[5]

    dist_sqrd = (x2 - x1) ** 2 + (y2-y1) ** 2
    dot_prod = (Vx2 - Vx1)*(x2 - x1) + (Vy2 - Vy1)*(y2-y1)
    r_sqr = radius ** 2
    if dot_prod < 0 and dist_sqrd < r_sqr:
        data1[4] += (x2 - x1) * dot_prod / r_sqr
        data1[5] += (y2 - y1) * dot_prod / r_sqr
        data2[4] -= (x2 - x1) * dot_prod / r_sqr
        data2[5] -= (y2 - y1) * dot_prod / r_sqr
  */



  // ===========================================================================
  // particle memory ports: four reads and ONE write
  // (distributed ram has one write port. if particle_data were written from several places,
  //  vivado would build it out of flip flops and huge multiplexers instead)
  // ===========================================================================
  wire [7:0]  question_read_address = (physics_running && !move_pass) ? current_particle_index + 8'd1 : 8'd0; //if we are substepping, iterate forward
  wire [94:0] question_read_data    = particle_data[question_read_address];   //next particle_in_question
  wire [7:0]  other_read_address    = comparing_pair ? other_particle_index + 8'd1 : 8'd0;
  wire [94:0] other_read_data       = particle_data[other_read_address];      //next other_particle
  //(the other two reads are moving_particle and particle_read_data, above)

  wire adding_spawned_particle = !physics_running && !clearing && !reset_everything && spawn_waiting && !start_frame
                                 && (next_empty_slot <= LAST_PARTICLE_INDEX); //adds a new particle if we are idle and not clearing the screen

  reg        write_enable;
  reg [7:0]  write_address;
  reg [94:0] write_data;
  always @(*) begin
    write_enable  = 1'b0; //we cannot write to any currently active particles
    write_address = 8'd0;
    write_data    = 95'b0;
    if (clearing) begin                                   //reset: empty this slot
      write_enable  = 1'b1;
      write_address = clear_index;
    end else if (adding_spawned_particle) begin           //spawn: new particle at the cursor, velocity and color from the table
      write_enable  = 1'b1;
      write_address = next_empty_slot[7:0];
      write_data    = {1'b1, spawn_waiting_x, 10'd0, 1'b0, spawn_waiting_y, 10'd0,   //x and y are whole pixels, so the fraction is 0
                       {{9{spawn_velocity_x_table[next_empty_slot[7:0]][10]}}, spawn_velocity_x_table[next_empty_slot[7:0]]},
                       {{9{spawn_velocity_y_table[next_empty_slot[7:0]][10]}}, spawn_velocity_y_table[next_empty_slot[7:0]]},
                       DEFAULT_RESTITUTION, spawn_color_table[next_empty_slot[7:0]]};
                       //The above code spawns in particles with data pre-selected from a prebuilt data table
    end else if (physics_running && move_pass && !move_loading && !move_checking && !move_reflecting) begin //move pass: save the moved particle
      write_enable  = 1'b1; //we can write to current active particles
      write_address = move_index;
      write_data    = moved_particle;
    end else if (particles_collide) begin                 //collision: save the other particle's new velocity
      write_enable  = 1'b1;
      write_address = other_particle_index;
      write_data    = {other_particle[94:54], new_vx2, new_vy2, other_particle[13:0]}; //apply the repulsion force from earlier
    end else if (physics_running && !move_pass && !comparing_pair) begin //end of a row: save particle_in_question
      write_enable  = 1'b1;
      write_address = current_particle_index;
      write_data    = particle_in_question;
    end
  end

  always @(posedge clock) begin
    if (write_enable) particle_data[write_address] <= write_data;
  end

  // ===========================================================================
  // main control: reset, spawning, then idle / move pass / collision pass
  // ===========================================================================
  always @(posedge clock) begin
    frame_done      <= 1'b0;
    collision_sound <= 8'd0;

    //reset: while reset_everything is 1, keep clearing every slot (when the physics is idle)
    if (!physics_running && reset_everything && !clearing) begin
      clearing    <= 1'b1;
      clear_index <= 0;
    end
    if (clearing) begin                          //(the write port empties the slot)
      clear_index <= clear_index + 1;
      if (clear_index == LAST_PARTICLE_INDEX) begin
        clearing        <= 1'b0;
        next_empty_slot <= 0;
      end
    end

    //spawning: remember the request, add the particle when idle (no spawning during a reset)
    if (reset_everything) begin
      spawn_waiting <= 1'b0;
    end else if (spawn_particle) begin
      spawn_waiting   <= 1'b1;
      spawn_waiting_x <= spawn_x;
      spawn_waiting_y <= spawn_y;
    end else if (adding_spawned_particle) begin   //(the write port adds it)
      next_empty_slot <= next_empty_slot + 1;
      spawn_waiting   <= 1'b0;
    end else if (spawn_waiting && next_empty_slot > LAST_PARTICLE_INDEX) begin
      spawn_waiting   <= 1'b0;                    //all 256 slots used: no more until a reset
    end

    if (!physics_running) begin //idle, wait for the next frame
      if (start_frame && !reset_everything && !clearing) begin //skip frames during a reset
        physics_running        <= 1'b1;
        move_pass              <= 1'b0;
        substep_number         <= 0;
        current_particle_index <= 0;
        other_particle_index   <= 0;
        particle_in_question   <= question_read_data;   //particle 0
        other_particle         <= other_read_data;      //particle 0
      end

    end else if (move_pass && move_loading) begin //move pass: load the particle, gravity into its velocity
      working_velocity_x  <= gravity_velocity_x;
      working_velocity_y  <= gravity_velocity_y;
      move_loading        <= 1'b0;
      move_checking       <= moving_active && (edge_count != 0);  //only active particles check the edges
      checking_edge_index <= 0;
      edge_was_hit        <= 1'b0;

    end else if (move_pass && move_checking) begin //move pass: check one edge per clock
      if (hits_edge) begin                        //a later hit replaces an earlier one (the spec says either is fine)
        hit_edge_index <= checking_edge_index;
        edge_was_hit   <= 1'b1;
      end
      if ({1'b0, checking_edge_index} + 7'd1 >= edge_count) begin //that was the last edge
        move_checking   <= 1'b0;
        move_reflecting <= hits_edge || edge_was_hit;
        reflect_step    <= 0;
      end else begin
        checking_edge_index <= checking_edge_index + 1;
      end

    end else if (move_pass && move_reflecting) begin //move pass: bounce off the hit edge (4 clocks)
      reflect_step <= reflect_step + 1;
      if (reflect_step == 0) begin
        reflect_velocity_across <= velocity_across;                     //P*Vy - Q*Vx with the hit edge
      end else if (reflect_step == 1) begin
        reflect_scaled <= velocity_across_times_inverse >>> 16;         //* 2^32 / |edge|^2, keep 16 fraction bits
      end else if (reflect_step == 2) begin
        working_velocity_x <= saturate_20_bits(working_velocity_x + (scaled_times_delta_y >>> 15)); //vx + 2 (v.normal) Q / |edge|^2
        working_velocity_y <= saturate_20_bits(working_velocity_y - (scaled_times_delta_x >>> 15)); //vy - 2 (v.normal) P / |edge|^2
        edge_hit_size      <= magnitude(reflect_change_x[24:0]) + magnitude(reflect_change_y[24:0]); //size of bounce
      end else begin
        working_velocity_x <= apply_restitution(working_velocity_x, moving_restitution);
        working_velocity_y <= apply_restitution(working_velocity_y, moving_restitution);
        move_reflecting    <= 1'b0;
        collision_sound    <= hit_strength(edge_hit_size); //0 if only resting on the edge
      end

    end else if (move_pass) begin //move pass: move the particle (the write port saves it)
      move_index   <= move_index + 1;
      move_loading <= 1'b1;
      if (move_index == LAST_PARTICLE_INDEX) begin //every particle moved
        move_pass            <= 1'b0;
        particle_in_question <= question_read_data;  //particle 0, with its new position, for the next collision pass
        other_particle       <= other_read_data;     //particle 0
        if (substep_number == SUBSTEPS - 1) begin    //that was the last substep
          physics_running <= 1'b0;
          frame_done      <= 1'b1;
        end else begin
          substep_number <= substep_number + 1;
        end
      end

    end else begin //collision pass
      if (comparing_pair) begin //still comparing pairs for this particle
        other_particle_index <= other_particle_index + 1;
        other_particle       <= other_read_data;     //grab the next one so its ready next clock
        if (particles_collide) begin                 //(the write port saves the other particle)
          particle_in_question[53:34] <= new_vx1;
          particle_in_question[33:14] <= new_vy1;
          collision_sound <= hit_strength(pair_hit_size); //0 if they were only resting on each other
        end

      end else begin //done with this particle (the write port saves it), move to the next one
        other_particle_index <= 0;
        other_particle       <= other_read_data;     //particle 0, start back at 0

        if (current_particle_index == LAST_PARTICLE_INDEX) begin //every pair checked, now move everyone
          current_particle_index <= 0;
          move_pass              <= 1'b1;
          move_index             <= 0;
          move_loading           <= 1'b1;
          move_checking          <= 1'b0;
          move_reflecting        <= 1'b0;
        end else begin
          current_particle_index <= current_particle_index + 1;
          particle_in_question   <= question_read_data; //next particle
        end
      end
    end
  end

endmodule
