"""Bundle the same offline UI for a static demo and the macOS WKWebView."""
import base64
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
dist = root / "dist"
web = root / "Web"
binary = Path(sys.argv[1])
catalog = json.loads(subprocess.check_output([str(binary), "--catalog"]))
icons = {}


def b64(data):
    return base64.b64encode(data).decode("ascii")


def digest(text):
    return b64(hashlib.sha256(text.encode()).digest())


sys.path.insert(0, str(root / "tools"))
import brandkit  # noqa: E402

# Every catalog service must resolve to a checked mark or a semantic icon: no silent lettermarks.
marks, brands, looks, glyphs = {}, {}, {}, {}
for pid, (kind, name) in brandkit.resolve([service["id"] for service in catalog]).items():
    if kind == "icon":
        glyphs[pid] = name
        continue
    key = name.rsplit(".", 1)[0]
    if key not in marks:  # shared marks are bundled once
        data = (web / "brands" / name).read_bytes()
        mime = "image/png" if name.endswith(".png") else "image/svg+xml"
        marks[key] = f"data:{mime};base64," + b64(data)
        if brandkit.look(data, name, brandkit.tile(pid)):
            looks[key] = brandkit.look(data, name, brandkit.tile(pid))
    brands[pid] = key

for path in sorted((web / "icons").glob("*.svg")):
    raw = path.read_text()
    content = re.search(r"<svg[^>]*>(.*)</svg>", raw, re.S)[1].strip()
    if re.search(r"<(script|image|foreignObject)|\bon\w+=|href=", content, re.I):
        raise ValueError("Only static vector shapes are allowed")
    icons[path.stem] = re.sub(r"\s+", " ", content)

payload = json.dumps(dict(catalog=catalog, marks=marks, brands=brands, looks=looks, glyphs=glyphs, icons=icons),
                     ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
script = (web / "app.js").read_text().replace("__BUNDLE__", payload)
style = (web / "app.css").read_text()
policy = ("default-src 'none'; base-uri 'none'; object-src 'none'; connect-src 'none'; "
          "frame-src 'none'; form-action 'none'; img-src data:; "
          f"style-src 'sha256-{digest(style)}'; script-src 'sha256-{digest(script)}'")
# The wordmark is inlined as plain paths so it inherits currentColor in both themes.
wordmark = "".join(re.findall(r"<path[^>]*/>", (web / "wordmark.svg").read_text()))
for art in ["mark.svg", "mark-16.svg", "wordmark.svg", "appicon.svg"]:
    if re.search(r"<(script|image|foreignObject)|\bon\w+=|href=|style=", (web / art).read_text(), re.I):
        raise ValueError("Only static brand artwork is allowed")
page = (web / "index.html").read_text().replace("__POLICY__", policy).replace(
    "__LOGO__", b64((web / "mark.svg").read_bytes())).replace(
    "__FAVICON__", b64((web / "mark-16.svg").read_bytes())).replace("__WORDMARK__", wordmark).replace(
    "__STYLE__", style).replace("__SCRIPT__", script)
if "</script" in script.lower() or "__BUNDLE__" in page:
    raise ValueError("Invalid script bundle")

# The project's own MIT licence travels with every copy of the page and the app, ahead of the
# third-party notices. Brand marks keep their own terms and are not covered by it.
own = (root / "LICENSE").read_text()
if "MIT License" not in own or "Copyright (c)" not in own:
    raise ValueError("LICENSE must hold the MIT licence text")
licenses = "\n".join([
    "nokey — project code:\n" + own,
    "Third-party artwork and icons, under their own terms (not covered by the MIT licence above):",
    *(path.read_text() for path in [*sorted((web / "brands").glob("LICENSE*")), web / "icons" / "LICENSE"])])
page = page.replace("</body>", "<!-- " + licenses.replace("--", "—") + " -->\n</body>")
dist.mkdir(exist_ok=True)
(dist / "nokey.html").write_text(page)
app = dist / "nokey.app" / "Contents"
(app / "Resources").mkdir(exist_ok=True, parents=True)
(app / "MacOS").mkdir(exist_ok=True, parents=True)
(app / "Resources" / "nokey.html").write_text(page)
(app / "Resources" / "LICENSE").write_text(own)
executable = app / "MacOS" / "nokey"
shutil.copy2(binary, executable)
# SwiftPM may include local source and object paths in its debug symbol map.
# Remove that map from the packaged copy before signing. Keep the build intact.
private_paths = (str(Path.home()).encode() + b"/", str(root).encode() + b"/")
if any(marker in executable.read_bytes() for marker in private_paths):
    subprocess.run(["xcrun", "strip", "-S", str(executable)], check=True)
if any(marker in executable.read_bytes() for marker in private_paths):
    raise ValueError("Local paths remain in the packaged executable")
info = dict(CFBundleIdentifier="local.nokey.desktop", CFBundleName="nokey", CFBundleDisplayName="nokey",
            CFBundleExecutable="nokey", CFBundleShortVersionString="0.5.0",
            CFBundleVersion="1", CFBundlePackageType="APPL", NSHighResolutionCapable=True,
            NSPrincipalClass="NSApplication", CFBundleDevelopmentRegion="zh-Hans",
            LSMinimumSystemVersion="13.0", NSAppTransportSecurity={"NSAllowsArbitraryLoads": False})
with tempfile.TemporaryDirectory() as tmp:
    iconset = Path(tmp) / "nokey.iconset"
    iconset.mkdir()
    for size in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            pixels = str(size * scale)
            suffix = "@2x" if scale == 2 else ""
            output = iconset / f"icon_{size}x{size}{suffix}.png"
            subprocess.run(["sips", "-s", "format", "png", "-z", pixels, pixels, str(web / "appicon.svg"),
                            "--out", str(output)], stdout=subprocess.DEVNULL, check=True)
    subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(app / "Resources/nokey.icns")], check=True)
    info["CFBundleIconFile"] = "nokey.icns"
(app / "Info.plist").write_bytes(plistlib.dumps(info))
