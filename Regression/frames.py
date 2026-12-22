"""Compare aligned diagnostic frame sequences. Only Python's standard library is needed."""
import argparse
import json
from pathlib import Path


def read_frame(path):
    # Binary grayscale PGM from ffmpeg. Preserve all raster bytes, including whitespace.
    with path.open("rb") as stream:
        if stream.readline().strip() != b"P5":
            raise ValueError(f"Expected binary PGM in {path}")
        line = stream.readline()
        while line.startswith(b"#"):
            line = stream.readline()
        w, h = map(int, line.split())
        if min(w, h) <= 0 or stream.readline().strip() != b"255":
            raise ValueError(f"Invalid dimensions or depth in {path}")
        data = stream.read()
        if len(data) != w*h:
            raise ValueError(f"Invalid pixel count in {path}")
        return w, h, data


def metrics(w, data, background):
    values = [abs(x-background) for x in data]
    weight = sum(values)
    # A tightly cropped horizontal line's average integrated width and tonal variation.
    return {
        "ink_mass": weight / 255,
        "contrast_width": weight / (255*w),
        "peak_contrast": max(values),
        "occupied_pixels": sum(v > 0 for v in values),
        "center_x": sum(i % w * v for i, v in enumerate(values)) / max(1, weight),
        "center_y": sum(i // w * v for i, v in enumerate(values)) / max(1, weight),
        "horizontal_texture": sum(abs(v-values[i-1]) for i, v in enumerate(values) if i % w),
    }


def compare(reference, candidate, tolerance=0, background=255):
    def files(folder):
        return sorted(p.name for p in folder.glob("*.pgm"))
    names = files(reference)
    if not names or names != files(candidate):
        raise ValueError("Missing, extra or mismatched frame names")
    failures = []
    for name in names:
        w, h, before = read_frame(reference / name)
        cw, ch, after = read_frame(candidate / name)
        if (w, h) != (cw, ch):
            raise ValueError("Frame size changed: " + name)
        changed = sum(abs(x-y) > tolerance for x, y in zip(before, after))
        if changed:
            failures.append(dict(frame=name, changed=changed, expected=metrics(w, before, background),
                                 actual=metrics(w, after, background)))
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--tolerance", type=int, default=0)
    parser.add_argument("--background", type=int, choices=[0, 255], default=255)
    args = parser.parse_args()
    if not 0 <= args.tolerance < 255 or args.reference.resolve() == args.candidate.resolve():
        parser.error("Use distinct directories and a justified tolerance from 0 to 254")
    results = compare(args.reference, args.candidate, args.tolerance, args.background)
    print(json.dumps({"changed_frames": results}, indent=2))
    if results:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
