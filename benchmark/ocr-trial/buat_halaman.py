#!/usr/bin/env python3
"""Membuat 12 halaman uji berbahasa Indonesia (semua nama dan angka karangan) beserta kunci jawabannya.

Pakai: python3 buat_halaman.py <folder-hasil>      (butuh Pillow, numpy, dan font Liberation, Carlito, Caladea, Inter, DejaVu)
Halaman dirender kira-kira 12 MP, diberi gangguan foto, lalu dikecilkan ke sisi panjang 2200 piksel
dengan JPEG mutu 88, sama seperti yang dikirim aplikasi ke mesin OCR.
"""
import json, random, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

F = "/usr/share/fonts/"
FONTS = {
    "serif": ("truetype/liberation/LiberationSerif-Regular.ttf", "truetype/liberation/LiberationSerif-Bold.ttf"),
    "sans": ("truetype/liberation/LiberationSans-Regular.ttf", "truetype/liberation/LiberationSans-Bold.ttf"),
    "mono": ("truetype/liberation/LiberationMono-Regular.ttf", "truetype/liberation/LiberationMono-Bold.ttf"),
    "carlito": ("truetype/crosextra/Carlito-Regular.ttf", "truetype/crosextra/Carlito-Bold.ttf"),
    "caladea": ("truetype/crosextra/Caladea-Regular.ttf", "truetype/crosextra/Caladea-Bold.ttf"),
    "inter": ("opentype/inter/Inter-Regular.otf", "opentype/inter/Inter-Bold.otf"),
    "dejavu": ("truetype/dejavu/DejaVuSans.ttf", "truetype/dejavu/DejaVuSans-Bold.ttf"),
}
W, H = 2970, 4200           # A4 pada 360 dpi, 12,5 MP
PT = 360 / 72               # piksel per poin


class Page:
    def __init__(self, font, w=W, h=H, margin=300):
        self.img = Image.new("L", (w, h), 255)
        self.d = ImageDraw.Draw(self.img)
        self.font, self.w, self.h, self.m, self.y = font, w, h, margin, margin
        self.rows = []      # baris visual: potongan teks dan garis tengahnya

    def f(self, pt, bold=False):
        return ImageFont.truetype(F + FONTS[self.font][bold], round(pt * PT))

    def row(self, cells, pt=11, bold=False, lead=1.45, ink=25):
        """cells: [(x, teks, rata)] dalam satu baris; rata l, r, atau c."""
        f = self.f(pt, bold)
        spans = []
        for x, text, al in cells:
            n = f.getlength(text)
            x0 = x if al == "l" else x - n if al == "r" else x - n / 2
            self.d.text((x0, self.y), text, font=f, fill=ink)
            spans.append((x0, x0 + n, text))
        spans.sort()
        asc = f.getbbox("x")
        mid = self.y + (asc[1] + asc[3]) / 2
        self.rows.append({"text": " ".join(s[2] for s in spans), "x0": spans[0][0], "x1": spans[-1][1],
                          "y": mid, "h": asc[3] - asc[1]})
        self.y += pt * PT * lead

    def line(self, text, x=None, al="l", **k):
        self.row([({"l": self.m, "c": self.w / 2, "r": self.w - self.m}[al] if x is None else x, text, al)], **k)

    def para(self, text, pt=11, **k):
        f, cur = self.f(pt), ""
        for word in text.split():
            if f.getlength((cur + " " + word).strip()) > self.w - 2 * self.m:
                self.line(cur, pt=pt, **k); cur = word
            else:
                cur = (cur + " " + word).strip()
        self.line(cur, pt=pt, **k)
        self.y += pt * PT * 0.6

    def rule(self, dash=False):
        y = self.y + 6
        self.d.line((self.m, y, self.w - self.m, y), fill=90, width=4)
        self.y += 40


def letter(font, pt, n):
    p = Page(font)
    p.line("PT MEKAR JAYA NUSANTARA", al="c", pt=pt + 5, bold=True)
    p.line(f"Jalan Kenanga Raya No. {n}7, Kelurahan Sukamaju, Bandung 40{n}15", al="c", pt=pt - 1)
    p.rule(); p.y += 60
    p.row([(p.m, f"Nomor: 0{n}4/MJN/VII/2026", "l"), (p.w - p.m, f"Bandung, {n}2 Juli 2026", "r")], pt=pt)
    p.line("Perihal: Undangan rapat evaluasi kinerja semester pertama", pt=pt); p.y += 60
    for s in ("Kepada Yth.", "Bapak Rangga Wiratmaja, S.E.", "Kepala Bagian Keuangan", "di tempat"):
        p.line(s, pt=pt)
    p.y += 60
    p.para("Dengan hormat,", pt=pt)
    for s in (
        "Sehubungan dengan berakhirnya semester pertama tahun anggaran 2026, kami mengundang Bapak untuk menghadiri rapat evaluasi yang membahas pencapaian target penjualan, penghematan biaya operasional, serta rencana kerja enam bulan berikutnya.",
        f"Rapat akan dilaksanakan pada hari Kamis, tanggal 2{n} Juli 2026, pukul 09.30 sampai dengan 12.00 WIB, bertempat di Ruang Melati lantai {n+1}. Mohon membawa laporan realisasi anggaran, daftar piutang yang belum tertagih, dan catatan kendala di lapangan.",
        f"Apabila Bapak berhalangan hadir, silakan menunjuk seorang wakil dan mengirimkan konfirmasi ke alamat surel sekretariat@mekarjaya.example atau melalui telepon (022) 555-01{n}8 paling lambat dua hari sebelum acara berlangsung.",
        "Demikian undangan ini kami sampaikan. Atas perhatian dan kerja sama yang baik, kami mengucapkan terima kasih.",
    ):
        p.para(s, pt=pt)
    p.y += 60
    for s in ("Hormat kami,", "Direktur Utama", "", "", "Ny. Kartika Ayu Prameswari"):
        if s: p.line(s, x=p.w - 1100, pt=pt)
        else: p.y += 100
    return p


def report(font, pt, english=False):
    p = Page(font)
    if english:
        p.line("Quarterly Maintenance Report", pt=pt + 6, bold=True); p.y += 40
        body = [
            "The inspection team visited fourteen warehouses between March and May 2026. Most of the equipment was found in good condition, although three forklifts and one cooling unit required immediate repair.",
            "Total spending reached 84.6% of the approved budget. The remaining funds will be used to replace worn cables, install better lighting near the loading area, and train new operators.",
            "We recommend a second visit in September. Each site manager should prepare the logbook, the insurance documents, and a list of recent incidents before the team arrives."]
        heads = ["1. Summary", "2. Budget", "3. Next steps"]
    else:
        p.line("LAPORAN KEGIATAN KERJA LAPANGAN", al="c", pt=pt + 5, bold=True); p.y += 40
        body = [
            "Kegiatan ini bertujuan memberikan pengalaman langsung kepada mahasiswa mengenai pengelolaan air bersih di wilayah pedesaan. Pelaksanaannya berlangsung selama empat minggu di Desa Tirtomulyo dan melibatkan delapan belas peserta dari tiga program studi.",
            "Data dikumpulkan melalui wawancara, pengamatan, dan pengukuran debit pada enam titik. Rata-rata debit pada musim kemarau tercatat 2,75 liter per detik, sedangkan kebutuhan warga diperkirakan 3,10 liter per detik sehingga terjadi kekurangan sekitar 11,3%.",
            "Penyebab utama kekurangan tersebut adalah kebocoran pipa, penyumbatan saringan, dan pembagian jadwal yang belum merata. Perbaikan sederhana seperti mengganti sambungan dan membersihkan bak penampung dapat menyelamatkan ribuan liter setiap hari.",
            "Kami menyarankan pembentukan kelompok pengelola yang bertanggung jawab atas iuran, pencatatan, dan pemeliharaan. Pemerintah desa juga perlu menganggarkan biaya penggantian pompa paling lambat pada tahun 2027."]
        heads = ["A. Latar Belakang", "B. Metode dan Hasil", "C. Pembahasan", "D. Saran"]
    for _ in range(2 if english else 1):
        for h, b in zip(heads, body):
            p.line(h, pt=pt + 1, bold=True); p.para(b, pt=pt)
    return p


NAMES = ["Alwan Saputra", "Bunga Citra Maharani", "Dimas Prakoso", "Endah Wulandari", "Farhan Zulkarnain", "Gita Permatasari",
         "Hendra Kusnadi", "Intan Nuraini", "Joko Widagdo", "Kirana Dewanti", "Lukman Hakiki", "Maya Anggraeni", "Nanda Yudhistira",
         "Oktavia Rahmadhani", "Panji Setiabudi", "Qonita Azzahra", "Rizky Firmansyah", "Siti Khoirunnisa", "Taufik Hidayatullah", "Vina Oktaviani"]


def table(font, pt, seed):
    r = random.Random(seed); p = Page(font, margin=220)
    p.line("DAFTAR NILAI SISWA KELAS XI IPA 3", al="c", pt=pt + 4, bold=True)
    p.line("Tahun Pelajaran 2026/2027", al="c", pt=pt); p.y += 50
    xs = [220, 370, 1230, 1680, 2010, 2340, 2750]; top = p.y - 15
    def cells(v): return [(xs[i] + 25, t, "l") for i, t in enumerate(v)]
    lines = [top]
    p.row(cells(["No", "Nama Siswa", "NIS", "Tugas", "Ujian", "Rata-rata"]), pt=pt, bold=True, lead=1.9); lines.append(p.y - 15)
    for i, n in enumerate(NAMES):
        a, b = r.randint(65, 99), r.randint(60, 98)
        p.row(cells([str(i + 1), n, f"2610{r.randint(1000, 9999)}", str(a), str(b), f"{(a + b) / 2:.1f}".replace(".", ",")]), pt=pt, lead=1.9)
        lines.append(p.y - 15)
    for y in lines: p.d.line((xs[0], y, xs[-1], y), fill=60, width=4)
    for x in xs: p.d.line((x, top, x, lines[-1]), fill=60, width=4)
    p.y += 60
    p.line("Wali kelas: Dra. Sulistyowati, M.Pd.", pt=pt)
    return p


def rp(n): return f"{n:,}".replace(",", ".")


def receipt(font, pt, seed):
    r = random.Random(seed); p = Page(font, w=2000, h=4000, margin=150); ink = 85
    k = dict(pt=pt, ink=ink, lead=1.35)
    for s in ("TOKO SUMBER REJEKI", "Jl. Pahlawan No. 88, Semarang", "Telp. 0812-0000-4471"): p.line(s, al="c", **k)
    p.rule()
    p.row([(150, "14/08/2026 17:42", "l"), (1850, "Kasir: Wulan", "r")], **k); p.line(f"No. Nota: TR-{r.randint(10000, 99999)}", **k); p.rule()
    total = 0
    for item in ["BERAS PANDAN 5KG", "MINYAK GORENG 2L", "GULA PASIR 1KG", "TELUR AYAM", "SABUN CUCI 800G", "KOPI BUBUK 165G", "SUSU UHT COKLAT", "TEH CELUP ISI 25", "MIE INSTAN GORENG"]:
        q, c = r.randint(1, 6), r.randint(6, 160) * 500; total += q * c
        p.line(item, **k); p.row([(200, f"{q} x {rp(c)}", "l"), (1850, rp(q * c), "r")], **k)
    p.rule()
    paid = (total // 50000 + 1) * 50000
    for a, b in (("TOTAL", total), ("TUNAI", paid), ("KEMBALI", paid - total)): p.row([(150, a, "l"), (1850, "Rp " + rp(b), "r")], bold=a == "TOTAL", **k)
    p.rule(); p.line("Barang yang sudah dibeli", al="c", **k); p.line("tidak dapat dikembalikan", al="c", **k); p.line("TERIMA KASIH", al="c", **k)
    return p


def form(font, pt, seed):
    r = random.Random(seed); p = Page(font)
    p.line("FORMULIR PENDAFTARAN ANGGOTA KOPERASI", al="c", pt=pt + 4, bold=True); p.line("Isi dengan huruf cetak", al="c", pt=pt - 2); p.y += 80
    name = r.choice(NAMES)
    for a, b in (("Nama lengkap", name), ("NIK", "3200" + "".join(r.choice("0123456789") for _ in range(12))), ("Tempat, tanggal lahir", f"Purwokerto, {r.randint(1, 28)} Februari 19{r.randint(70, 99)}"),
                 ("Jenis kelamin", "Perempuan"), ("Alamat", "Perumahan Griya Asri Blok C2/15"), ("RT/RW", "004/011"), ("Kecamatan", "Karanglewas"), ("Pekerjaan", "Wiraswasta"),
                 ("Nomor telepon", f"0813-0000-{r.randint(1000, 9999)}"), ("Simpanan pokok", "Rp 250.000"), ("Simpanan wajib", "Rp 50.000 per bulan")):
        p.row([(p.m, a, "l"), (1150, ": " + b, "l")], pt=pt, lead=2.0); p.d.line((1170, p.y - 45, p.w - p.m, p.y - 45), fill=140, width=3)
    p.y += 40
    p.para("Saya menyatakan bahwa data di atas benar dan bersedia mematuhi anggaran dasar, anggaran rumah tangga, serta seluruh keputusan rapat anggota.", pt=pt)
    p.row([(p.m, "Petugas penerima", "l"), (p.w - p.m, "Pemohon", "r")], pt=pt); p.y += 260
    p.row([(p.m, "Hasan Basuki", "l"), (p.w - p.m, name, "r")], pt=pt)
    return p


def warp(p, r, level):
    """Sisa perspektif dan miring setelah dipotong: sudut meleset sedikit."""
    w, h, j = p.w, p.h, (0.002, 0.005, 0.009)[level]
    src = [(0, 0), (w, 0), (w, h), (0, h)]
    dst = [(x + r.uniform(-j, j) * w, y + r.uniform(-j, j) * w) for x, y in src]
    def solve(a, b):
        A = [row for (x, y), (u, v) in zip(a, b) for row in ([x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y])]
        return np.linalg.solve(np.array(A, float), np.array([c for q in b for c in q], float))
    img = p.img.transform((w, h), Image.PERSPECTIVE, solve(dst, src), Image.BICUBIC, fillcolor=255)
    c = solve(src, dst)
    fwd = lambda x, y: ((c[0] * x + c[1] * y + c[2]) / (c[6] * x + c[7] * y + 1), (c[3] * x + c[4] * y + c[5]) / (c[6] * x + c[7] * y + 1))
    return img, fwd


def degrade(img, r, level):
    """0 ringan, 1 sedang, 2 berat: buram, cahaya tidak rata, bayangan, derau."""
    img = img.filter(ImageFilter.GaussianBlur((1.5, 3.0, 4.2)[level]))
    a = np.asarray(img, np.float32) / 255; h, w = a.shape
    rng = np.random.default_rng(r.randrange(1 << 30))
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32); yy /= h; xx /= w
    light = 0.95 - (0.08, 0.2, 0.35)[level] * (xx * r.uniform(.4, 1) + yy * r.uniform(.2, .8)) / 1.4
    if level:                                       # tepi bayangan tangan atau ponsel
        edge = xx * r.uniform(.6, 1) + yy * r.uniform(.3, .9) - r.uniform(.55, .85)
        light *= 1 - (0, 0.18, 0.35)[level] / (1 + np.exp(-edge * 45))
    a = (0.06 + 0.94 * a) * light
    a += rng.normal(0, (0.02, 0.05, 0.085)[level], a.shape).astype(np.float32)
    tint = np.array([1.0, 0.985, 0.94], np.float32)
    return Image.fromarray((np.clip(a[..., None] * tint, 0, 1) * 255).astype(np.uint8))


def main(out):
    out.mkdir(parents=True, exist_ok=True)
    pages = [("surat", letter("serif", 11, 1), 0), ("surat", letter("carlito", 11, 2), 1), ("surat", letter("caladea", 9, 3), 2),
             ("laporan", report("inter", 10), 0), ("laporan", report("serif", 12), 2), ("english", report("sans", 11, True), 1),
             ("tabel", table("sans", 11, 7), 0), ("tabel", table("carlito", 10, 8), 1),
             ("struk", receipt("mono", 18, 5), 1), ("struk", receipt("mono", 18, 6), 2),
             ("formulir", form("dejavu", 10, 3), 0), ("formulir", form("sans", 10, 4), 2)]
    truth = []
    for i, (kind, p, level) in enumerate(pages, 1):
        r = random.Random(1000 + i)
        assert p.y < p.h, (kind, p.y)
        img, fwd = warp(p, r, level)
        img = degrade(img, r, level)
        s = 2200 / max(img.size)
        img = img.resize((round(img.width * s), round(img.height * s)), Image.LANCZOS)
        name = f"{i:02d}_{kind}_{('ringan', 'sedang', 'berat')[level]}.jpg"
        img.save(out / name, quality=88)
        rows = [{"text": q["text"], "p0": [v * s for v in fwd(q["x0"], q["y"])], "p1": [v * s for v in fwd(q["x1"], q["y"])], "h": q["h"] * s} for q in p.rows]
        truth.append({"file": name, "rows": rows})
        for turn in (90, 180, 270):                 # untuk uji arah teks; sudut searah jarum jam
            d = out.parent / (out.name + "_putar"); d.mkdir(exist_ok=True)
            img.rotate(-turn, expand=True).save(d / f"{turn:03d}_{name}", quality=88)
    (out / "kunci.json").write_text(json.dumps(truth, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
