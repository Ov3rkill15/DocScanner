# Design

Sistem visual DocScanner. Sumber kebenaran token: `lib/config/app_theme.dart`.

## Theme

Light & dark (mengikuti sistem). Palet "Ink & Clay".

## Colors

| Role | Token | Hex |
|---|---|---|
| Primary | `AppColors.primary` | `#2B2622` (ink, nyaris hitam-hangat) |
| Primary light (dark-mode primary) | `AppColors.primaryLight` | `#83725F` (taupe) |
| Secondary / share / success | `AppColors.secondary` | `#5C7860` (sage/moss) |
| Accent aksi utama (FAB, scan) | `AppColors.accent2` | `#C1502E` (clay/terracotta) |
| Accent hangat / warning | `AppColors.accent1` | `#D9A441` (ochre) |
| Error / destruktif | `AppColors.error` | `#B33951` |
| BG light / dark | | `#F7F5F2` / `#16140F` |
| Surface light / dark | | `#FFFFFF` / `#211E19` |
| Teks primer light / dark | | `#221E1A` / `#F2ECE3` |
| Teks sekunder light / dark | | `#77695A` / `#A99C8C` |

Strategi: **restrained** — permukaan netral, aksen hanya untuk aksi & status. Splash & branding memakai ink sebagai surface (committed moment). Diganti dari palet navy/teal/orange sebelumnya karena kombinasi itu terlalu umum dipakai template — ink+clay+sage menjaga karakter hangat/rapi tanpa jatuh ke kombinasi generik.

## Typography

Satu keluarga: **Plus Jakarta Sans** (`assets/fonts/`, satu berkas per ketebalan), w400–w800. Skala tetap (bukan fluid): display 32/28, headline 24/20, title 18/16, body 16/14, label 14/12. Letter-spacing display -1.0/-0.5.

## Shape & Spacing

- Radius: xs 8, sm 12, md 16, lg 20 (card), xl 24, xxl 30 (sheet), full pill (button).
- Spacing: 4/8/16/24/32/48.
- Kartu: elevation rendah + shadow lembut (alpha ≤ 0.08 light).

## Tombol

- Tombol utama: pil aksen (terracotta), teks saja. Satu per layar.
- Tombol sekunder: pil dengan isi `track`, tanpa garis tepi.
- Ikon berdiri sendiri, tanpa lingkaran di belakangnya. Jangan menaruh ikon di tombol utama jika teksnya sudah jelas.
- Pilihan aktif (kategori, ukuran, tag): isi `ink`, teks `canvas`. Aksen hanya untuk aksi.
- Switch: jalur sage saat aktif, `handle` saat mati, thumb putih, tanpa garis tepi.
- Tanpa glow, busur dekoratif, atau tombol yang menonjol keluar dari dock.

## Kolom isian

- Tanpa teks contoh di dalam kolom (`hintText`). Yang perlu diisi dijelaskan oleh label atau judulnya, dan pembaca layar mendapat label lewat `Semantics`.

## Logo

`lib/widgets/app_logo.dart` — mark geometris flat (CustomPainter, tanpa asset gambar):
tile ink rounded-square, empat bracket sudut scan putih, lembar dokumen putih dengan lipatan sudut ochre, bar scan sage. Tanpa gradasi/glow. Wordmark: "DocScanner" Plus Jakarta Sans w800.
Icon launcher digenerate dari painter yang sama via `test/tools/render_app_icon_test.dart` → `assets/icon/*.png` → `flutter_launcher_icons`.

## Motion

- Transisi halaman: slide 300 ms easeInOutCubic (routes) — jangan tambah choreography per layar.
- Feedback state: 150–250 ms ease-out.
- Splash (`lib/features/splash/splash_screen.dart`): satu-satunya momen brand — logo fade/scale + sweep garis scan, ±1.4 s, lalu crossfade ke Home. Reduced motion → tampil statis singkat + fade.

## Components

- Dialog & bottom sheet: radius mengikuti token, judul w700.
- FAB: orange, circle, icon scanner — satu-satunya elemen orange besar di layar.
- Tab bar Home: pill container, indikator navy penuh, label putih.
- Empty state: icon dalam lingkaran tint primary + headline + instruksi + CTA nyata.
