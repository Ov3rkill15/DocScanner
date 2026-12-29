#!/usr/bin/env python3
"""Tesseract sebagai pembanding. Pakai: python3 tesseract_acuan.py <folder-halaman> <hasil.json>"""
import json, resource, subprocess, sys, time
from pathlib import Path

pages = []
for f in sorted(Path(sys.argv[1]).glob("*.jpg")):
    t = time.time()
    tsv = subprocess.run(["tesseract", str(f), "-", "-l", "ind+eng", "tsv"], capture_output=True, text=True, check=True).stdout
    ms, lines = (time.time() - t) * 1e3, {}
    for c in (r.split("\t") for r in tsv.splitlines()[1:]):
        if c[0] == "5" and c[11].strip():
            x, y, w, h = map(int, c[6:10])
            l = lines.setdefault(tuple(c[2:5]), [x, y, x + w, y + h, []])
            l[:4] = min(l[0], x), min(l[1], y), max(l[2], x + w), max(l[3], y + h)
            l[4].append(c[11])
    pages.append({"file": f.name, "ms": [ms], "lines": [{"text": " ".join(l[4]), "box": [l[0], l[1], l[2] - l[0], l[3] - l[1]]} for l in lines.values()]})
peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024
Path(sys.argv[2]).write_text(json.dumps({"load_ms": 0, "peak_mb": peak, "pages": pages}))
