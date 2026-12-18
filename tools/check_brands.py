"""Offline checks for the service marks. Standard library only; touches only temporary copies.

    python3 tools/check_brands.py [path/to/nokey-binary] [path/to/dist/nokey.html]

Covers: every catalog service resolves to a decodable mark or a semantic icon; recorded hashes;
same-name marks of other products are refused; the importer writes nothing when anything is
wrong; the bundled page carries the marks inline with no network or tracking references.
"""
import base64
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "tools"))
import brandkit  # noqa: E402

binary = Path(sys.argv[1]) if len(sys.argv) > 1 else root / ".build" / "release" / "nokey"
page = Path(sys.argv[2]) if len(sys.argv) > 2 else root / "dist" / "nokey.html"
# The catalog comes from the binary, or from the built page in a source archive without .build.
bundle = None
if page.exists():
    found = re.search(r"const \{ catalog, marks, brands, looks, glyphs, icons \} = (\{.*?\});\n", page.read_text(), re.S)
    assert found, f"{page} has no bundle"
    bundle = json.loads(found.group(1))
ids = None
if len(sys.argv) > 1 or binary.exists():
    ids = [s["id"] for s in json.loads(subprocess.check_output([str(binary), "--catalog"]))]
if bundle:
    from_page = [s["id"] for s in bundle["catalog"]]
    assert ids is None or ids == from_page, "the built page is older than the binary: run ./tools/build.sh"
    ids = from_page
if ids is None:
    sys.exit("check_brands: no catalog: run ./tools/build.sh first")
assert len(ids) == 164, len(ids)


def fails(fn, text):
    try:
        fn()
    except brandkit.BrandError as error:
        assert text in str(error), (text, str(error))
        return
    raise AssertionError("expected a failure: " + text)


# 1. Every service has its own checked picture; nothing falls back to a lettermark.
resolved = brandkit.resolve(ids)
kinds = {}
for pid, (kind, name) in resolved.items():
    kinds.setdefault(kind, []).append(pid)
assert kinds["icon"] == ["ssh"], kinds["icon"]
assert len(kinds["mark"]) == 163
entries = brandkit.manifest()
for pid, ref in entries.items():
    if isinstance(ref, dict) and "file" in ref:
        data = (brandkit.BRANDS / ref["file"]).read_bytes()
        assert hashlib.sha256(data).hexdigest() == ref["sha256"], pid
        assert ref["source"].startswith("https://"), pid
        if ref["source"].startswith("https://raw.githubusercontent.com/"):
            assert re.search(r"/[0-9a-f]{40}/", ref["source"]), f"{pid}: GitHub source must be pinned to a commit"
        brandkit.look(data, ref["file"], ref.get("tile", ""))
        if ref["file"].endswith(".png"):  # sharp at 28 px on 2x screens; never upscaled from a small favicon
            w, h, _ = brandkit.decode_png(data, ref["file"])
            assert max(w, h) >= 56, f"{pid}: {ref['file']} is {w}x{h}, the long side needs at least 56 px"
# Shared pictures are intended, and only these.
by_file = {}
for pid, (kind, name) in resolved.items():
    if kind == "mark":
        by_file.setdefault(name, []).append(pid)
shared = sorted(sorted(v) for v in by_file.values() if len(v) > 1)
assert shared == [["coralbricks", "coralbricks-subscription"], ["local", "web"],
                  ["singularityapi-dev", "singularityapi-tech"]], shared
assert entries["tabbyapi"]["source"].startswith("https://avatars.githubusercontent.com/u/"), "TabbyAPI uses its maintainer's GitHub organisation mark"
assert all("tabbyapi.com" not in ref.get("source", "") for ref in entries.values() if isinstance(ref, dict))
assert entries["coreweave"]["file"] == "coreweave.png"
assert "CC BY-NC-ND 4.0" in entries["sglang"]["terms"] and "issues/10698" in entries["sglang"]["terms"]
assert entries["singularityapi-dev"]["source"] == entries["singularityapi-tech"]["source"]
assert all(f"{site}/favicon.ico" in entries[f"singularityapi-{site.rsplit('.', 1)[1]}"]["changes"]
           for site in ("https://www.singularityapi.dev", "https://www.singularityapi.tech"))

# 2. Same-name marks of other products are refused, and so are copies of another project's mark.
real = brandkit.MANIFEST.read_text()
with tempfile.TemporaryDirectory() as tmp:
    fake = Path(tmp) / "brand_icons.json"
    brandkit.MANIFEST = fake
    try:
        for pid, wrong in [("stencil", "si:stencil"), ("helmcode", "si:helm"), ("yolo-auto", "si:yolo"),
                           ("nanogpt", "si:nano"), ("mistral-rs", "lobe:mistral-color"),
                           ("llama-cpp", "lobe:ollama"), ("coreweave", "lobe:wandb-color"), ("ssh", "si:gnubash"),
                           ("charm-hyper", "lobe:hyperbolic-color"), ("mlx-lm", "lobe:apple")]:
            data = json.loads(real)
            data[pid] = wrong
            fake.write_text(json.dumps(data))
            fails(lambda: brandkit.resolve(ids), "another product's mark")
        data = json.loads(real)
        data["koboldcpp"] = dict(data["llama-cpp"])
        fake.write_text(json.dumps(data))
        fails(lambda: brandkit.resolve(ids), "must not share a picture")
        data = json.loads(real)
        del data["amap"]
        fake.write_text(json.dumps(data))
        fails(lambda: brandkit.resolve(ids), "missing ['amap']")
        data = json.loads(real)
        data["synthetic"]["sha256"] = "0" * 64
        fake.write_text(json.dumps(data))
        fails(lambda: brandkit.resolve(ids), "sha256")
    finally:
        brandkit.MANIFEST = Path(brandkit.ROOT / "tools" / "brand_icons.json")

# 3. Unsafe or broken artwork is refused.
for bad in [b'<svg viewBox="0 0 1 1"><script/></svg>', b'<svg viewBox="0 0 1 1"><image href="x"/></svg>',
            b'<svg viewBox="0 0 1 1"><use href="#a"/></svg>', b'<svg viewBox="0 0 1 1"><style>a{}</style></svg>',
            b'<svg viewBox="0 0 1 1"><path fill="url(https://x.example/a)"/></svg>', b'<svg><path/></svg>',
            b'<svg viewBox="0 0 1 1"><text>A</text></svg>']:
    fails(lambda: brandkit.check_svg(bad, "bad.svg"), "")
png = (brandkit.BRANDS / "amap.png").read_bytes()
fails(lambda: brandkit.decode_png(png[:-20], "cut.png"), "")
fails(lambda: brandkit.decode_png(png[:40] + bytes([png[40] ^ 1]) + png[41:], "flip.png"), "damaged")

# 4. The importer checks everything in memory and writes nothing when one thing is wrong.
def importer_run(mutate):
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        shutil.copytree(root / "tools", tmp / "tools", ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copytree(root / "Web" / "brands", tmp / "Web" / "brands")
        shutil.copytree(root / "Web" / "icons", tmp / "Web" / "icons")
        modules = tmp / "node_modules"
        lobe = modules / "@lobehub" / "icons-static-svg"
        si = modules / "simple-icons"
        (lobe / "icons").mkdir(parents=True)
        (si / "icons").mkdir(parents=True)
        (si / "data").mkdir()
        (lobe / "package.json").write_text(json.dumps({"version": "1.107.0"}))
        (si / "package.json").write_text(json.dumps({"version": "15.22.0"}))
        hexes = []
        for pid, ref in brandkit.manifest().items():
            if isinstance(ref, str):
                kind, name = ref.split(":", 1)
                body = (root / "Web" / "brands" / f"{pid}.svg").read_text()
                if kind == "si":
                    colour = re.match(r'<svg fill="#([0-9A-Fa-f]{6})" ', body)
                    body = body.replace(colour.group(0), "<svg ", 1) if colour else body
                    hexes.append({"title": name, "slug": name, "hex": colour.group(1) if colour else None})
                (lobe / "icons" if kind == "lobe" else si / "icons").joinpath(f"{name}.svg").write_text(body)
        (si / "data" / "simple-icons.json").write_text(json.dumps(hexes))
        mutate(tmp, modules)
        before = {p.name: p.read_bytes() for p in (tmp / "Web" / "brands").iterdir()}
        run = subprocess.run([sys.executable, str(tmp / "tools" / "import_icons.py"), str(modules)],
                             capture_output=True, text=True)
        after = {p.name: p.read_bytes() for p in (tmp / "Web" / "brands").iterdir()}
        return run, before, after


run, before, after = importer_run(lambda tmp, modules: None)
assert run.returncode == 0 and before == after, run.stderr  # a clean run is a no-op
icon = lambda modules: next((modules / "@lobehub/icons-static-svg/icons").iterdir())  # noqa: E731
for label, mutate in [
    ("missing source", lambda tmp, m: icon(m).unlink()),
    ("unsafe source", lambda tmp, m: icon(m).write_text('<svg viewBox="0 0 1 1"><script/></svg>')),
    ("other version", lambda tmp, m: (m / "simple-icons/package.json").write_text('{"version": "16.0.0"}')),
    ("tampered committed mark", lambda tmp, m: (tmp / "Web/brands/otari.svg").write_text(
        (tmp / "Web/brands/otari.svg").read_text().replace("#0098A4", "#0098A5"))),
    ("stray file", lambda tmp, m: (tmp / "Web/brands/leftover.svg").write_text('<svg viewBox="0 0 1 1"/>')),
]:
    # A changed source would rewrite at least one file if the importer wrote before checking.
    def both(tmp, m, mutate=mutate):
        first = sorted((m / "@lobehub/icons-static-svg/icons").iterdir())[-1]
        first.write_text(first.read_text().replace("<svg ", '<svg data-changed="1" ', 1))
        mutate(tmp, m)
    run, before, after = importer_run(both)
    assert run.returncode != 0, label
    assert before == after, f"{label}: the importer wrote files before failing"

# 5. The built page carries every mark inline; nothing points at the network or tracks.
if bundle:
    for pid, (kind, name) in resolved.items():  # the page carries exactly the checked files
        if kind == "mark":
            embedded = base64.b64decode(bundle["marks"][bundle["brands"][pid]].split(",", 1)[1])
            assert embedded == (brandkit.BRANDS / name).read_bytes(), f"{pid}: bundled mark differs from {name}"
    assert sorted(bundle["brands"]) == sorted(set(ids) - {"ssh"}) and bundle["glyphs"] == {"ssh": "server"}
    for key, uri in bundle["marks"].items():
        head, data = uri.split(",", 1)
        raw = base64.b64decode(data)
        assert head in ("data:image/svg+xml;base64", "data:image/png;base64"), key
        if head.endswith("png;base64"):
            brandkit.decode_png(raw, key)
        else:
            urls = set(re.findall(rb"https?://[^\"' )]+", raw))
            assert urls <= {b"http://www.w3.org/2000/svg", b"http://www.w3.org/1999/xlink"}, (key, urls)
    assert set(bundle["looks"]) <= set(bundle["marks"])
    assert "mono" not in bundle["looks"].get("sakana", "") and bundle["looks"].get("modal") == "plate"
    assert bundle["looks"].get("mlx-lm") == "plate wide"
print("brands OK — 164 services: 163 checked marks (121 from npm packages, 42 pinned to their sources) and 1 semantic icon; "
      "hashes, pinned sources, same-name refusals, unsafe artwork, all-or-nothing import, inline bundle")
