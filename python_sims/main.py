# Example file showing a basic pygame "game loop"
import pygame
import random
import sound_effect

# pygame setup
pygame.init()

RES_X=1280
RES_Y=720
screen = pygame.display.set_mode((RES_X, RES_Y))
clock = pygame.time.Clock()
running = True

max_lifetime = 500 #frames

edge_RAM = [] #store an array of arrays that contain edge data

MAX_PARTICLES = 256 #preallocate blocks in the RAM
particle_RAM = [[False, 0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0, False, False, False, None]
                for _ in range(MAX_PARTICLES)]  # fixed pool, all inactive

pygame.mixer.set_num_channels(256)
plink_sfx = pygame.mixer.Sound("plip.wav")

laser_sound = sound_effect.SoundEffect(wave_type="saw", frequency=880.0, attack=0.005, decay=0.05, sustain_level=0.2, release=0.1, duration=0.3, volume=0.3)
beep_sound  = sound_effect.SoundEffect(wave_type="square", frequency=220.0, attack=0.001, decay=0.02, sustain_level=0.4, release=0.05, duration=0.06, volume=0.2)

global_gravity = (0, -9.8)
tick_speed = 60 #hz

n_body = True

def add_particle(*args):
    """
    array elements:

    0 active: bool
    1 lifetime: int
    2 X: float
    3 Y: float
    4 Vx: float
    5 Vy: float
    6 mass: float
    7 restitution: float
    8 col_r: bool
    9 col_g: bool
    10 col_b: bool
    """
    for slot in particle_RAM:
        if not slot[0]:  # found an inactive slot
            slot[:] = list(args) + [None]  # overwrite in place
            slot[0] = True  # mark active
            return

def add_edge(*args):
    """
    array elements:
    0 segment_id: int
    1 A: float
    2 B: float
    3 P: float
    4 Q: float
    5 1/(P^2+Q^2)
    6 P^2 - Q^2
    7 2*P*Q

    """
    add_list = []
    for argument in args:
        add_list.append(argument)
    P_sqrd = args[3] ** 2
    Q_sqrd = args[4] ** 2
    add_list.append(1/(P_sqrd + Q_sqrd)) #append
    add_list.append(P_sqrd - Q_sqrd)
    add_list.append(2*args[3]*args[4])
    add_list.append(None)  # end append with None
    edge_RAM.append(add_list)

def raycast2D(X,Y,Vx,Vy,A,B,P,Q):

    t_unscaled = P*Vy - Q*Vx
    t1_unscaled = Q*(X-A) + P*(B-Y)
    t2_unscaled = Vy*(X-A) + Vx*(B-Y)

    if t_unscaled < 0:
        valid_bit = (t_unscaled < t1_unscaled < 0) and (t_unscaled < t2_unscaled < 0)
    else:
        valid_bit = (0 < t1_unscaled < t_unscaled) and (0 < t2_unscaled < t_unscaled)

    return valid_bit, t1_unscaled, t_unscaled

def update_particle(data):
    if data[1] >= max_lifetime:
        data[0] = False #remove particle from mega array
        return
    else:
        data[1] += 1 #increase lifetime
        data[2] += (data[4]) #modify positions
        data[3] += (data[5])

        data[4] -= (global_gravity[0] / tick_speed) #apply gravity
        data[5] -= (global_gravity[1] / tick_speed)

def reflect2D(Ix, Iy, fraction, sqr_diff, PQ2):

    Rx = (Ix*(sqr_diff) + PQ2*Iy) * fraction
    Ry = (-Iy*(sqr_diff) + PQ2*Ix) * fraction

    return Rx, Ry

def repulse(data1, data2, radius):
    mag_sqr = (data1[2]-data2[2]) ** 2 + (data1[3] - data2[3]) ** 2
    if mag_sqr > radius ** 2:
        return 0
    else:
        if data1[2] == data2[2] and data1[3] == data2[3]:
            return 0
        else:
            #repulsion = min(5, 1 / (mag_sqr ** 0.5))
            repulsion = min(100, 1/mag_sqr)
            data1[4] += (data1[2]-data2[2]) * repulsion
            data1[5] += (data1[3]-data2[3]) * repulsion
            data2[4] += -(data1[2] - data2[2]) * repulsion
            data2[5] += -(data1[3] - data2[3]) * repulsion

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

def billiard_repulse(data1, data2, radius, min_dist=1e-6):
    #this was written by AI and we didn't use it because it is slow
    dx = data1[2] - data2[2]
    dy = data1[3] - data2[3]
    mag_sqr = dx * dx + dy * dy

    # Outside interaction radius or overlapping too closely to define a clean normal
    if mag_sqr >= radius * radius or mag_sqr < min_dist * min_dist:
        return 0.0

    dist = mag_sqr ** 0.5
    nx = dx / dist
    ny = dy / dist

    # Relative velocity projected onto the separation normal
    dvx = data1[4] - data2[4]
    dvy = data1[5] - data2[5]
    rel_normal_vel = dvx * nx + dvy * ny

    # Only bounce if particles are approaching each other
    if rel_normal_vel >= 0.0:
        return 0.0

    # Pure elastic (e = 1.0) normal impulse for equal-mass particles
    impulse_per_particle = -0.5 * rel_normal_vel

    data1[4] += nx * impulse_per_particle
    data1[5] += ny * impulse_per_particle
    data2[4] -= nx * impulse_per_particle
    data2[5] -= ny * impulse_per_particle

    return impulse_per_particle

def particle_collide(data1, data2, radius):
    #naive particle collisions, very janky but simulates cohesion
    x_dif = data1[2] - data2[2]
    y_dif = data1[3] - data2[3]
    x_sqr = x_dif ** 2
    y_sqr = y_dif ** 2

    if x_sqr + y_sqr < radius ** 2:
        #swap the velocities
        #multiply by restitutions
        Vx1 = data1[4]
        Vy1 = data1[5]
        Vx2 = data2[4]
        Vy2 = data2[5]

        data1[4] = Vx2
        data1[5] = Vy2
        data2[4] = Vx1
        data2[5] = Vy1

def check_out_of_bounds(data) -> bool:
    #return true if the particle is out of bounds

    if not 0 < data[2] < RES_X:
        return True
    elif not 0 < data[3] < RES_Y:
        return True
    else:
        return False

def fix_out_of_bounds(data):

    if 0 > data[2] and 0 > data[3]:
        return 1, 1
    elif 0 > data[2]:
        return 1, data[3]
    elif data[2] > RES_X and data[3] > RES_Y:
        return RES_X - 1, RES_Y - 1
    elif data[2] > RES_X:
        return RES_X - 1, data[3]
    elif data[3] > RES_Y:
        return data[2], RES_Y - 1

    else:
        return data[2], data[3]

#setup: add a bunch of edges around the corners of the screen
add_edge(5, 0,     0,     RES_X, 0)  # top
add_edge(1, RES_X, 0,     0,     RES_Y)  # right
add_edge(2, RES_X, RES_Y, -RES_X, 0)  # bottom
add_edge(3, 0,     RES_Y, 0,     -RES_Y) # left

next_edge_id = 4
click_start = None

particle_id_counter = 0  # <--- Track IDs globally
while running:
    mouse_x, mouse_y = pygame.mouse.get_pos()
    max_particle_speed = 0
    check_behind = 0
    for particle in particle_RAM[:]:
        if not particle[0]:
            check_behind += 1
            continue
        else:
            hit_found = False
            x = particle[2]
            y = particle[3]
            Vx = particle[4]
            Vy = particle[5]
            rest = particle[7]
            least_t1 = float("inf")
            least_t1_den = 0
            least_t1_frac = 0
            least_t1_sqr_dif = 0
            least_t1_pq2 = 0

            evil_t1 = 0
            evil_t1_frac = 0
            evil_t1_sqr_dif = 0
            evil_t1_2pq = 0
            for edge in edge_RAM[:]:
                A = edge[1]
                B = edge[2]
                P = edge[3]
                Q = edge[4]
                fraction = edge[5]
                sqr_dif = edge[6]
                pq2 = edge[7]
                raycast_result = raycast2D(x, y, Vx, Vy, A, B, P, Q)
                if raycast_result[0]: #ray hit something
                    t1_abs = abs(raycast_result[1]) #absolute value of temporary t1
                    den_abs = abs(raycast_result[2]) #denominator absolute value

                    evil_t1 = t1_abs
                    evil_t1_den = den_abs
                    evil_t1_frac = fraction
                    evil_t1_sqr_dif = sqr_dif
                    evil_t1_2pq = pq2
                    if t1_abs * least_t1_den < least_t1 * den_abs:
                        hit_found = True
                        least_t1 = t1_abs
                        least_t1_den = den_abs
                        least_t1_frac = fraction
                        least_t1_sqr_dif = sqr_dif
                        least_t1_pq2 = pq2

            if hit_found:

                if least_t1_den != 0:


                    t1 = least_t1/ least_t1_den
                    reflection = reflect2D(Vx, Vy, evil_t1_frac, evil_t1_sqr_dif, evil_t1_2pq)
                    #reflection = reflect2D(Vx, Vy, least_t1_frac, least_t1_sqr_dif, least_t1_pq2)
                    #particle[2] = x + t1 * Vx
                    #particle[3] = y + t1 * Vy
                    particle[4] = reflection[0] * rest
                    particle[5] = reflection[1] * rest

                    speed = abs(Vx)**2 + abs(Vy)**2
                    if speed > 1:
                        #print("Played ssound")
                        laser_sound.play(frequency= random.choice([392.0, 440.0, 493.88, 523.25, 587.33, 659.26, 698.46]), volume=speed**0.5 / 100)


            update_particle(particle)
        if n_body:
            for i in range(check_behind):
                if particle[0] and particle_RAM[i][0]:
                    repulse2(particle, particle_RAM[i], 10)
        check_behind += 1


    # pygame.QUIT event means the user clicked X to close your window
    for event in pygame.event.get():
        if event.type == pygame.QUIT:
            running = False
        if event.type == pygame.MOUSEBUTTONDOWN and event.button == 1:
            if click_start is None:
                click_start = event.pos
            else:
                add_edge(next_edge_id, click_start[0], click_start[1],
                         event.pos[0] - click_start[0], event.pos[1] - click_start[1])
                next_edge_id += 1
                click_start = None
        if event.type == pygame.MOUSEBUTTONDOWN and event.button == 3:
            edge_RAM.pop()

        if event.type == pygame.KEYDOWN and event.key == pygame.K_SPACE:
            for i in range(MAX_PARTICLES):
                particle_RAM[i][0] = False
    mouse_buttons = pygame.mouse.get_pressed()
    if mouse_buttons[1]:  # Index 1 is the middle mouse button (scroll wheel click)
        # Throttle to every 3 frames so it doesn't spam thousands of particles instantly

        mouse_x, mouse_y = pygame.mouse.get_pos()

        for i in range(100):
            red = (particle_id_counter // 2 % 8) < 2 or particle_id_counter % 8 == 7
            green = 5 > (particle_id_counter % 8) >= 1
            blue = 8 > particle_id_counter % 8 >= 4
            add_particle(
                particle_id_counter, 0,
                mouse_x + 2, mouse_y + 5,
                random.uniform(-5, 5), random.uniform(-5, 5),  # Initial Vx, Vy
                1.0, random.uniform(0.9, random.uniform(0.2, 0.5)),  # Mass, Restitution
                red,
                green,
                blue
            )
            particle_id_counter += 1

    # fill the screen with a color to wipe away anything from last frame
    screen.fill("black")

    # RENDER YOUR GAME HERE
    for particle in particle_RAM:
        if not particle[0]:
            continue
        color = (255 * particle[8], 255 * particle[9], 255 * particle[10])
        pygame.draw.circle(screen, color, (int(particle[2]), int(particle[3])), 5)
    for edge in edge_RAM:
        pygame.draw.line(screen, "black", (edge[1], edge[2]), (edge[1] + edge[3], edge[2] + edge[4]), 2)

    # flip() the display to put your work on screen
    pygame.display.flip()
    print(len(particle_RAM))
    clock.tick(tick_speed)  # limits FPS to 60

pygame.quit()