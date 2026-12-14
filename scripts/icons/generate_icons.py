#!/usr/bin/env python3
"""Generate Phosphor icons as Swift path data for a SwiftUI / AppKit app (Python 3 standard library only).

Reads a list of Phosphor names (kebab-case, one per line, `#` comments), fetches the pinned @phosphor-icons/core
release (MIT) from the npm registry at generation time (never at build time) and writes one Swift file with only
those icons, regular weight:

    python3 generate_icons.py --names scripts/icons/icons.txt --out Sources/MyAppCore/Theme/PhosphorIcons.swift
    python3 generate_icons.py ... --check            # CI: fail if the committed file differs
    python3 generate_icons.py ... --tarball core.tgz # offline: use an already downloaded release

Each icon becomes an `enum PhosphorIcon` case with its outline as absolute path data in Phosphor's 256 x 256 grid,
normalised to four commands (M, L, C, Z: lines, arcs and quadratic curves are converted here), so the app needs
only a tiny parser and no SVG support. `Phosphor.swift` (the template next to this script) turns a case into a
resolution-independent template `NSImage` that tints like an SF Symbol.

Adding an icon: append its Phosphor name (https://phosphoricons.com) to the list and run the script. Bumping
Phosphor: change VERSION (and review the diff).
"""
import argparse
import io
import math
import re
import sys
import tarfile
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

VERSION = "2.1.1"
URL = f"https://registry.npmjs.org/@phosphor-icons/core/-/core-{VERSION}.tgz"


def camel(name):
    parts = name.split("-")
    return parts[0] + "".join(p.capitalize() for p in parts[1:])


def open_release(tarball):
    if tarball:
        return tarfile.open(tarball, mode="r:gz")
    with urllib.request.urlopen(URL, timeout=60) as r:
        data = r.read()
    return tarfile.open(fileobj=io.BytesIO(data), mode="r:gz")


# ---------------------------------------------------------------- SVG path data

TOKEN = re.compile(r"[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")
ARGS = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0}


def tokens(d):
    """Commands and numbers; arc flags may be packed ("a8,8,0,018,8"), so they are split one digit each."""
    out, cmd, argi = [], None, 0
    pos = 0
    while pos < len(d):
        ch = d[pos]
        if ch in " ,\t\n\r":
            pos += 1
            continue
        if cmd in ("A", "a") and argi % 7 in (3, 4) and ch in "01":
            out.append(float(ch))
            argi += 1
            pos += 1
            continue
        m = TOKEN.match(d, pos)
        if not m:
            sys.exit(f"cannot parse path data near: {d[pos:pos + 20]}")
        t = m.group(0)
        pos = m.end()
        if t.isalpha():
            out.append(t)
            cmd, argi = t, 0
        else:
            out.append(float(t))
            argi += 1
    return out


def arc_to_cubics(x1, y1, rx, ry, phi, large, sweep, x2, y2):
    """SVG arc (endpoint form) to cubic Beziers (SVG 1.1 appendix F.6.5)."""
    if (x1, y1) == (x2, y2):
        return []
    if rx == 0 or ry == 0:
        return [(x1, y1, x2, y2, x2, y2)]
    rx, ry = abs(rx), abs(ry)
    cp, sp = math.cos(math.radians(phi)), math.sin(math.radians(phi))
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = cp * dx + sp * dy, -sp * dx + cp * dy
    lam = (x1p ** 2) / (rx ** 2) + (y1p ** 2) / (ry ** 2)
    if lam > 1:
        rx, ry = rx * math.sqrt(lam), ry * math.sqrt(lam)
    num = rx ** 2 * ry ** 2 - rx ** 2 * y1p ** 2 - ry ** 2 * x1p ** 2
    den = rx ** 2 * y1p ** 2 + ry ** 2 * x1p ** 2
    coef = math.sqrt(max(0.0, num / den)) if den else 0.0
    if large == sweep:
        coef = -coef
    cxp, cyp = coef * rx * y1p / ry, -coef * ry * x1p / rx
    cx = cp * cxp - sp * cyp + (x1 + x2) / 2
    cy = sp * cxp + cp * cyp + (y1 + y2) / 2

    def angle(ux, uy, vx, vy):
        a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a

    t1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dt = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not sweep and dt > 0:
        dt -= 2 * math.pi
    elif sweep and dt < 0:
        dt += 2 * math.pi
    segments = max(1, math.ceil(abs(dt) / (math.pi / 2) - 1e-9))
    delta = dt / segments
    k = 4 / 3 * math.tan(delta / 4)
    out = []
    for i in range(segments):
        a1, a2 = t1 + i * delta, t1 + (i + 1) * delta
        c1, s1, c2, s2 = math.cos(a1), math.sin(a1), math.cos(a2), math.sin(a2)
        pts = [(c1 - k * s1, s1 + k * c1), (c2 + k * s2, s2 - k * c2), (c2, s2)]
        mapped = []
        for ex, ey in pts:
            ex, ey = ex * rx, ey * ry
            mapped += [cp * ex - sp * ey + cx, sp * ex + cp * ey + cy]
        out.append(tuple(mapped))
    out[-1] = out[-1][:4] + (x2, y2)  # land exactly on the endpoint
    return out


def normalise(d):
    """Path data -> list of ("M", x, y) / ("L", x, y) / ("C", 6 numbers) / ("Z",), all absolute."""
    toks = tokens(d)
    out = []
    i = 0
    cmd = None
    x = y = sx = sy = 0.0
    last_c2 = None  # last cubic control point, for S
    last_q = None   # last quadratic control point, for T

    def take(n):
        nonlocal i
        vals = toks[i:i + n]
        if len(vals) < n or any(isinstance(v, str) for v in vals):
            sys.exit(f"bad arguments for {cmd} in: {d[:60]}")
        i += n
        return vals

    while i < len(toks):
        if isinstance(toks[i], str):
            cmd = toks[i]
            i += 1
            if cmd in "Zz":
                out.append(("Z",))
                x, y = sx, sy
                last_c2 = last_q = None
                continue
        elif cmd is None:
            sys.exit("path data must start with a command")
        up = cmd.upper()
        rel = cmd.islower()
        ox, oy = (x, y) if rel else (0.0, 0.0)
        if up == "M":
            px, py = take(2)
            x, y = px + ox, py + oy
            sx, sy = x, y
            out.append(("M", x, y))
            cmd = "l" if rel else "L"  # extra pairs after M are lines
            last_c2 = last_q = None
        elif up == "L":
            px, py = take(2)
            x, y = px + ox, py + oy
            out.append(("L", x, y))
            last_c2 = last_q = None
        elif up == "H":
            (px,) = take(1)
            x = px + (x if rel else 0.0)
            out.append(("L", x, y))
            last_c2 = last_q = None
        elif up == "V":
            (py,) = take(1)
            y = py + (y if rel else 0.0)
            out.append(("L", x, y))
            last_c2 = last_q = None
        elif up == "C":
            a = take(6)
            c1 = (a[0] + ox, a[1] + oy)
            c2 = (a[2] + ox, a[3] + oy)
            x, y = a[4] + ox, a[5] + oy
            out.append(("C", *c1, *c2, x, y))
            last_c2, last_q = c2, None
        elif up == "S":
            a = take(4)
            c1 = (2 * x - last_c2[0], 2 * y - last_c2[1]) if last_c2 else (x, y)
            c2 = (a[0] + ox, a[1] + oy)
            x, y = a[2] + ox, a[3] + oy
            out.append(("C", *c1, *c2, x, y))
            last_c2, last_q = c2, None
        elif up in ("Q", "T"):
            if up == "Q":
                a = take(4)
                q = (a[0] + ox, a[1] + oy)
                ex, ey = a[2] + ox, a[3] + oy
            else:
                a = take(2)
                q = (2 * x - last_q[0], 2 * y - last_q[1]) if last_q else (x, y)
                ex, ey = a[0] + ox, a[1] + oy
            c1 = (x + 2 / 3 * (q[0] - x), y + 2 / 3 * (q[1] - y))
            c2 = (ex + 2 / 3 * (q[0] - ex), ey + 2 / 3 * (q[1] - ey))
            out.append(("C", *c1, *c2, ex, ey))
            x, y = ex, ey
            last_c2, last_q = None, q
        elif up == "A":
            rx, ry, phi, large, sweep, px, py = take(7)
            ex, ey = px + ox, py + oy
            for seg in arc_to_cubics(x, y, rx, ry, phi, bool(large), bool(sweep), ex, ey):
                out.append(("C", *seg))
            x, y = ex, ey
            last_c2 = last_q = None
        else:
            sys.exit(f"unsupported command {cmd}")
    return out


def fmt(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def encode(cmds):
    return " ".join(c[0] + (" " + " ".join(fmt(v) for v in c[1:]) if len(c) > 1 else "") for c in cmds)


def path_data(svg_text, label):
    root = ET.fromstring(svg_text)
    parts = []
    for el in root:
        tag = el.tag.split("}")[-1]
        if tag != "path":
            sys.exit(f"{label}: unsupported element <{tag}>; extend generate_icons.py")
        parts.append(encode(normalise(el.attrib["d"])))
    return " ".join(parts)


# ---------------------------------------------------------------- output

def render(names, tar):
    lines = [
        f"// GENERATED by hfps-kit macos/assets/generate_icons.py from @phosphor-icons/core {VERSION} (MIT),",
        "// regular weight. Do not edit: add the name to icons.txt and regenerate.",
        "// swiftlint:disable all",
        "",
        "/// The Phosphor icons this app uses. `pathData` is the outline in Phosphor's 256 x 256 grid,",
        "/// absolute commands only: `M x y`, `L x y`, `C x1 y1 x2 y2 x y`, `Z`. Fill with the non-zero rule.",
        "enum PhosphorIcon: String, CaseIterable, Sendable {",
    ]
    for n in names:
        c = camel(n)
        lines.append(f"    case {c}" if c == n else f'    case {c} = "{n}"')
    lines += ["", "    var pathData: String {", "        switch self {"]
    for n in names:
        try:
            svg = tar.extractfile(f"package/assets/regular/{n}.svg").read().decode()
        except KeyError:
            sys.exit(f"no Phosphor icon regular/{n}.svg (check the name on phosphoricons.com)")
        lines.append(f"        case .{camel(n)}:")
        lines.append(f'            return "{path_data(svg, n)}"')
    lines += ["        }", "    }", "}"]
    return "\n".join(lines) + "\n"


def read_names(path):
    names = []
    for raw in Path(path).read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line and line not in names:
            names.append(line)
    return names


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--names", required=True, help="text file with one Phosphor name per line")
    p.add_argument("--out", required=True, help="output .swift file")
    p.add_argument("--tarball", help=f"local @phosphor-icons/core-{VERSION}.tgz instead of downloading it")
    p.add_argument("--check", action="store_true", help="write nothing; fail if the output is stale")
    args = p.parse_args()

    names = read_names(args.names)
    text = render(names, open_release(args.tarball))
    out = Path(args.out)
    if args.check:
        if not out.exists() or out.read_text() != text:
            print(f"{out} is out of date")
            sys.exit(1)
        print(f"{out} is up to date ({len(names)} icons)")
        return
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(text)
    print(f"wrote {out} ({len(names)} icons)")


if __name__ == "__main__":
    main()
