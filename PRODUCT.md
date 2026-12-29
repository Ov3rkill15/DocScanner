# Product

## Register

product

## Users

Pengguna Android (utamanya pemilik proyek, Muhamad Alwan Suryadi) yang perlu memindai dokumen fisik — tugas kuliah/kantor, KTP, nota — lalu merapikan, menggabungkan, dan membagikannya sebagai PDF/gambar. Konteks pemakaian: cepat, satu tangan, sering di tempat umum. Bahasa UI: Indonesia.

## Product Purpose

DocScanner: scanner dokumen Android (kamera sendiri, ML Kit sebagai cadangan) dengan editor (filter, crop, rotate, reorder), tanda tangan, kompresi, dan ekspor PDF/gambar ke folder Download. Sukses = dari buka app sampai PDF terbagikan dalam hitungan detik, tanpa langkah membingungkan.

## Brand Personality

Rapi, hangat, sigap. Utility yang terasa dirawat — bukan clone CamScanner yang penuh iklan, bukan juga tool dingin tanpa karakter. Warna ink & clay (ink hangat/sage/ochre/terracotta) memberi kehangatan; strukturnya tetap tenang dan fungsional.

## Anti-references

- Logo/icon "AI-generated generik": glow, gradasi lembek, dokumen + garis scan literal tanpa karakter.
- CamScanner-style clutter: badge promo, banner, tombol berdesakan.
- Motion dekoratif yang memperlambat alur scan.

## Design Principles

1. **Scan dulu, hias belakangan** — jalur utama (buka → scan → simpan/bagikan) tidak boleh bertambah langkah demi estetika.
2. **Satu kosakata komponen** — tombol, dialog, bottom sheet, dan chip memakai bentuk & radius yang sama di semua layar (token di `app_theme.dart`).
3. **Aksen = status/aksi, bukan dekorasi** — orange untuk aksi utama (FAB/scan), teal untuk share/sukses, merah untuk destruktif.
4. **Motion menyampaikan state** — 150–250 ms, ease-out; splash adalah satu-satunya momen "brand", selebihnya fungsional.
5. **Empty state mengajari** — layar kosong menunjukkan langkah berikutnya, bukan sekadar "belum ada data".

## Accessibility & Inclusion

- Kontras teks body ≥ 4.5:1 di light & dark mode.
- Hormati `MediaQuery.disableAnimations` (reduced motion): splash & transisi jatuh ke crossfade singkat.
- Target sentuh ≥ 48dp; ikon aksi selalu ber-tooltip.
