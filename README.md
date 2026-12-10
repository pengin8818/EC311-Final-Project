
# EC311-Final-Project: FPGA Particle and Audio Simulation
#### Team Members: Austin Yu, Evelyn Yao, Tyler Kristjansen
### Demo Video Link: https://youtu.be/S-ExfB6pqZc

## Project Overview

In this project, we are creating a simple particle simulation with reactive audio on an FPGA board using Verilog. The user will be able to use the up/down/left/right push buttons to move a cursor on the screen, which is displayed through the VGA output. Pressing the center button of the 5 push buttons will define the start pixel of an edge, and pressing again after moving the cursor will complete an edge. Particles begin spawning at the location of the cursor when the first switch is lifted up. Particles collide with created edges and the boundaries of the screen and bounce. When particles make contact with other particles and edges, they produce sound effects based on how hard they hit the other object, which can be heard on the mono audio output. (See [audio](docs/audio.md))

## How to Run the Project

### Hardware and Software Requirements

- Digilent Nexys A7-100T FPGA development board
- AMD Xilinx Vivado
- VGA-compatible monitor and cable
- Speaker or headphones connected to the board's audio output

### FPGA Setup

1. Create a new RTL project in Vivado targeting the Nexys A7-100T (`xc7a100tcsg324-1`).
2. Add all Verilog design files from the `rtl/` directory as design sources.
3. Add `data/mem/modal_coeffs.mem` as a memory initialization file. This file contains the precomputed coefficients required by the audio engine.
4. Add `top.xdc` as a constraints file.
5. Set `top` as the top-level design module.
6. Run synthesis, implementation, and bitstream generation.
7. Connect the FPGA board and program it through Vivado Hardware Manager.

### Controls

| Input | Function |
|---|---|
| Directional buttons | Move cursor, hold to accelerate after 0.5 seconds |
| Center button (first press) | Set starting point of an edge |
| Center button (second press) | Set endpoint of an edge (max 64 edges) |
| Center button (two presses at same position) | Remove most recently created edge |
| SW0 (up) | Spawn particles at the cursor every 0.1 seconds (max 256 particles) |
| SW1 (up) | Clear particles and edges, reset audio, disable spawning and edge creation |
| CPU RESET (hold) | Shut off VGA display, pause physics, reset audio (does not reset particles and edges) |

## Project Outline

* **Project Summary:** In this project, we are creating a simple particle simulation with reactive audio on an FPGA board using Verilog. The user will be able to use the up/down/left/right push buttons to move a cursor on the screen, which is displayed through the VGA output. Pressing the center button of the 5 push buttons will define the start pixel of an edge, and pressing again after moving the cursor will complete an edge. Particles begin spawning at the location of the cursor when the first switch is lifted up. Particles collide with created edges and the boundaries of the screen and bounce. Particles can also collide with one another.
* **Screen Resolution:** $640 \times 480$
* **Maximum Number of Particles:** $256\text{–}512$
* **Maximum Number of Edges:** $64$

## Files

- ```top_physics.v``` (module top): the top level. Handles the board pins, the clock divider, button and switch handling, the cursor, edge placement, the particle spawn timer, and the 60 Hz physics frame timer. Instantiates every other module.
- ```collision_engine.v``` (module collision_engine): the physics. Owns the particle and edge memories, runs the substeps, and exposes the read ports used for drawing.
- ```seq_div.v``` (module seq_div): a slow sequential divider. Only used when an edge is added, so its speed does not matter.
- ```seq_sqrt.v``` (module seq_sqrt): a slow sequential square root. Only used when an edge is added, to find the edge length.
- ```renderer.v``` (module renderer): builds each screen row from the engine's particles and edges, ahead of the VGA timing.
- ```vga_ball.v``` (module vga_ball): 640x480 at 60 Hz VGA timing and output. Requests rows from the renderer and draws the cursor.
- ```debounce.v``` (module debounce): cleans up a push button. Provides a held level and a one-clock pressed pulse.
- ```collision_input.v``` (module collision_input): the input stage of the audio path. Holds the strongest collision strength seen between audio samples and converts it to a signed value.
- ```audio_engine.v``` (module audio_engine): top level module for the audio subsystem that instantiates all audio processing modules.
- ```sample_enable.v``` (module sample_enable): generates an enable signal every 521 clock cycles to maintain a 48 kHz sample rate (based on 25 MHz system clock).
- ```collision_input.v``` (module collision_input): picks the strongest collision event between audio samples, formats and sends the signal to the audio engine
- ```resonator_bank.v``` (module resonator_bank): synthesizes collision sounds using modal synthesis method. Uses precomputed coefficients loaded from a .mem file.
  - ```modal_coeffs.mem```: recursive filter coefficients used by resonator_bank
- ```audio_limiter.v``` (module audio_limiter): reduces amplitude envelope when it exceeds the board's audio output range
- ```audio_pwm.v``` (module pwm_audio): generates pulse width modulated signal for board's audio output

### Test Bench Files

All three testbenches are simulation only. None of them prints a pass or fail result. They save output for inspection.

- **physics_tb (whole design):** instantiates top with no button presses, releases reset after 100 ns, and turns the spawn switch on so particles spawn at the cursor, which stays at the center of the screen. It runs 30 frames (FRAMES). On every 25 MHz clock it captures the red VGA channel into a 640x480 image, and at each vertical sync it saves the frame as frame_N.pgm (every SAVE_EVERY frames). It also counts non-zero collision_sound outputs and prints the running total each frame. It tests that the pieces work together: clock divider, reset release, spawn timer, physics engine, renderer, VGA timing and sync, and that collisions produce collision_sound. Because no buttons are pressed, no edges are created, so only screen-border and particle-to-particle collisions are exercised.
- **resonator_bank_tb** (audio synthesis): tests resonator_bank on its own, with 5 modes loaded from modal_coeffs.mem. It releases reset, feeds one unit-amplitude impulse, then feeds zeros for 24000 audio samples (0.5 seconds), following the busy and sample_valid handshake for every sample. Each output sample is written to audio_samples.csv, so the ringing and decay of the modes can be plotted and checked. A timeout stops the simulation if it never completes.
- **tb_single_particle.v** (physics accuracy): tests collision_engine on its own with one particle bouncing off three edges, and logs its exact state every substep to a csv file for validation.

## Module Hierarchy

* `top`
  * `debounce` (five copies: center, up, down, left, right)
  * `vga_ball`
  * `renderer`
  * `collision_engine`
    * `seq_div` (two copies: inverse edge length and edge x step)
    * `seq_sqrt` (edge length)
  * `audio_engine`
    * `sample_enable`
    * `collision_input`
    * `resonator_bank`
    * `audio_limiter`
      * `seq_div`
    * `pwm_audio`
 
---

## Physics Optimization Tricks

**Division Avoidance**: During the collision algorithm, the t1 parameter is never divided during comparisons.
- During raycast collisions, the particle's velocity is used to build a ray. The particle is assumed to travel the length of the ray in between the current and subsequent frame.
- To check if the ray collides with an edge, both the edge and the ray are parametrized by values t1 and t2, and if the values are within 0 and 1, the ray must intersect. More details on this implementation are in the math section.
- In a more accurate simulation, the particle's position is changed on the next frame to the collision point, which requires a division operation. By avoiding this division operation here, we avoid long latency times and complex pipelining.

**Naive Edge Detection**: During a collision loop over edges, only the last hit edge is considered.
- This reduces the complexity of our verilog code, since the alternative requires storing the last hit edge's data in a register and holding it until an edge with a shorter collision distance is found.
- Some edge cases, such as overlapping edges, can produce erratic results. But this is uncommon since particles move very slowly and their velocity rays are rarely long enough to intersect multiple edges.

**Bit Shifting for Division**: For particle on particle collisions, dividing by their radius is a simple bit shift since radius is a power of 2.
- This operation has extremely low latency.

**Handshake Check**: Particle on particle collisions follow a handshake check principle. $O(\frac{n(n-1)}{2})$
- Each particle compares itself with all previous particles in the particle RAM that have their active bits switched on.

**Minimum Bit Widths**: All data stored in particle RAM and edge RAM has minimum bit width for the given necessary specifications.
- More details follow.

**Bounding Box Collision Checks**: Checking the bounding boxes of particles instead of their true distances to avoid square roots.
- This is utilized to do a quick and dirty collision check between colliding particles, as opposed to using true circular distance to figure out if the particles are colliding.


## Data Structures and Bitwidths

### Particles
* **Active:** $1\text{ bit}$  *Note: particles exist preallocated, only reacting to simulation when `active == 1`.*
* **X:** $10.10\text{ unsigned}$
* **Y:** $10.10\text{ unsigned}$
  * *Note: particles cannot have a negative position.*
  * *Note: particle position has $10$ fractional bits since edges are placed at the pixel resolution.*
  *  $\frac{1}{640}$ requires $10$ fractional bits to display, and that happens to be the lowest slope of an edge.*
* **Vx:** $10.10\text{ signed}$
* **Vy:** $10.10\text{ signed}$
  * *Note: particles realistically should not be able to exceed 256 units per frame of motion.*
* **Restitution:** $1.10\text{ unsigned}$
  * *Note: Restitution is the % of velocity the particle retains on bounce.*
* **Col:** $3\text{ bits}$  *Note: this is the RGB color, particles can be some combination of these values.*

### Edges
* **Active:** $1\text{ bit}$  *Note: we preallocate edges in RAM, only effecting simulation when `active == 1`.*
* **A:** $10.0\text{ unsigned}$  *start of ray X*
* **B:** $10.0\text{ unsigned}$  *start of ray Y*
  * *Note: edges are placed at the pixel resolution.*
* **P:** $11.0\text{ signed}$  *Note: this is the X component of ray direction.*
* **Q:** $11.0\text{ signed}$  *Note: this is the Y component of ray direction.*
* **inv_sqr_mag:** $2.20\text{ signed}$  Note: this is $\frac{1}{P^2 + Q^2}$.
* **sqr_dif:** $21.0\text{ signed}$  Note: this is $P^2 - Q^2$.
* **2PQ:** $23.0\text{ signed}$  Note: this is $2 \cdot P \cdot Q$.

The $3$ extra values stored in each edge data structure are helpful in reducing later latency times, since these never change as long as an edge exists.

---

## Edge Collision Math & Bitwidths

To compute if a particle has made a collision with an edge, the following operations must be computed with the following bit widths:

* $P \cdot V_y$ and $Q \cdot V_x$, each with a resulting bit width of $21.10\text{ signed}$.
* $(X - A)$ and $(B - Y)$, each with a resulting bit width of $12.10\text{ signed}$.
* $(P \cdot V_y - Q \cdot V_x)$, with a bit width of $22.10\text{ signed}$.
* $Q(X - A)$ and $P(B - Y)$ with a bit width of $23.10\text{ signed}$.
* $V_y(X - A)$ and $V_x(B - Y)$ with a bit width of $22.20\text{ signed}$.
* $Q(X - A) + P(B - Y)$ with bit width of $24.10\text{ signed}$.
* $V_y(X - A) + V_x(B - Y)$ with bit width of $23.20\text{ signed}$.

To check if the particle has made a collision, we make the following comparisons:

* **If $P \cdot V_y - Q \cdot V_x < 0$:**
  $$\text{Check: } P \cdot V_y - Q \cdot V_x < Q(X - A) + P(B - Y) < 0 \quad \land \quad P \cdot V_y - Q \cdot V_x < V_y(X - A) + V_x(B - Y) < 0$$
* **Else:**
  $$\text{Check: } P \cdot V_y - Q \cdot V_x > Q(X - A) + P(B - Y) > 0 \quad \land \quad P \cdot V_y - Q \cdot V_x > V_y(X - A) + V_x(B - Y) > 0$$

If this check succeeds, then that implies that the particle would have made an impact on the supplied edge.

We will need to store the data of the hit edge and the computed values above, and do this for each edge for each particle. This will require replacing previously stored values if the absolute value of $|Q(X - A) + P(B - Y)|$ is smaller than a previous collision.

---

## Reflection & Screen Boundary Handling

Once a particle has found the closest edge that it can collide with on the next physics time step, we need to compute the reflection operation that the particle’s velocity vector will undergo.

Before that however, we must do one very high latency division operation:

$$t_1 = \frac{Q(X - A) + P(B - Y)}{P \cdot V_y - Q \cdot V_x}$$

*IMPORTANT NOTE: the above operation is not needed since the velocities are slow enough that most particles are extremely close to an edge when they collide.*

We also don't really need to know which edge is the closest to our collision. With how few edges there are and how slowly the particles are moving, the chance of hitting the incorrect edge during a collision check is extremely small and even then is hard to visually discern. This would only be important if we were trying to make something extremely physically accurate. Which we are not. Because this is due in like 1.5 weeks.

Next, the reflection operation:

- We know the following values of the edge: `sqr_dif`, `2PQ`, and `inv_sqr_mag`, since they are computed on the creation of an edge.
- We compute $V_x \cdot \frac{1}{P^2+Q^2}$ and $V_y \cdot \frac{1}{P^2+Q^2}$, each with a signed $31.10$ bit width.
- We compute $2PQ \cdot V_y$ and $2PQ \cdot V_x$, each with a signed $32.10$ bit width.
- We then compute the two sums:

$$
\begin{aligned}
A &= V_x \cdot \frac{1}{P^2+Q^2} + V_y \cdot 2PQ \\
B &= 2PQ \cdot V_x - V_y \cdot \frac{1}{P^2+Q^2}
\end{aligned}
$$

$$
\begin{aligned}
A &= V_x \cdot \frac{1}{P^2+Q^2} + V_y \cdot 2PQ \\
B &= 2PQ \cdot V_x - V_y \cdot \frac{1}{P^2+Q^2}
\end{aligned}
$$

- Lastly, we multiply both of these terms by `inv_sqr_mag` to get the x and y reflection components respectively. However, each result will have a signed $35.31$ bit width, so we need to truncate it.

We also simultaneously need to make sure that particles do not go out of bounds of the screen. To ensure this, we perform a similar reflection operation on the particle velocities, but since we know the unit normal vector of each edge of the screen, we compute the resulting reflection that way (much simpler). We also do a check every time the positions are being moved to ensure that the particles stay on the screen.

---

## Particle Spawning, Reset & Edge Creation

In order to simplify the process of spawning particles into the RAM on the FPGA, we can keep a fixed-size array of particles in storage, but maybe have a single bit at the start of each data structure that defines whether it is spawned in currently, called "active". If the active bit is $1$, the particle is updated on screen and is checked for collisions. If not, the particle is not displayed to the VGA and lies dormant without updating. Particles have a randomized color in RAM that is permanent.

Whenever a reset switch is triggered, all particles and edges are set to inactive and their values are reset to default in RAM. Particles cannot be spawned while the switch is enabled. When the switch is released, the particles can once again be spawned through the holding of the particle spawn switch, and edges can be spawned once more.

**Edge Creation:** In order to create edges, a cursor is displayed on the VGA screen as a single orange pixel (since it is not possible for particles to be orange). The position of the cursor is unsigned fixed point with $10.0$ format for both X and Y, and cannot be greater than the bounds of the screen on the X and Y axes. When the middle button is pressed, the position of the cursor is stored. When the button is pressed again, if the current position is equal to the old position, the most recently added edge should become inactive (undo button). If the position is different from the most recent stored position, an inactive edge is set so that its start coordinate is the first stored position, and the $P, Q$ values are set equal to the new position minus the old position. Either while the simulation is running or during a pause in the simulation (whichever is easier to implement), the values `sqr_dif`, `2PQ`, and `inv_sqr_mag` are computed and stored in the edge RAM before setting the edge active bit to $1$.

---

## Memory Allocation & Frame Loop

Both particles and edges have pre-allocated BRAM blocks assigned to them: $256$ particles and $64$ edges. Particles and edges are initially inactive.

A look-up table containing $256$ random particle velocities is used to spawn in the particles with an initial velocity.

After $256$ particles have spawned, a switch can be flipped to reset all of them. No more particles can spawn after $256$ until the switch is flipped.

Particles spawn once per $0.1$ seconds from the location of the cursor as long as a switch is enabled.

A frame scheduler loops over active particles, applies gravity, and runs every edge-particle pair through a collision test. This is done by comparison through cross multiplication. A hit edge is stored and overwritten in the rare case that another is found during the loop.

Any particle that has made a collision updates its velocity values using the reflection operator, using some of the parameters provided from the edge it collided with.

All particles that didn't collide have their positions updated based entirely on their current velocity vectors.

---

## Particle-to-Particle Collisions

Particles collide using a fast algorithm that takes the dot product between the difference in velocities and the difference in positions. A negative result indicates that the particles are moving towards each other.

To apply a repulsion force when particles are within each other's radii, first a quick check is done to see if their squared distance is less than $r^2$, and then their velocities are updated by the dot product result (plus or minus depending on whether it's particle $1$ or $2$) scaled by $\frac{1}{r}$. Since we enforce the radii of particles to be a power of $2$, this involves a simple and fast bit shift.

### Particle Collision Math

The particles are moving towards each other when:

$$
(V_2 - V_1) \cdot (\text{Position}_2 - \text{Position}_1) < 0
$$

The velocity updates are then:

$$
\begin{aligned}
V_1' &= V_1 + \frac{1}{r}\,(V_2 - V_1) \cdot (\text{Position}_2 - \text{Position}_1) \\
V_2' &= V_2 - \frac{1}{r}\,(V_2 - V_1) \cdot (\text{Position}_2 - \text{Position}_1)
\end{aligned}
$$


## AI Attribution:
AI assistance was used in the following areas:
- Validation of fixed point math
- Transferring our Python golden model to a verilog implementation
- Bug fixes in Python and Verilog
- Helping with testbench writing
- Audio limiter as a quick bug fix
- Help with pulse width modulation implementation

All mathematical derivations, IP core/hardware research, physical model research, and architecture was ultimately performed by humans.
For the audio testbench, due to Vivado's waveform viewer being uninformative, sample data was exported to MATLAB to inspect.

## Additional Documentation

- [Audio Engine](docs/audio.md)
- [Audio Tools](docs/audio_tools.md)