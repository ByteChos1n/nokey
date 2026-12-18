"""Shared checks for service marks: tools/brand_icons.json, Web/brands and Web/icons.

Used by import_icons.py (before writing), package.py (before bundling) and check_brands.py.
Standard library only. Every problem raises BrandError; nothing is guessed or skipped.
"""
import hashlib
import json
import re
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "tools" / "brand_icons.json"
BRANDS = ROOT / "Web" / "brands"
ICONS = ROOT / "Web" / "icons"
PACKAGES = {"@lobehub/icons-static-svg": "1.107.0", "simple-icons": "15.22.0"}
MAX_BYTES = 12_000
MAX_PIXELS = 64

# Same-name marks of other products. Mapping a service to one of these is always an error.
WRONG = {
    "stencil": ["si:stencil"],
    "helmcode": ["si:helm"],
    "yolo-auto": ["si:yolo"],
    "nanogpt": ["si:nano", "lobe:nanobanana"],
    "verda": ["si:verdaccio"],
    "charm-hyper": ["si:hyper", "lobe:hyperbolic"],
    "mistral-rs": ["si:mistralai", "lobe:mistral"],
    "llama-cpp": ["si:ollama", "lobe:ollama", "lobe:llamaindex", "lobe:meta"],
    "koboldcpp": ["si:ollama", "lobe:ollama"],
    "mlx-lm": ["si:apple", "lobe:apple"],
    "coreweave": ["lobe:wandb"],
    "ssh": ["si:gnubash"],
    "tabbyapi": ["lobe:tabby"],
}
# Files that must never be the same picture (a bundled copy of another project's mark).
DISTINCT = [("koboldcpp", "llama-cpp")]
UNSAFE_SVG = re.compile(
    r"<(script|image|use|foreignObject|style|text|a|iframe|animate\w*|set)\b|\bon\w+\s*=|href\s*=|style\s*=|@import|url\((?!#)",
    re.I,
)


class BrandError(ValueError):
    pass


def tile(pid):
    ref = manifest().get(pid)
    return ref.get("tile", "") if isinstance(ref, dict) else ""


def manifest():
    data = json.loads(MANIFEST.read_text())
    return {k: v for k, v in data.items() if not k.startswith("_")}


def check_svg(data, name):
    if len(data) > MAX_BYTES:
        raise BrandError(f"{name}: larger than {MAX_BYTES} bytes")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        raise BrandError(f"{name}: not UTF-8")
    if not re.match(r"\s*<svg\b", text) or not text.rstrip().endswith("</svg>"):
        raise BrandError(f"{name}: not a bare <svg> document")
    if UNSAFE_SVG.search(text):
        raise BrandError(f"{name}: only static shapes are allowed (no script, image, use, text, style or links)")
    box = re.search(r'<svg\b[^>]*\bviewBox="([^"]+)"', text)
    if not box:
        raise BrandError(f"{name}: missing viewBox")
    w, h = (float(x) for x in box.group(1).replace(",", " ").split()[2:4])
    if w <= 0 or h <= 0:
        raise BrandError(f"{name}: empty viewBox")
    return w, h


def decode_png(data, name):
    """Decode an 8-bit RGBA, non-interlaced PNG. Returns (width, height, rows of RGBA bytes)."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise BrandError(f"{name}: not a PNG")
    if len(data) > MAX_BYTES:
        raise BrandError(f"{name}: larger than {MAX_BYTES} bytes")
    pos, idat, header = 8, b"", None
    allowed = {b"IHDR", b"IDAT", b"IEND"}
    while pos < len(data):
        if pos + 8 > len(data):
            raise BrandError(f"{name}: truncated")
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        crc = data[pos + 8 + length:pos + 12 + length]
        if len(body) != length or len(crc) != 4 or zlib.crc32(kind + body) != struct.unpack(">I", crc)[0]:
            raise BrandError(f"{name}: damaged chunk")
        if kind not in allowed:
            raise BrandError(f"{name}: unexpected chunk {kind.decode(errors='replace')} (metadata is stripped)")
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        pos += 12 + length
        if kind == b"IEND":
            break
    if pos != len(data) or not header:
        raise BrandError(f"{name}: trailing or missing data")
    w, h, depth, colour, _, _, interlace = header
    if (depth, colour, interlace) != (8, 6, 0):
        raise BrandError(f"{name}: must be 8-bit RGBA without interlacing")
    if not (8 <= w <= MAX_PIXELS and 8 <= h <= MAX_PIXELS):
        raise BrandError(f"{name}: {w}x{h} is outside 8..{MAX_PIXELS} px")
    raw = zlib.decompress(idat)
    stride = w * 4
    if len(raw) != h * (stride + 1):
        raise BrandError(f"{name}: wrong image size")
    rows, prev = [], bytearray(stride)
    for y in range(h):
        f = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        if f > 4:
            raise BrandError(f"{name}: bad filter")
        for i in range(stride):
            a = line[i - 4] if i >= 4 else 0
            b = prev[i]
            c = prev[i - 4] if i >= 4 else 0
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(bytes(line))
        prev = line
    return w, h, rows


def _rgb(colour):
    m = re.fullmatch(r"#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})", colour)
    named = {"black": "000000", "white": "ffffff"}
    if not m and colour.lower() not in named:
        return None
    h = named.get(colour.lower()) or m.group(1)
    if len(h) == 3:
        h = "".join(ch * 2 for ch in h)
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def _tone(colours):
    """mono: dark and grey only, safe to invert in dark mode. plate: light only, needs a dark tile."""
    if not colours:
        return ""
    lum = [0.2126 * r + 0.7152 * g + 0.0722 * b for r, g, b in colours]
    sat = [max(c) - min(c) for c in colours]
    if all(l <= 0.22 for l in lum) and all(s <= 0.08 for s in sat):
        return "mono"
    if min(lum) > 0.72:
        return "plate"
    return ""


def look(data, name, tile=""):
    """Classes for an <img>: mono (invert in dark mode), plate (dark tile), wide (wordmark).

    tile="dark" records that the owner's artwork is the version made for dark backgrounds.
    """
    if name.endswith(".png"):
        w, h, rows = decode_png(data, name)
        colours = set()
        for row in rows:
            for i in range(0, len(row), 4):
                if row[i + 3] >= 128:
                    colours.add(tuple(round(v / 255, 2) for v in row[i:i + 3]))
        tone = _tone(colours)
    else:
        w, h = check_svg(data, name)
        paints = re.findall(r'(?:fill|stop-color|stroke)="([^"]+)"', data.decode())
        named = [p for p in paints if p not in ("none", "currentColor") and not p.startswith("url(")]
        colours = [_rgb(p) for p in named]
        tone = "" if None in colours else _tone(colours or [(0, 0, 0)])
    if tile == "dark":
        tone = "plate"
    return " ".join(filter(None, [tone, "wide" if w / h >= 1.6 else ""]))


def resolve(ids, pending=None):
    """Check the manifest against the catalog ids. Returns {id: ("mark", file) | ("icon", name)}.

    pending maps Web/brands file names to bytes about to be written; they are checked in place
    of the files on disk, so a caller can validate everything before writing anything.
    """
    pending = pending or {}

    def read(name):
        return pending[name] if name in pending else (BRANDS / name).read_bytes()

    entries = manifest()
    missing = sorted(set(ids) - set(entries))
    extra = sorted(set(entries) - set(ids))
    if missing or extra:
        raise BrandError(f"brand_icons.json does not match the catalog: missing {missing}, unknown {extra}")
    out, used = {}, set()
    for pid in ids:
        ref = entries[pid]
        source = ref if isinstance(ref, str) else ref.get("npm", "")
        for wrong in WRONG.get(pid, []):
            if source == wrong or source.startswith(wrong + "-"):
                raise BrandError(f"{pid}: {source} is another product's mark")
        if isinstance(ref, dict) and "icon" in ref:
            if not (ICONS / f"{ref['icon']}.svg").exists():
                raise BrandError(f"{pid}: icon {ref['icon']} is missing")
            out[pid] = ("icon", ref["icon"])
            continue
        if isinstance(ref, str):
            name = f"{pid}.svg"
        else:
            name = ref["file"]
            for key in ("sha256", "source", "owner", "terms"):
                if not ref.get(key):
                    raise BrandError(f"{pid}: {key} is required")
            if ref.get("tile", "dark") != "dark":
                raise BrandError(f"{pid}: tile can only be \"dark\"")
        path = BRANDS / name
        present = name in pending or (path.is_file() and not path.is_symlink())
        if not re.fullmatch(r"[a-z0-9-]+\.(svg|png)", name) or not present:
            raise BrandError(f"{pid}: {name} is missing")
        data = read(name)
        if isinstance(ref, dict) and hashlib.sha256(data).hexdigest() != ref["sha256"]:
            raise BrandError(f"{pid}: {name} does not match its recorded sha256")
        look(data, name, ref.get("tile", "") if isinstance(ref, dict) else "")  # decodes and checks
        out[pid] = ("mark", name)
        used.add(name)
    for a, b in DISTINCT:
        if a in out and b in out and out[a][0] == "mark" and out[b][0] == "mark":
            if read(out[a][1]) == read(out[b][1]):
                raise BrandError(f"{a} and {b} must not share a picture")
    files = {p.name for p in BRANDS.iterdir()} | set(pending)
    stray = sorted(n for n in files if not n.startswith("LICENSE") and n not in used)
    if stray:
        raise BrandError(f"Web/brands has files no service uses: {stray}")
    return out
