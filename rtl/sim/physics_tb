`timescale 1ns / 1ps
// =============================================================================
// tb_top: simulation only. runs the whole design for a few frames and saves what
// comes out of VGA_R as images (frame_N.pgm, open with any image viewer or GIMP).
// =============================================================================
module physics_tb;
  parameter SAVE_EVERY = 1;    //save every Nth frame
  parameter FRAMES     = 30;   //how many frames to run

  reg clock_100mhz = 0, reset_active_low = 0, switch_spawn = 0;
  wire [3:0] red, green, blue;
  wire horizontal_sync, vertical_sync;
  top dut (
    .clock_100mhz(clock_100mhz), .reset_active_low(reset_active_low),
    .button_center(1'b0), .button_up(1'b0), .button_down(1'b0), .button_left(1'b0), .button_right(1'b0),
    .switch_spawn(switch_spawn), .switch_reset(1'b0),
    .VGA_R(red), .VGA_G(green), .VGA_B(blue), .VGA_HS(horizontal_sync), .VGA_VS(vertical_sync)
  );
  always #5 clock_100mhz = ~clock_100mhz; //100 MHz

  reg [7:0]  image [0:640*480-1];
  integer    frame = 0, file, pixel, bounces = 0;
  reg [9:0]  previous_horizontal = 0, previous_vertical = 0;
  reg        previous_visible = 0;
  reg [8*20:1] file_name;

  always @(posedge dut.clock_25mhz) begin
    //what the vga block decided last clock shows up on the pins now
    if (previous_visible && previous_horizontal < 640 && previous_vertical < 480)
      image[previous_vertical*640 + previous_horizontal] = (red == 4'hF) ? 8'd255 : 8'd0;  //red channel only (grayscale image)
    previous_horizontal = dut.vga_output.current_horizontal;
    previous_vertical   = dut.vga_output.current_vertical;
    previous_visible    = dut.vga_output.can_have_pixels;
    if (dut.collision_sound != 0) bounces = bounces + 1;
  end

  always @(negedge vertical_sync) begin //end of a frame: save it
    frame = frame + 1;
    if (frame % SAVE_EVERY == 0) begin
      $sformat(file_name, "frame_%0d.pgm", frame);
      file = $fopen(file_name, "w");
      $fwrite(file, "P2\n640 480\n255\n");
      for (pixel = 0; pixel < 640*480; pixel = pixel + 1) $fwrite(file, "%0d\n", image[pixel]);
      $fclose(file);
    end
    $display("frame %0d done, %0d bounces so far", frame, bounces);
  end

  initial begin
    for (pixel = 0; pixel < 640*480; pixel = pixel + 1) image[pixel] = 0;
    #100 reset_active_low = 1;
    switch_spawn = 1;   //spawn particles at the cursor (center of the screen) every 0.1 s
    wait (frame == FRAMES);
    $finish;
  end
endmodule
