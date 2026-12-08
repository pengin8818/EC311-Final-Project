"""
Piecewise analytic trajectory of one particle falling and bouncing off edges and the screen walls.

Time unit: one SUBSTEP (so t = 12.0 means "after 12 substeps"). Length unit: pixels.
Between bounces the motion is an exact parabola:
    x(t) = x0 + vx0*(t - t0)
    y(t) = y0 + vy0*(t - t0) + 0.5*G*(t - t0)^2
    vx = vx0,  vy = vy0 + G*(t - t0)
Each bounce starts a new piece with new (x0, y0, vx0, vy0).

Bounce rules (copied from the engine so the model tests the arithmetic, not a different physics):
  * Edge: contact happens when the particle CENTER is R pixels from the edge's line, while its
    center projects onto the segment. v' = e * (v - 2 (v.n) n), n = unit normal (-Q, P)/|e|.
    (The engine multiplies BOTH components by restitution, so tangential speed is also scaled.)
  * Screen walls: contact when the center reaches R from a wall. Only the normal component
    flips, and it is scaled by e.
"""
import bisect
import csv
import math
import os

# ---------------------------------------------------------------------------
# Parameters (match tb_single_particle.v; change both together)
# ---------------------------------------------------------------------------
FRAC = 1024.0
GRAVITY_RAW = 8                  # per substep, 10 fraction bits
RESTITUTION_RAW = 922            # 1.10 fixed point
RADIUS = 8.0                     # pixels
SCREEN_W, SCREEN_H = 640, 480
X0, Y0 = 170.0, 40.0             # pixels
VX0_RAW, VY0_RAW = 307, 0        # pixels per substep * 1024
NUM_FRAMES = 200
SUBSTEPS_PER_FRAME = 4
EDGES = [                        # (start_x, start_y, end_x, end_y) in pixels, same order as place_edge calls
    (150, 150, 330, 260),
    (520, 240, 380, 330),
    (180, 400, 360, 330),
]

G = GRAVITY_RAW / FRAC           # px / substep^2
E = RESTITUTION_RAW / FRAC
EPS = 1e-9                       # ignore "hits" at the instant of a bounce
MAX_SEGMENTS = 5000              # guards against endless tiny bounces (a particle coming to rest)


class Segment:
    __slots__ = ("t0", "t1", "x", "y", "vx", "vy", "end_kind", "end_index")

    def __init__(self, t0, t1, x, y, vx, vy, end_kind, end_index):
        self.t0, self.t1 = t0, t1
        self.x, self.y, self.vx, self.vy = x, y, vx, vy
        self.end_kind, self.end_index = end_kind, end_index   # "edge"/"wall"/"end"


def _smallest_root_above_eps(a, b, c, want_approach_sign=None):
    """Roots of 0.5*a*tau^2 + b*tau + c = 0 with tau > EPS, ascending.
    If want_approach_sign is given, keep only roots where sign(b + a*tau) == that sign."""
    roots = []
    if abs(a) < 1e-15:
        if abs(b) > 1e-15:
            roots = [-c / b]
    else:
        disc = b * b - 2.0 * a * c
        if disc >= 0:
            s = math.sqrt(disc)
            roots = [(-b - s) / a, (-b + s) / a]
    out = []
    for tau in sorted(roots):
        if tau > EPS:
            if want_approach_sign is None or (b + a * tau) * want_approach_sign > 0:
                out.append(tau)
    return out


def _edge_hit_time(x, y, vx, vy, edge):
    sx, sy, ex, ey = edge
    P, Q = ex - sx, ey - sy
    L = math.hypot(P, Q)
    nx, ny = -Q / L, P / L                       # unit normal, same as the engine's (-Q, P)
    s0 = nx * (x - sx) + ny * (y - sy)           # signed distance of the center from the line
    side = 1.0 if s0 >= 0 else -1.0
    a = ny * G                                   # n . gravity
    b = nx * vx + ny * vy
    c = s0 - side * RADIUS
    # the particle is approaching the line when side * d(s)/dt < 0
    for tau in _smallest_root_above_eps(a, b, c, want_approach_sign=-side):
        hx = x + vx * tau
        hy = y + vy * tau + 0.5 * G * tau * tau
        along = ((hx - sx) * P + (hy - sy) * Q) / (L * L)
        if 0.0 <= along <= 1.0:                  # center projects onto the segment
            return tau
    return math.inf


def _wall_hit_times(x, y, vx, vy):
    """Yield (tau, wall_name) for each screen wall the particle will reach."""
    hits = []
    lo_x, hi_x = RADIUS, SCREEN_W - 1 - RADIUS
    lo_y, hi_y = RADIUS, SCREEN_H - 1 - RADIUS
    if vx < 0 and (lo_x - x) / vx > EPS:
        hits.append(((lo_x - x) / vx, "left"))
    if vx > 0 and (hi_x - x) / vx > EPS:
        hits.append(((hi_x - x) / vx, "right"))
    for tau in _smallest_root_above_eps(G, vy, y - lo_y, want_approach_sign=-1):   # moving up into the top wall
        hits.append((tau, "top")); break
    for tau in _smallest_root_above_eps(G, vy, y - hi_y, want_approach_sign=+1):   # moving down into the floor
        hits.append((tau, "bottom")); break
    return hits


def build_trajectory(x0, y0, vx0, vy0, edges, t_end):
    segments = []
    t, x, y, vx, vy = 0.0, x0, y0, vx0, vy0
    while t < t_end and len(segments) < MAX_SEGMENTS:
        best_tau, best_kind, best_idx = math.inf, "end", None
        for i, edge in enumerate(edges):
            tau = _edge_hit_time(x, y, vx, vy, edge)
            if tau < best_tau:
                best_tau, best_kind, best_idx = tau, "edge", i
        for tau, name in _wall_hit_times(x, y, vx, vy):
            if tau < best_tau:
                best_tau, best_kind, best_idx = tau, "wall", name

        if t + best_tau >= t_end:                # no more bounces before the end
            segments.append(Segment(t, t_end, x, y, vx, vy, "end", None))
            return segments
        segments.append(Segment(t, t + best_tau, x, y, vx, vy, best_kind, best_idx))

        # advance to the hit point
        x, y = x + vx * best_tau, y + vy * best_tau + 0.5 * G * best_tau ** 2
        vy = vy + G * best_tau
        t += best_tau

        # bounce
        if best_kind == "edge":
            sx, sy, ex, ey = edges[best_idx]
            P, Q = ex - sx, ey - sy
            L = math.hypot(P, Q)
            nx, ny = -Q / L, P / L
            vn = vx * nx + vy * ny
            vx, vy = E * (vx - 2 * vn * nx), E * (vy - 2 * vn * ny)
        elif best_idx in ("left", "right"):
            vx = -E * vx
        else:
            vy = -E * vy
    if segments:
        segments[-1].t1 = t                      # stopped early (see MAX_SEGMENTS)
        print(f"WARNING: stopped after {len(segments)} pieces at t={t:.3f} substeps "
              "(likely the particle is coming to rest)")
    return segments


class Trajectory:
    def __init__(self, segments):
        self.segments = segments
        self._starts = [s.t0 for s in segments]

    def state(self, t):
        """(x, y, vx, vy) in pixels and pixels/substep at time t (substeps)."""
        i = max(0, bisect.bisect_right(self._starts, t) - 1)
        s = self.segments[i]
        dt = t - s.t0
        return (s.x + s.vx * dt,
                s.y + s.vy * dt + 0.5 * G * dt * dt,
                s.vx,
                s.vy + G * dt)

    def describe(self, limit=None):
        for k, s in enumerate(self.segments[:limit]):
            ends = "end of run" if s.end_kind == "end" else (
                f"hits edge {s.end_index}" if s.end_kind == "edge" else f"hits {s.end_index} wall")
            print(f"piece {k}: t in [{s.t0:.4f}, {s.t1:.4f})  ({ends})")
            print(f"    x(t)  = {s.x:.6f} + {s.vx:.6f}*(t-{s.t0:.4f})")
            print(f"    y(t)  = {s.y:.6f} + {s.vy:.6f}*(t-{s.t0:.4f}) + 0.5*{G:.9f}*(t-{s.t0:.4f})^2")
            print(f"    vy(t) = {s.vy:.6f} + {G:.9f}*(t-{s.t0:.4f})")


def write_csv(traj, path, t_end):
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["substep", "x_px", "y_px", "vx_px_per_substep", "vy_px_per_substep"])
        for n in range(int(t_end) + 1):
            x, y, vx, vy = traj.state(float(n))
            w.writerow([n, f"{x:.10f}", f"{y:.10f}", f"{vx:.10f}", f"{vy:.10f}"])


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    t_end = NUM_FRAMES * SUBSTEPS_PER_FRAME
    segs = build_trajectory(X0, Y0, VX0_RAW / FRAC, VY0_RAW / FRAC, EDGES, t_end)
    traj = Trajectory(segs)
    traj.describe(limit=12)
    out = os.path.join(here, "theory_trace.csv")
    write_csv(traj, out, t_end)
    print(f"\n{len(segs)} pieces; wrote {out}")