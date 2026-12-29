#!/usr/bin/env python3
"""License texts of every Rust crate linked into the Mac app (apple-ffi) or urk (urkey-cli), and of the icons in the app, for the
downloads.

usage: third_party_licenses.py <repo root> <output file> [crate, default apple-ffi]
"""
import json
import pathlib
import subprocess
import sys

root, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
crate = sys.argv[3] if len(sys.argv) > 3 else "apple-ffi"
meta = json.loads(subprocess.check_output(["cargo", "metadata", "--format-version", "1", "--locked"], cwd=root))
packages = {p["id"]: p for p in meta["packages"]}
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
todo = [i for i, p in packages.items() if p["name"] == crate]
seen = set()
while todo:
    i = todo.pop()
    if i not in seen:
        seen.add(i)
        todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]

parts, missing = [], []
for p in sorted((packages[i] for i in seen), key=lambda p: (p["name"], p["version"])):
    if p["source"] is None:
        continue  # our own crates: LICENSE.txt
    folder = pathlib.Path(p["manifest_path"]).parent
    files = sorted(f for f in folder.iterdir() if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE")))
    if not files:
        missing.append(p["name"])
    text = "\n\n".join(f.read_text("utf-8", "replace").strip() for f in files)
    parts.append(f"{'=' * 78}\n{p['name']} {p['version']}\nLicense: {p['license']}\nSource: {p['repository'] or 'https://crates.io/crates/' + p['name']}\n\n{text}\n")
if crate == "apple-ffi":  # the icons of the apps (docs/ux/ui-language.md)
    text = (root / "apps/apple/Shared/Lucide-LICENSE.txt").read_text("utf-8").strip()
    parts.append(f"{'=' * 78}\nLucide icons\nLicense: ISC AND MIT\nSource: https://github.com/lucide-icons/lucide\n\n{text}\n")
out.write_text("UrKey uses these open source packages.\n\n" + "\n".join(parts), "utf-8")
print(f"{len(parts)} packages; no license file in the package itself (named by license id only): {', '.join(missing) or 'none'}")
