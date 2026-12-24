import re
import sys
from pathlib import Path

assets = Path(sys.argv[1])
names = Path(sys.argv[2])
out = Path(sys.argv[3])

WEIGHTS = ["light", "regular", "bold"]


def path_of(weight, icon):
    suffix = "" if weight == "regular" else "-" + weight
    text = (assets / weight / (icon + suffix + ".svg")).read_text()
    body = re.sub(r"^<svg[^>]*>|</svg>\s*$", "", text.strip())
    if re.search(r"<(?!path\b|/)", body):
        raise SystemExit(f"{icon} {weight}: only path elements are taken")
    return " ".join(re.findall(r'\sd="([^"]+)"', body))


rows = [line.rstrip("\n").split("\t") for line in names.read_text().splitlines() if line.strip()]
used = {}
for sf, icon, variant, *_ in rows:
    entry = used.setdefault(icon, {"outline": False, "solid": False})
    entry["solid" if variant == "fill" else "outline"] = True

icons = sorted(used)
index = {icon: n for n, icon in enumerate(icons)}
lines = ["use super::Icon;", "", "pub const ICONS: &[Icon] = &["]
for icon in icons:
    entry = used[icon]
    paths = [path_of(w, icon) if entry["outline"] else "" for w in WEIGHTS]
    solid = path_of("fill", icon) if entry["solid"] else ""
    lines.append("    Icon { light: \"%s\", regular: \"%s\", bold: \"%s\", solid: \"%s\" }," % (paths[0], paths[1], paths[2], solid))
lines += ["];", "", "pub const NAMES: &[(&str, u16, bool)] = &["]
for sf, icon, variant, *_ in sorted(rows):
    lines.append('    ("%s", %d, %s),' % (sf, index[icon], "true" if variant == "fill" else "false"))
lines.append("];")
out.write_text("\n".join(lines) + "\n")
print(len(icons), "icons", len(rows), "names")
