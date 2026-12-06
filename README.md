# EC311-Final-Project

#### Project Outline

FPGA Type: Artix-7 FPGA Development Board

Project Summary: In this project, we are creating a simple particle simulation with reactive audio on an FPGA board using Verilog. The user will be able to use the up/down/left/right push buttons to move a cursor on the screen, which is displayed through the VGA output. Pressing the center button of the 5 push buttons will define the start pixel of an edge, and pressing again after moving the cursor will complete an edge. Particles begin spawning at the location of the cursor when the first switch is lifted up. Particles collide with created edges and the boundaries of the screen and bounce. Particles can also collide with one another.

Screen resolution: 640x480

Maximum number of particles: 256-512
Maximum number of edges: 64

Data structures and bitwidths:

Particles:
Active: 1 bit #note, particles exist preallocated, only reacting to simulation when active == 1
X: 10.10 unsigned 
Y: 10.10 unsigned 
#note, particles cannot have a negative position
#note, particle position has 10 fractional bits since edges are placed at the pixel resolution
#1/640 requires 10 fractional bits to display, and that happens to be the lowest slope of an edge
Vx: 10.10 signed 
Vy: 10.10 signed 
#note, particles realistically should not be able to exceed 256 units per frame of motion
Restitution: 1.10 unsigned 
#note, Restitution is the % of velocity the particle retains on bounce
Col: 3 bits #note, this is the RGB color, particles can be some combination of these values

Edges:
Active: 1 bit #note, we preallocate edges in RAM, only effecting simulation when active == 1
A: 10.0 unsigned #start of ray X
B: 10.0 unsigned #start of ray Y
#note, edges are placed at the pixel resolution
P: 11.0 signed  #note, this is the X component of ray direction
Q: 11.0 signed  #note, this is the Y component of the ray direction
inv_sqr_mag: 2.20 signed #note, this is 1P2+Q2
sqr_dif: 21.0 signed #note, this is P2-Q2
2PQ: 23.0 signed #note, this is 2*P*Q

#The 3 extra values stored in each edge data structure are helpful in reducing later latency times, since these never change as long as an edge exists.

To compute if a particle has made a collision with an edge, the following operations must be computed with the following bit widths.

$P*Vy$ and $Q*Vx$, each with a resulting bit width of 21.10 signed

$(X-A)$ and $(B-Y)$, each with a resulting bit width of 12.10 signed
$(P*Vy-Q*Vx)$, with a bit width of 22.10 signed

$Q(X-A)$ and $P(B-Y)$ with a bit width of 23.10 signed
$Vy(X-A)$ and $Vx(B-Y)$ with a bit width of 22.20 signed

$Q(X-A) + P(B-Y)$ with bit width of 24.10 signed
	$Vy(X-A) + Vx(B-Y)$ with bit width of 23.20 signed

To check if the particle has made a collision, we make the following comparisons:
	If $P*Vy - Q*Vx < 0$:
		Check: $P*Vy - Q*Vx < Q(X-A) + P(B-Y) < 0$ AND $P*Vy - Q*Vx < Vy(X-A) + Vx(B-Y) < 0$
	Else:
		Check: $P*Vy - Q*Vx > Q(X-A) + P(B-Y) > 0$ AND $P*Vy - Q*Vx > Vy(X-A) + Vx(B-Y) > 0$

If this check succeeds, then that implies that the particle would have made an impact on the supplied edge.

We will need to store the data of the hit edge and the computed values above, and do this for each edge for each particle. This will require replacing previously stored values if the absolute value of Q(X-A) + P(B-Y) is smaller than a previous collision.

Once a particle has found the closest edge that it can collide with on the next physics time step, we need to compute the reflection operation that the particle’s velocity vector will undergo.

Before that however, we must do one very high latency division operation:

t1 = Q(X-A) + P(B-Y) / P*Vy - Q*Vx < Q(X-A)
#IMPORTANT NOTE, the above operation is not needed since the velocities are slow enough that most particles are extremely close to an edge when they collide.

We also don’t really need to know which edge is the closest to our collision. With how fiew edges there are and how slowly the particles are moving, the chance of hitting the incorrect edge during a collision check is extremely small and even then is hard to visually discern. This would only be important if we were trying to make something extremely physically accurate. Which we are not. Because this is due in like 1.5 weeks.

Next, the reflection operation.
We know the following values of the edge: sqr_dif, 2PQ, and inv_sqr_mag since they are computed on the creation of an edge
We compute Vx(sqr_dif) and Vy(sqr_dif), with 31.10 bit width signed
We compute (2PQ)*Vy and (2PQ)*Vx, with 32.10 bit width signed
We add Vx*(sqr_dif) + Vy*2PQ, as well as subtract 2PQ*Vx - Vy*(sqr_dif)
Lastly, we multiply both of these terms by inv_sqr_mag to get the x and y reflection components respectively. However, each result will have a 35.31 bit width signed. We need to truncate this result.

We also simultaneously need to make sure that particles do not go out of bounds of the screen. To ensure this, we perform a similar reflection operation on the particle velocities but since we know the unit normal vector of each edge of the screen we compute the resulting reflection that way (much simpler). We also do a check every time the positions are being moved to ensure that the particles stay on the screen.

In order to simplify the process of spawning particles into the RAM on the FPGA, we can keep a fixed sized array of particles in storage, but maybe have a single bit at the start of each data structure that defines whether it is spawned in currently, called “active”. If the active bit is 1, the particle is updated on screen and is checked for collisions. If not, the particle is not displayed to the VGA and lies dormant without updating. Particles have a randomized color in RAM that is permanent.
Whenever a reset switch is triggered, all particles and edges are set to inactive and their values are reset to default in RAM. Particles cannot be spawned while the switch is enabled. When the switch is released, the particles can once again be spawned through the holding of the particle spawn switch, and edges can be spawned once more.

Edge Creation: In order to create edges, a cursor is displayed on the VGA screen as a single orange pixel (since it is not possible for particles to be orange). The position of the cursor is 10.0 10.0 unsigned fixed point, and cannot be greater than the bounds of the screen on the X and Y axes. When the middle button is pressed, the position of the cursor is stored. When the button is pressed again, if the current position is equal to the old position, the most recently added edge should become inactive (undo button). If the position is different from the most recent stored position, an inactive edge is set so that it’s start coordinate is the first stored position, and the P,Q values are set equal to the new position - old position. Either while the simulation is running or during a pause in the simulation (whichever is easier to implement), the values sqr_dif, 2PQ, and inv_sqr_mag are computed and stored in the edge RAM before setting the edge active bit to 1.

Both particles and edges have pre-allocated BRAM blocks assigned to them, 256 particles and 64 edges. Particles and edges are initially inactive.

A look up table containing 256 random particle velocities is used to spawn in the particles with an initial velocity. 

After 256 particles have spawned, a switch can be flipped to reset all of them. No more particles can spawn after 256 until the switch is flipped.

Particles spawn once per 0.1 seconds from the location of the cursor as long as a switch is enabled.

A frame scheduler loops over active particles, applies gravity, and runs every edge particle pair through a collision test. This is done by comparison through cross multiplication. A hit edge is stored and overwritten in the rare case that another is found during the loop.

Any particle that has made a collision updates it’s velocity values using the reflection operator using some of the parameters provided from the edge it collided with.

All particles have their positions updated if they didn’t collide but base it entirely on their current velocity vectors.

Particle Collisions:
Particles collide using a fast algorithm that takes the dot product between the difference in velocities and difference in positions. A negative result indicates that the particles are moving towards each other.
To apply a repulsion force when particles are within each other's radii, first a quick check to see if their squared distance is less than r^2, and then their velocities are updated by the dot product result (plus or minus depending on if its particle 1 or 2) scaled by 1/r. Since we enforce the radii of particles to be a power of 2, this involves a simple and fast bit shift.
Particle Collision math:
(V2 - V1).(Position2 - Position1) < 0 #indicates that the particles are moving towards eachother

V1’ = V1 + (V2 - V1).(Position2 - Position1)*1/r
V2’ = V2 - (V2 - V1).(Position2 - Position1)*1/r
