#!/usr/bin/env python3
"""Flatten Branding/AppIcon.icon into a 1024x1024 PNG for xtool.

xtool's `iconPath` takes a single PNG and cannot compile Icon Composer
.icon bundles (that needs Apple's actool, which only runs on macOS).
This script approximates what icon.json describes:

  - fill: vertical linear gradient (display-p3 greys, near-neutral,
    so the values are used as sRGB unchanged)
  - layer: Assets/icon.png at scale 0.75, centred
  - group shadow: "neutral", opacity 0.5 (a soft drop shadow)

Not reproduced: Liquid Glass translucency (0.3) and specular highlights,
which iOS renders live for compiled .icon files only.

Output is opaque RGB (no alpha), as Apple requires for app icons.
Standard library only. Usage:
    python3 -I Branding/make-app-icon.py [out.png]
"""
import json
import struct
import sys
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ICON_DIR = HERE / "AppIcon.icon"
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE.parent / "Resources" / "AppIcon.png"
SIZE = 1024

# Shadow look (Icon Composer's exact "neutral" shadow isn't documented).
SHADOW_BLUR = 18      # px, box-blur radius (3 passes ~ gaussian)
SHADOW_OFFSET_Y = 14  # px, downward


def read_png_rgba(path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos, idat = 8, bytearray()
    while pos < len(data):
        length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if ctype == b"IHDR":
            w, h, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", body)
            assert depth == 8 and color == 6 and interlace == 0, "need 8-bit RGBA, non-interlaced"
        elif ctype == b"IDAT":
            idat += body
        pos += 12 + length
    raw = zlib.decompress(bytes(idat))
    bpp, stride = 4, w * 4
    out = bytearray(h * stride)
    prev = bytearray(stride)
    i = 0
    for y in range(h):
        ft = raw[i]; i += 1
        line = bytearray(raw[i:i + stride]); i += stride
        if ft == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 255
        elif ft == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif ft == 3:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif ft == 4:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        out[y * stride:(y + 1) * stride] = line
        prev = line
    return w, h, out


def box_weights(src_len, dst_len):
    """Area-average weights for resampling src_len -> dst_len."""
    scale = src_len / dst_len
    table = []
    for d in range(dst_len):
        lo, hi = d * scale, (d + 1) * scale
        taps, s = [], int(lo)
        while s < hi and s < src_len:
            wgt = min(hi, s + 1) - max(lo, s)
            if wgt > 0:
                taps.append((s, wgt / scale))
            s += 1
        table.append(taps)
    return table


def resample_premultiplied(w, h, rgba, dw, dh):
    """Returns 4 float planes (premultiplied r, g, b and alpha), dw x dh."""
    planes = [[0.0] * (w * h) for _ in range(4)]
    for i in range(w * h):
        a = rgba[4 * i + 3] / 255.0
        planes[0][i] = rgba[4 * i] / 255.0 * a
        planes[1][i] = rgba[4 * i + 1] / 255.0 * a
        planes[2][i] = rgba[4 * i + 2] / 255.0 * a
        planes[3][i] = a
    hx, hy = box_weights(w, dw), box_weights(h, dh)
    result = []
    for p in planes:
        tmp = [0.0] * (dw * h)
        for y in range(h):
            row = y * w
            for x, taps in enumerate(hx):
                tmp[y * dw + x] = sum(p[row + s] * wt for s, wt in taps)
        out = [0.0] * (dw * dh)
        for y, taps in enumerate(hy):
            for x in range(dw):
                out[y * dw + x] = sum(tmp[s * dw + x] * wt for s, wt in taps)
        result.append(out)
    return result


def box_blur(plane, n, radius, passes=3):
    for _ in range(passes):
        for horizontal in (True, False):
            src, dst = plane, [0.0] * (n * n)
            for line in range(n):
                idx = (lambda k: line * n + k) if horizontal else (lambda k: k * n + line)
                acc, span = 0.0, 2 * radius + 1
                for k in range(-radius, radius + 1):
                    if 0 <= k < n:
                        acc += src[idx(k)]
                for k in range(n):
                    dst[idx(k)] = acc / span
                    add, sub = k + radius + 1, k - radius
                    if add < n:
                        acc += src[idx(add)]
                    if sub >= 0:
                        acc -= src[idx(sub)]
            plane = dst
    return plane


def p3_grey(spec):
    # "display-p3:r,g,b,a" -> 0..1 floats (near-neutral greys: P3 ~= sRGB)
    return [float(v) for v in spec.split(":")[1].split(",")[:3]]


def write_png_rgb(path, n, rgb):
    raw = bytearray()
    for y in range(n):
        raw.append(0)
        raw += rgb[y * n * 3:(y + 1) * n * 3]

    def chunk(t, body):
        c = struct.pack(">I", len(body)) + t + body
        return c + struct.pack(">I", zlib.crc32(t + body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0))
    png += chunk(b"sRGB", b"\x00") + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def main():
    spec = json.loads((ICON_DIR / "icon.json").read_text())
    top, bottom = (p3_grey(c) for c in spec["fill"]["linear-gradient"])
    group = spec["groups"][0]
    layer = group["layers"][0]
    scale = layer["position"]["scale"]
    tx, ty = layer["position"]["translation-in-points"]
    shadow_opacity = group.get("shadow", {}).get("opacity", 0.0)

    w, h, rgba = read_png_rgba(ICON_DIR / "Assets" / layer["image-name"])
    # Icon Composer places the image at its pixel size in points on the
    # 1024 pt canvas, then applies `scale`.
    dw, dh = round(w * scale), round(h * scale)
    print(f"layer {w}x{h} -> {dw}x{dh}, shadow {shadow_opacity}")
    lr, lg, lb, la = resample_premultiplied(w, h, rgba, dw, dh)

    ox = (SIZE - dw) // 2 + round(tx)
    oy = (SIZE - dh) // 2 + round(ty)

    # Layer alpha on the full canvas (clipped), for the shadow.
    canvas_a = [0.0] * (SIZE * SIZE)
    for y in range(dh):
        cy = y + oy
        if 0 <= cy < SIZE:
            for x in range(dw):
                cx = x + ox
                if 0 <= cx < SIZE:
                    canvas_a[cy * SIZE + cx] = la[y * dw + x]
    shadow = box_blur(canvas_a, SIZE, SHADOW_BLUR) if shadow_opacity else None

    rgb = bytearray(SIZE * SIZE * 3)
    for y in range(SIZE):
        t = y / (SIZE - 1)
        bg = [top[c] + (bottom[c] - top[c]) * t for c in range(3)]
        for x in range(SIZE):
            px = list(bg)
            if shadow:
                sy = y - SHADOW_OFFSET_Y
                sa = shadow[sy * SIZE + x] * shadow_opacity if 0 <= sy < SIZE else 0.0
                px = [v * (1 - sa) for v in px]
            ly, lx = y - oy, x - ox
            if 0 <= ly < dh and 0 <= lx < dw:
                k = ly * dw + lx
                a = la[k]
                px = [lr[k] + px[0] * (1 - a), lg[k] + px[1] * (1 - a), lb[k] + px[2] * (1 - a)]
            o = (y * SIZE + x) * 3
            rgb[o:o + 3] = bytes(max(0, min(255, round(v * 255))) for v in px)

    write_png_rgb(OUT, SIZE, rgb)
    print(f"wrote {OUT}")


if __name__ == "__main__":
    main()
