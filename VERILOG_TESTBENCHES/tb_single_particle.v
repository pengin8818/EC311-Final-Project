`timescale 1ns / 1ps

// =============================================================================
// tb_single_particle
// -----------------------------------------------------------------------------
// Drives collision_engine directly (no VGA, audio or buttons) with ONE particle
// falling under gravity onto a few pre-placed edges, and logs the particle's
// exact fixed-point state after EVERY SUBSTEP so it can be compared against a
// mathematical model.
//
// Outputs (written to the simulator's working directory):
//   particle_trace.csv  substep,frame,x_raw,y_raw,vx_raw,vy_raw,event,edge_idx
//                         x/y/vx/vy are raw 10.10 fixed point (divide by 1024 for pixels,
//                         velocities are pixels per SUBSTEP). vx/vy are signed.
//                         event: 0 = free flight, 1 = bounced off edge, 2 = side wall, 3 = top/bottom wall
//                         edge_idx is only meaningful when event == 1
//   edges.csv           idx,A,B,P,Q,length_squared,inv_length_squared,contact_term
//                         the edge constants as the hardware actually stored them,
//                         so the model can use the same edges (and you can see how the
//                         stored 1/|e|^2 and contact term differ from the ideal values)
//   run_config.txt      gravity, restitution, radius, initial conditions, substeps per frame
//
// Row 0 of the trace is the initial condition (before any physics).
//
// Build (Icarus):  iverilog -g2005 -o tb tb_single_particle.v collision_engine.v seq_div.v seq_sqrt.v
// Run:             vvp tb
// (Vivado: add this file as a simulation source, set tb_single_particle as top.)
//
// Run time: the engine checks all 32640 particle pairs every substep even when only one
// particle is active, so one frame is ~135k clocks. 200 frames is ~27M clocks.
// =============================================================================
module tb_single_particle;

  // ---------------- things you can change ----------------
  parameter integer NUM_FRAMES = 200;                 // 4 substeps per frame
  parameter signed [19:0] GRAVITY = 20'sd8;           // added to vy every substep (same as top_physics.v)
  parameter integer RESTITUTION   = 922;              // 1.10 unsigned, 922 = ~0.9 (the engine default)
  // initial condition, pixels * 1024 (10 fraction bits). velocities are pixels per substep * 1024
  parameter integer X0_RAW  = 170 * 1024;
  parameter integer Y0_RAW  = 40  * 1024;
  parameter integer VX0_RAW = 307;                    // ~ +0.3 px/substep
  parameter integer VY0_RAW = 0;

  // ---------------- clock ----------------
  reg clock = 1'b0;
  always #20 clock = ~clock;                          // 25 MHz

  // ---------------- engine ports ----------------
  reg         start_frame      = 1'b0;
  reg         spawn_particle   = 1'b0;
  reg  [9:0]  spawn_x          = 10'd0;
  reg  [8:0]  spawn_y          = 9'd0;
  reg         reset_everything = 1'b0;
  reg         add_edge         = 1'b0;
  reg         undo_edge        = 1'b0;
  reg  [9:0]  new_edge_start_x = 10'd0;
  reg  [8:0]  new_edge_start_y = 9'd0;
  reg  [9:0]  new_edge_end_x   = 10'd0;
  reg  [8:0]  new_edge_end_y   = 9'd0;
  reg  [7:0]  particle_read_index = 8'd0;
  reg  [5:0]  edge_read_index     = 6'd0;
  wire        busy;
  wire [94:0] particle_read_data;
  wire [6:0]  edge_count;
  wire [67:0] edge_read_data;
  wire [7:0]  collision_sound;
  wire        frame_done;

  collision_engine dut (
    .clock(clock), .start_frame(start_frame),
    .spawn_particle(spawn_particle), .spawn_x(spawn_x), .spawn_y(spawn_y),
    .reset_everything(reset_everything),
    .gravity_x(20'sd0), .gravity_y(GRAVITY),
    .busy(busy),
    .particle_read_index(particle_read_index), .particle_read_data(particle_read_data),
    .add_edge(add_edge), .undo_edge(undo_edge),
    .new_edge_start_x(new_edge_start_x), .new_edge_start_y(new_edge_start_y),
    .new_edge_end_x(new_edge_end_x),     .new_edge_end_y(new_edge_end_y),
    .edge_count(edge_count), .edge_read_index(edge_read_index), .edge_read_data(edge_read_data),
    .collision_sound(collision_sound), .frame_done(frame_done)
  );

  // ---------------- files ----------------
  integer trace_fd, edge_fd, config_fd;

  // ---------------- watchdog (counted in clocks) ----------------
  reg [63:0] cycle_count = 64'd0;
  localparam [63:0] MAX_CYCLES = 64'd300000 * NUM_FRAMES + 64'd100000;
  always @(posedge clock) begin
    cycle_count <= cycle_count + 1;
    if (cycle_count > MAX_CYCLES) begin
      $display("TIMEOUT: engine did not finish. Check that frames are completing.");
      $fclose(trace_fd);
      $finish;
    end
  end

  // ---------------- add one edge and wait until the engine has stored it ----------------
  integer wait_clocks;
  integer count_before;
  integer slot;
  task place_edge;
    input [9:0] sx;
    input [8:0] sy;
    input [9:0] ex;
    input [8:0] ey;
    begin
      @(negedge clock);
      new_edge_start_x = sx;  new_edge_start_y = sy;
      new_edge_end_x   = ex;  new_edge_end_y   = ey;
      count_before = edge_count;
      add_edge = 1'b1;
      @(negedge clock);
      add_edge = 1'b0;
      wait_clocks = 0;
      while (edge_count == count_before && wait_clocks < 2000) begin   // divider + sqrt take ~40 clocks
        @(negedge clock);
        wait_clocks = wait_clocks + 1;
      end
      if (edge_count == count_before) begin
        $display("ERROR: edge (%0d,%0d)->(%0d,%0d) was not stored", sx, sy, ex, ey);
      end else begin
        slot = count_before;   // the engine stores the new edge at the old edge_count
        $fdisplay(edge_fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d", slot,
                  dut.edge_start_x[slot], dut.edge_start_y[slot],
                  $signed(dut.edge_delta_x[slot]), $signed(dut.edge_delta_y[slot]),
                  dut.edge_length_squared[slot], dut.edge_inverse_length_squared[slot],
                  dut.edge_contact_term[slot]);
      end
    end
  endtask

  // ---------------- per-substep logging ----------------
  // The move pass writes particle 0's result on the one clock where move_index == 0 and
  // the load/check/reflect states are all idle. We capture what kind of event it was at
  // that clock, then print the stored particle once the whole move pass has finished.
  reg        prev_move_pass = 1'b0;
  reg        cap_edge_hit   = 1'b0;
  reg [5:0]  cap_edge_index = 6'd0;
  reg        cap_side_wall  = 1'b0;
  reg        cap_tb_wall    = 1'b0;
  integer    substep        = 0;
  reg [94:0] p0;
  integer    event_code;

  always @(posedge clock) begin
    prev_move_pass <= dut.move_pass;

    if (dut.physics_running && dut.move_pass && dut.move_index == 8'd0
        && !dut.move_loading && !dut.move_checking && !dut.move_reflecting) begin
      cap_edge_hit   <= dut.edge_was_hit;
      cap_edge_index <= dut.hit_edge_index;
      cap_side_wall  <= dut.hits_side_wall;
      cap_tb_wall    <= dut.hits_top_bottom_wall;
    end

    if (prev_move_pass && !dut.move_pass) begin    // move pass just ended: one substep is complete
      substep = substep + 1;
      p0 = dut.particle_data[0];
      event_code = cap_edge_hit ? 1 : (cap_side_wall ? 2 : (cap_tb_wall ? 3 : 0));
      $fdisplay(trace_fd, "%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                substep, (substep + 3) / 4,
                p0[93:74], p0[73:54], $signed(p0[53:34]), $signed(p0[33:14]),
                event_code, cap_edge_hit ? cap_edge_index : 6'd0);
      if (event_code != 0)
        $display("substep %0d: event %0d (edge %0d)", substep, event_code, cap_edge_index);
    end
  end

  // ---------------- main sequence ----------------
  reg [19:0] init_x, init_y, init_vx, init_vy;
  reg [10:0] init_restitution;
  integer    frame_number;

  initial begin
    trace_fd  = $fopen("particle_trace.csv", "w");
    edge_fd   = $fopen("edges.csv", "w");
    config_fd = $fopen("run_config.txt", "w");
    $fdisplay(trace_fd, "substep,frame,x_raw,y_raw,vx_raw,vy_raw,event,edge_idx");
    $fdisplay(edge_fd,  "idx,A,B,P,Q,length_squared,inv_length_squared,contact_term");

    // let the engine settle (nothing is running yet)
    repeat (10) @(negedge clock);

    // ---- pre-place the edges (start x, start y, end x, end y in pixels) ----
    place_edge(10'd150, 9'd150, 10'd330, 9'd260);   // ramp sloping down to the right
    place_edge(10'd520, 9'd240, 10'd380, 9'd330);   // ramp sloping down to the left
    place_edge(10'd180, 9'd400, 10'd360, 9'd330);   // low catcher
    // (the screen edges at the bottom, left and right are the engine's own walls)

    // ---- put one particle in slot 0 with exactly the initial condition we want ----
    // (written straight into the engine's memory so the spawn table's random velocity is bypassed)
    init_x  = X0_RAW;   init_y  = Y0_RAW;
    init_vx = VX0_RAW;  init_vy = VY0_RAW;
    init_restitution = RESTITUTION;
    dut.particle_data[0] = {1'b1, init_x, init_y, init_vx, init_vy, init_restitution, 3'b111};

    $fdisplay(config_fd, "frames=%0d", NUM_FRAMES);
    $fdisplay(config_fd, "substeps_per_frame=4");
    $fdisplay(config_fd, "gravity_raw_per_substep=%0d", GRAVITY);
    $fdisplay(config_fd, "restitution_raw=%0d", RESTITUTION);
    $fdisplay(config_fd, "radius_px=8");
    $fdisplay(config_fd, "x0_raw=%0d", X0_RAW);
    $fdisplay(config_fd, "y0_raw=%0d", Y0_RAW);
    $fdisplay(config_fd, "vx0_raw=%0d", VX0_RAW);
    $fdisplay(config_fd, "vy0_raw=%0d", VY0_RAW);
    $fdisplay(config_fd, "num_edges=%0d", edge_count);
    $fclose(config_fd);

    // substep 0 = initial condition
    $fdisplay(trace_fd, "0,0,%0d,%0d,%0d,%0d,0,0", init_x, init_y, $signed(init_vx), $signed(init_vy));

    // ---- run the frames back to back (no need to wait for the 60 Hz timer) ----
    for (frame_number = 1; frame_number <= NUM_FRAMES; frame_number = frame_number + 1) begin
      @(negedge clock);
      start_frame = 1'b1;
      @(negedge clock);
      start_frame = 1'b0;
      @(posedge frame_done);
    end

    repeat (5) @(negedge clock);
    $display("Done: %0d frames, %0d substeps logged to particle_trace.csv", NUM_FRAMES, substep);
    $fclose(trace_fd);
    $fclose(edge_fd);
    $finish;
  end

endmodule
