"""Measure the shipped JS including lazy modules, without bundling them."""

import re
from gzip import compress
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "web"
sizes = {
    file.relative_to(root).as_posix(): len(compress(file.read_bytes(), compresslevel=6))
    for file in root.rglob("*.js")
}
total = sum(sizes.values())
print(sizes, "total gzip bytes", total)
if total >= 30000 or sizes["main.js"] > 12000:
    raise SystemExit("JavaScript budget exceeded")

# The entry point is self-contained. Features load via dynamic import().
if re.search(r"\bimport\s*(?![\s(.])", (root / "main.js").read_text()):
    raise SystemExit("Unexpected eager module import")
if (root / "index.html").read_text().count("<script") != 1:
    raise SystemExit("Only the external entry point is allowed")
