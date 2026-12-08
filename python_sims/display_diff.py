"""
Animates the theoretical particle (green) against the FPGA testbench particle (red).

Needs these files in the same folder as this script:
    theory_trace.csv              from theory_model.py
    particle_trace_converted.csv  from the converter script (testbench output)
    edges.csv                     (optional) from the testbench, used to draw the edges

Controls:
    SPACE       play / pause
    LEFT/RIGHT  step one substep back / forward (pauses)
    UP/DOWN     double / halve playback speed
    M           cycle error magnification (1x, 10x, 100x, 1000x)
    T           toggle trails
    R           restart
    ESC         quit

Run with:  pip install pygame   then just run this file from your IDE.
"""
import csv
import math
import os
import sys

import pygame

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
HERE = os.path.dirname(os.path.abspath(__file__))
THEORY_CSV = os.path.join(HERE, "theory_trace.csv")
FPGA_CSV = os.path.join(HERE, "particle_trace_converted.csv")
EDGES_CSV = os.path.join(HERE, "edges.csv")

SCREEN_W, SCREEN_H = 640, 480        # simulated screen in pixels
SCALE = 1.5                          # window pixels per simulated pixel
PIXEL_SIZE = 4                       # size of the green / red marker in window pixels
GRAPH_H = 150                        # height of the error plot under the playfield
START_SPEED = 120.0                  # substeps per second (240 = real time at 60 fps)
MAGNIFY_STEPS = [1, 10, 100, 1000]   # the red dot is drawn at theory + error * magnification

BG = (14, 18, 24)
GRID = (28, 35, 44)
EDGE_COLOR = (70, 150, 160)
GREEN = (60, 230, 90)
RED = (240, 60, 60)
GREEN_TRAIL = (28, 90, 42)
RED_TRAIL = (100, 32, 32)
LINK = (200, 200, 120)
TEXT = (220, 228, 235)
MUTED = (130, 145, 158)


# ---------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------
def load_trace(path):
    """substep -> (x_px, y_px, event_name)"""
    out = {}
    with open(path, newline="") as f:
        for row in csv.DictReader(f):
            out[int(row["substep"])] = (float(row["x_px"]), float(row["y_px"]), row.get("event", "") or "")
    return out


def load_edges(path):
    edges = []
    if os.path.exists(path):
        with open(path, newline="") as f:
            for row in csv.DictReader(f):
                a, b, p, q = int(row["A"]), int(row["B"]), int(row["P"]), int(row["Q"])
                edges.append((a, b, a + p, b + q))
    return edges


def load_data():
    for p in (THEORY_CSV, FPGA_CSV):
        if not os.path.exists(p):
            sys.exit(f"Missing file: {p}")
    theory, fpga = load_trace(THEORY_CSV), load_trace(FPGA_CSV)
    steps = sorted(set(theory) & set(fpga))
    if not steps:
        sys.exit("The two files share no substep numbers.")
    th = [theory[s][:2] for s in steps]
    fp = [fpga[s][:2] for s in steps]
    events = [fpga[s][2] for s in steps]
    err = [math.hypot(a[0] - b[0], a[1] - b[1]) for a, b in zip(th, fp)]
    return steps, th, fp, events, err


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    steps, th, fp, events, err = load_data()
    edges = load_edges(EDGES_CSV)
    n = len(steps)
    max_err = max(err) or 1e-9
    rms = math.sqrt(sum(e * e for e in err) / n)
    print(f"{n} substeps compared | max error {max_err:.4f} px | mean {sum(err)/n:.4f} px | rms {rms:.4f} px")

    pygame.init()
    win_w, win_h = int(SCREEN_W * SCALE), int(SCREEN_H * SCALE) + GRAPH_H
    screen = pygame.display.set_mode((win_w, win_h))
    pygame.display.set_caption("Theory (green) vs FPGA testbench (red)")
    font = pygame.font.SysFont("consolas,menlo,dejavusansmono,monospace", 15)
    clock = pygame.time.Clock()

    field_h = int(SCREEN_H * SCALE)

    def to_screen(p):
        return int(p[0] * SCALE), int(p[1] * SCALE)

    def marker(color, p):
        sx, sy = to_screen(p)
        pygame.draw.rect(screen, color, (sx - PIXEL_SIZE // 2, sy - PIXEL_SIZE // 2, PIXEL_SIZE, PIXEL_SIZE))

    # error plot geometry
    gx0, gx1 = 50, win_w - 15
    gy0, gy1 = field_h + 20, win_h - 22

    def graph_x(i):
        return gx0 + (gx1 - gx0) * i / max(1, n - 1)

    def graph_y(e):
        return gy1 - (gy1 - gy0) * e / max_err

    error_polyline = [(graph_x(i), graph_y(e)) for i, e in enumerate(err)]

    t = 0.0
    speed = START_SPEED
    playing = True
    show_trails = True
    mag_idx = 0

    running = True
    while running:
        dt = clock.tick(60) / 1000.0

        for ev in pygame.event.get():
            if ev.type == pygame.QUIT:
                running = False
            elif ev.type == pygame.KEYDOWN:
                if ev.key == pygame.K_ESCAPE:
                    running = False
                elif ev.key == pygame.K_SPACE:
                    playing = not playing
                    if playing and t >= n - 1:
                        t = 0.0
                elif ev.key == pygame.K_RIGHT:
                    playing = False
                    t = min(n - 1, int(t) + 1)
                elif ev.key == pygame.K_LEFT:
                    playing = False
                    t = max(0, int(t) - 1)
                elif ev.key == pygame.K_UP:
                    speed = min(speed * 2, 4000)
                elif ev.key == pygame.K_DOWN:
                    speed = max(speed / 2, 7.5)
                elif ev.key == pygame.K_m:
                    mag_idx = (mag_idx + 1) % len(MAGNIFY_STEPS)
                elif ev.key == pygame.K_t:
                    show_trails = not show_trails
                elif ev.key == pygame.K_r:
                    t, playing = 0.0, True

        if playing:
            t += dt * speed
            if t >= n - 1:
                t, playing = float(n - 1), False
        i = int(t)

        mag = MAGNIFY_STEPS[mag_idx]
        # the red dot is drawn at theory + (fpga - theory) * magnification
        def red_pos(k):
            return (th[k][0] + (fp[k][0] - th[k][0]) * mag, th[k][1] + (fp[k][1] - th[k][1]) * mag)

        # ---- playfield ----
        screen.fill(BG)
        for gxp in range(0, SCREEN_W + 1, 80):
            pygame.draw.line(screen, GRID, (gxp * SCALE, 0), (gxp * SCALE, field_h))
        for gyp in range(0, SCREEN_H + 1, 80):
            pygame.draw.line(screen, GRID, (0, gyp * SCALE), (win_w, gyp * SCALE))
        for a, b, c, d in edges:
            pygame.draw.line(screen, EDGE_COLOR, to_screen((a, b)), to_screen((c, d)), 3)

        if show_trails and i >= 1:
            pygame.draw.lines(screen, GREEN_TRAIL, False, [to_screen(p) for p in th[:i + 1]], 1)
            pygame.draw.lines(screen, RED_TRAIL, False, [to_screen(red_pos(k)) for k in range(i + 1)], 1)

        for k in range(i + 1):                     # bounce rings
            if events[k] not in ("", "free"):
                pygame.draw.circle(screen, MUTED, to_screen(th[k]), 7, 1)

        pygame.draw.line(screen, LINK, to_screen(th[i]), to_screen(red_pos(i)), 1)
        marker(RED, red_pos(i))
        marker(GREEN, th[i])                       # green drawn last so it stays visible when they overlap

        # ---- error plot ----
        pygame.draw.rect(screen, (20, 26, 34), (0, field_h, win_w, GRAPH_H))
        pygame.draw.line(screen, MUTED, (gx0, gy1), (gx1, gy1))
        pygame.draw.line(screen, MUTED, (gx0, gy0), (gx0, gy1))
        if len(error_polyline) > 1:
            pygame.draw.lines(screen, (230, 180, 70), False, error_polyline, 1)
        pygame.draw.line(screen, TEXT, (graph_x(i), gy0), (graph_x(i), gy1))
        screen.blit(font.render(f"{max_err:.3f}", True, MUTED), (6, gy0 - 6))
        screen.blit(font.render("0", True, MUTED), (36, gy1 - 8))
        screen.blit(font.render("position error (px) vs substep", True, MUTED), (gx0, field_h + 2))

        # ---- readout ----
        lines = [
            f"substep {steps[i]}   frame {steps[i] / 4:.2f}   speed {speed:.0f} substeps/s",
            f"theory  x {th[i][0]:9.4f}  y {th[i][1]:9.4f}",
            f"fpga    x {fp[i][0]:9.4f}  y {fp[i][1]:9.4f}",
            f"error   {err[i]:.4f} px   (max so far {max(err[:i + 1]):.4f})",
            f"red dot magnification: {mag}x",
        ]
        for row, txt in enumerate(lines):
            col = GREEN if txt.startswith("theory") else RED if txt.startswith("fpga") else TEXT
            screen.blit(font.render(txt, True, col), (10, 8 + row * 18))

        pygame.display.flip()

    pygame.quit()


if __name__ == "__main__":
    main()