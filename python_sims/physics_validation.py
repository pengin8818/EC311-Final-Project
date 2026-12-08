import csv
import sys

FRAC_BITS = 10
SCALE = 1 << FRAC_BITS          # 1024
WIDTH = 20                      # x, y, vx, vy are all 10.10 (20 bits)
SUBSTEPS_PER_SECOND = 240       # 60 frames/s * 4 substeps (top_physics.v timing)
EVENT_NAMES = {0: "free", 1: "edge", 2: "side_wall", 3: "top_bottom_wall"}


def to_signed(raw, width=WIDTH):
    """Interpret a raw integer as two's complement (also fixes unsigned bit patterns)."""
    raw &= (1 << width) - 1
    return raw - (1 << width) if raw >= (1 << (width - 1)) else raw


def to_unsigned(raw, width=WIDTH):
    return raw & ((1 << width) - 1)


def fixed_str(raw):
    """Exact decimal string for raw/1024. Dividing by 2**10 always terminates
    after 10 decimal digits, so this loses nothing."""
    return f"{raw / SCALE:.10f}"


def convert(in_path="particle_trace.csv", out_path="particle_trace_converted.csv"):
    with open(in_path, newline="") as f_in, open(out_path, "w", newline="") as f_out:
        reader = csv.DictReader(f_in)
        writer = csv.writer(f_out)
        writer.writerow([
            "substep", "frame", "time_s",
            "x_px", "y_px", "vx_px_per_substep", "vy_px_per_substep",
            "speed_px_per_substep", "event", "edge_idx",
        ])
        for row in reader:
            substep = int(row["substep"])
            x_raw = to_unsigned(int(row["x_raw"]))     # positions are unsigned
            y_raw = to_unsigned(int(row["y_raw"]))
            vx_raw = to_signed(int(row["vx_raw"]))     # velocities are signed
            vy_raw = to_signed(int(row["vy_raw"]))
            speed = (vx_raw ** 2 + vy_raw ** 2) ** 0.5 / SCALE
            event = int(row["event"])
            writer.writerow([
                substep, row["frame"], f"{substep / SUBSTEPS_PER_SECOND:.10f}",
                fixed_str(x_raw), fixed_str(y_raw), fixed_str(vx_raw), fixed_str(vy_raw),
                f"{speed:.10f}", EVENT_NAMES.get(event, event),
                row["edge_idx"] if event == 1 else "",
            ])
    print(f"wrote {out_path}")


if __name__ == "__main__":
    import os
    here = os.path.dirname(os.path.abspath(__file__))   # folder this script lives in
    convert(os.path.join(here, "particle_trace.csv"),
            os.path.join(here, "particle_trace_converted.csv"))