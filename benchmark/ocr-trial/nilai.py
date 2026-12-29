#!/usr/bin/env python3
"""Menilai hasil OCR terhadap kunci. Pakai: python3 nilai.py <kunci.json> <hasil.json>...

Tiap kotak hasil dipasangkan ke baris kunci terdekat menurut letaknya, lalu diurutkan dari kiri.
Jadi yang dinilai adalah pembacaan dan letak baris, bukan urutan baca antar kolom.
"""
import json, statistics as st, sys


def dist(a, b):
    prev = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        cur = [i]
        for j, y in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[-1] + 1, prev[j - 1] + (x != y)))
        prev = cur
    return prev[-1]


def score(rows, lines):
    got = [[] for _ in rows]; extra = []; off = []
    for l in lines:
        x, y, w, h = l["box"]; cx, cy = x + w / 2, y + h / 2
        def gap(r):
            (x0, y0), (x1, y1) = r["p0"], r["p1"]
            return abs(cy - (y0 + (y1 - y0) * (cx - x0) / max(x1 - x0, 1)))
        i = min(range(len(rows)), key=lambda k: gap(rows[k]))
        if gap(rows[i]) < 1.8 * rows[i]["h"]:
            got[i].append((x, l["text"]))
            off.append(gap(rows[i]) / rows[i]["h"])
        else:
            extra.append(l["text"])
    ce = cn = we = wn = nospace = nn = found = num = numok = 0
    for r, g in zip(rows, got):
        t, o = " ".join(r["text"].split()), " ".join(" ".join(s for _, s in sorted(g)).split())
        ce += dist(t, o); cn += len(t); we += dist(t.split(), o.split()); wn += len(t.split())
        a, b = t.replace(" ", ""), o.replace(" ", ""); nospace += dist(a, b); nn += len(a); found += bool(g)
        have = o.split()
        for w in t.split():             # kata berisi angka yang terbaca persis
            if any(c.isdigit() for c in w):
                num += 1
                if w in have: numok += 1; have.remove(w)
    for s in extra: ce += len(s); we += len(s.split()); nospace += len(s.replace(" ", ""))
    return dict(ce=ce, cn=cn, we=we, wn=wn, ns=nospace, nn=nn, found=found, rows=len(rows), num=num, numok=numok)


truth = {p["file"]: p["rows"] for p in json.load(open(sys.argv[1]))}
for path in sys.argv[2:]:
    res = json.load(open(path)); per = {p["file"]: score(truth[p["file"]], p["lines"]) for p in res["pages"]}
    def tot(sel):
        s = [v for k, v in per.items() if sel in k]; a = lambda n: sum(v[n] for v in s)
        return f"CER {100*a('ce')/a('cn'):.2f}% WER {100*a('we')/a('wn'):.2f}% tanpa-spasi {100*a('ns')/a('nn'):.2f}% angka benar {100*a('numok')/a('num'):.1f}% baris {a('found')}/{a('rows')}"
    ms = [st.median(p["ms"]) for p in res["pages"]]
    print(f"\n{path}\n  semua  {tot('.jpg')}\n  ringan {tot('ringan')}\n  sedang {tot('sedang')}\n  berat  {tot('berat')}")
    first = st.median(p["ms"][0] for p in res["pages"])
    print(f"  waktu bacaan pertama tiap halaman {first:.0f} ms")
    print(f"  waktu median {st.median(ms):.0f} ms, terlama {max(ms):.0f} ms; muat {res['load_ms']:.0f} ms; memori puncak {res['peak_mb']:.0f} MB")
    print("  CER per halaman: " + ", ".join(f"{k[:2]} {100*v['ce']/v['cn']:.1f}" for k, v in per.items()))
