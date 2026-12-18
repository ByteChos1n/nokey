"""Import and check the service marks listed in tools/brand_icons.json.

    python3 tools/import_icons.py /path/to/node_modules

- "lobe:<name>" and "si:<slug>" are copied from @lobehub/icons-static-svg@1.107.0 and
  simple-icons@15.22.0 into Web/brands/<id>.svg; simple-icons marks get their published colour.
- {"file": ...} entries are official marks committed in Web/brands. They are the source of truth:
  only their sha256 and format are checked, never rewritten.
- {"icon": ...} entries use a semantic icon from Web/icons.
Offline and repeatable: a second run changes nothing. Everything is read and checked in memory first;
on any problem (missing package or file, wrong version, unsafe artwork, wrong hash, wrong
same-name mark) the script exits with an error and writes nothing.
"""
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import brandkit  # noqa: E402


def main(modules):
    for package, version in brandkit.PACKAGES.items():
        meta = modules / package / "package.json"
        if not meta.exists() or json.loads(meta.read_text()).get("version") != version:
            raise brandkit.BrandError(f"{package}@{version} is required in {modules}")
    si_meta = {}
    for item in json.loads((modules / "simple-icons" / "data" / "simple-icons.json").read_text()):
        slug = item.get("slug") or re.sub(r"[^a-z0-9]", "", item["title"].lower())
        si_meta[slug] = item.get("hex")
    ready = {}
    for pid, ref in brandkit.manifest().items():
        if not isinstance(ref, str):
            continue  # committed marks and icons are checked by resolve() below
        kind, name = ref.split(":", 1)
        if kind == "lobe":
            src = modules / "@lobehub" / "icons-static-svg" / "icons" / f"{name}.svg"
        elif kind == "si":
            src = modules / "simple-icons" / "icons" / f"{name}.svg"
        else:
            raise brandkit.BrandError(f"{pid}: unknown source {ref}")
        if not src.is_file():
            raise brandkit.BrandError(f"{pid}: {ref} not found")
        svg = src.read_text()
        svg = svg.replace(' style="flex:none;line-height:1"', "")
        svg = re.sub(r"<title>.*?</title>", "", svg)
        if kind == "si":
            colour = si_meta.get(name)
            svg = svg.replace("<svg ", f'<svg fill="#{colour}" ' if colour else "<svg ", 1)
        brandkit.check_svg(svg.encode(), f"{pid} ({ref})")
        ready[pid] = svg
    # Check the whole set as it will be after writing; write only once everything passes.
    pending = {f"{pid}.svg": svg.encode() for pid, svg in ready.items()}
    brandkit.resolve(list(brandkit.manifest()), pending)
    changed = [name for name, data in pending.items()
               if not (brandkit.BRANDS / name).exists() or (brandkit.BRANDS / name).read_bytes() != data]
    for name in changed:
        (brandkit.BRANDS / name).write_bytes(pending[name])
    print(f"{len(ready)} imported ({len(changed)} changed), {len(brandkit.manifest()) - len(ready)} committed marks and icons checked")

if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 tools/import_icons.py /path/to/node_modules")
    try:
        main(Path(sys.argv[1]))
    except (brandkit.BrandError, OSError, ValueError) as error:
        sys.exit(f"import_icons: {error}")
