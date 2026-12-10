## constraints for top (top_physics.v, set top as the top module)
## part: xc7a100tcsg324-1 (Artix-7 100T)
## pin numbers are for the Digilent Nexys A7-100T / Nexys 4 DDR (the Artix-7 100T board with a VGA port).
## if your board is different, only the PACKAGE_PIN numbers change.

## 100 MHz board clock
set_property -dict { PACKAGE_PIN E3  IOSTANDARD LVCMOS33 } [get_ports clock_100mhz]
create_clock -name clock_100mhz -period 10.000 [get_ports clock_100mhz]

## clock_25mhz is made by dividing clock_100mhz by 4 in the fabric. this tells vivado it is a 25 MHz clock
## so it actually checks timing on the physics, drawing and vga logic
create_generated_clock -name clock_25mhz -source [get_ports clock_100mhz] -divide_by 4 [get_pins clock_25mhz_reg/Q]

## reset: CPU RESET button (active low)
set_property -dict { PACKAGE_PIN C12 IOSTANDARD LVCMOS33 } [get_ports reset_active_low]
set_false_path -from [get_ports reset_active_low] ;# button, no timing relationship

## buttons and switches (center: edge start/end/undo, up/down/left/right: move cursor, switch 0: spawn, switch 1: reset)
set_property -dict { PACKAGE_PIN N17 IOSTANDARD LVCMOS33 } [get_ports button_center]
set_property -dict { PACKAGE_PIN M18 IOSTANDARD LVCMOS33 } [get_ports button_up]
set_property -dict { PACKAGE_PIN P18 IOSTANDARD LVCMOS33 } [get_ports button_down]
set_property -dict { PACKAGE_PIN P17 IOSTANDARD LVCMOS33 } [get_ports button_left]
set_property -dict { PACKAGE_PIN M17 IOSTANDARD LVCMOS33 } [get_ports button_right]
set_property -dict { PACKAGE_PIN J15 IOSTANDARD LVCMOS33 } [get_ports switch_spawn]
set_property -dict { PACKAGE_PIN L16 IOSTANDARD LVCMOS33 } [get_ports switch_reset]
set_false_path -from [get_ports {button_center button_up button_down button_left button_right switch_spawn switch_reset}] ;# buttons and switches, no timing relationship

## VGA red
set_property -dict { PACKAGE_PIN A3  IOSTANDARD LVCMOS33 } [get_ports {VGA_R[0]}]
set_property -dict { PACKAGE_PIN B4  IOSTANDARD LVCMOS33 } [get_ports {VGA_R[1]}]
set_property -dict { PACKAGE_PIN C5  IOSTANDARD LVCMOS33 } [get_ports {VGA_R[2]}]
set_property -dict { PACKAGE_PIN A4  IOSTANDARD LVCMOS33 } [get_ports {VGA_R[3]}]

## VGA green
set_property -dict { PACKAGE_PIN C6  IOSTANDARD LVCMOS33 } [get_ports {VGA_G[0]}]
set_property -dict { PACKAGE_PIN A5  IOSTANDARD LVCMOS33 } [get_ports {VGA_G[1]}]
set_property -dict { PACKAGE_PIN B6  IOSTANDARD LVCMOS33 } [get_ports {VGA_G[2]}]
set_property -dict { PACKAGE_PIN A6  IOSTANDARD LVCMOS33 } [get_ports {VGA_G[3]}]

## VGA blue
set_property -dict { PACKAGE_PIN B7  IOSTANDARD LVCMOS33 } [get_ports {VGA_B[0]}]
set_property -dict { PACKAGE_PIN C7  IOSTANDARD LVCMOS33 } [get_ports {VGA_B[1]}]
set_property -dict { PACKAGE_PIN D7  IOSTANDARD LVCMOS33 } [get_ports {VGA_B[2]}]
set_property -dict { PACKAGE_PIN D8  IOSTANDARD LVCMOS33 } [get_ports {VGA_B[3]}]

## VGA sync
set_property -dict { PACKAGE_PIN B11 IOSTANDARD LVCMOS33 } [get_ports VGA_HS]
set_property -dict { PACKAGE_PIN B12 IOSTANDARD LVCMOS33 } [get_ports VGA_VS]

## the monitor doesnt care about output timing at this level, so dont report these as unconstrained
set_false_path -to [get_ports {VGA_R[*] VGA_G[*] VGA_B[*] VGA_HS VGA_VS}]

## configuration bank voltage
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]

## audio output
set_property -dict { PACKAGE_PIN A11 IOSTANDARD LVCMOS33 } [get_ports AUD_PWM]
set_property -dict { PACKAGE_PIN D12 IOSTANDARD LVCMOS33 } [get_ports AUD_SD]