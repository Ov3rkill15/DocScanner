# Uji coba OCR di Rust sebagai calon pengganti ML Kit (B7)

29 Desember 2026. Tidak ada yang diubah di aplikasi.

## Kesimpulan

**Jangan ganti ML Kit sekarang, tetapi calonnya layak diuji di HP.** Model PP-OCRv6 dari PaddleOCR, yang dijalankan dari Rust, membaca halaman buatan yang terang dan yang agak buram hampir tanpa salah. Semua proses terjadi di perangkat. Data pemakaian ML Kit (S-04) sudah tertahan sejak izin internet dibuang dari aplikasi, jadi alasan itu tidak lagi mendesak.

Yang belum diketahui adalah apakah hasilnya sebaik ML Kit, karena ML Kit tidak bisa berjalan di komputer uji ini. Penggantian layak dilakukan kalau uji di HP memenuhi ketiga syarat berikut:

1. Pada 20 sampai 30 foto dokumen asli, kesalahan hurufnya tidak lebih banyak daripada ML Kit, dan angkanya dihitung terpisah.
2. Satu halaman selesai dalam sekitar 2 detik di HP yang dipakai, dan memorinya tidak membuat aplikasi ditutup Android. Angka 2 detik adalah usulan saya.
3. Tambahan ukuran aplikasi bisa diterima.

Calon utamanya PP-OCRv6 **small** lewat `ocr-rs` (mesin MNN). Kalau terlalu lambat di HP, turun ke **tiny**. `ocrs` tidak disarankan karena salah bacanya jauh lebih banyak.

## Hasil

Ada 12 halaman dan setiap halaman dibaca tiga kali. Kesalahan huruf (CER) dan kata (WER) makin kecil makin baik. "Angka benar" adalah kata berisi angka yang terbaca persis.

| Mesin dan model | CER ringan | CER sedang | CER berat | WER semua | Angka benar | Waktu per halaman | Memori puncak |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **MNN, PP-OCRv6 small** | 0,06% | 0,46% | 14,2% | 11,4% | 92% | 1,5 dtk | 402 MB |
| MNN, PP-OCRv6 tiny | 0,22% | 1,02% | 28,1% | 18,1% | 87% | 0,27 dtk | 250 MB |
| MNN, PP-OCRv5 Latin | 0,19% | 0,78% | 25,2% | 15,9% | 87% | 0,71 dtk | 225 MB |
| tract, PP-OCRv6 small | 0,25% | 0,57% | 14,9% | 11,7% | 92% | 1,1 dtk | 1.146 MB |
| tract, PP-OCRv6 tiny | 0,19% | 0,89% | 34,7% | 18,9% | 91% | 0,34 dtk | 424 MB |
| `ocrs` | 2,51% | 5,74% | 44,7% | 34,7% | 71% | 0,65 dtk | 783 MB |
| Tesseract 5.3.4 (acuan) | 14,1% | 74,5% | 59,6% | 55,3% | 27% | 0,62 dtk | 86 MB |

- Angka "berat" terutama ditentukan satu halaman berhuruf 9 poin yang sangat buram. Di halaman itu model small pun salah 37%.
- **Koma bisa terbaca titik.** Dari 40 nilai desimal seperti `81,0` di dua tabel, model small salah pada 11 dan tiny pada 17. Ini perlu diperiksa di dokumen asli.
- Tesseract dijalankan apa adanya. Bayangan membuatnya gagal di banyak halaman, dan satu halaman memakan 69 detik. Hasil ini tidak menunjukkan kemampuan terbaiknya.
- Memperbesar gambar untuk pencarian baris dari 960 ke 2208 piksel menurunkan CER "berat" model small menjadi 9,8%, tetapi memorinya naik ke 919 MB.

## Ukuran, lisensi, dan Android

| Pilihan | Program Android arm64 | Model | Jumlah | Lisensi kode / model | Rakit untuk Android arm64 |
| --- | --- | --- | --- | --- | --- |
| ML Kit yang dipakai sekarang | 11,1 MB | 1,5 MB | 12,6 MB | milik Google | sudah berjalan |
| MNN + v6 small | 7,5 MB | 15,6 MB | 23,1 MB | Apache-2.0 / Apache-2.0 | berhasil, dengan tambahan opsi |
| MNN + v6 tiny | 7,5 MB | 3,2 MB | 10,6 MB | Apache-2.0 / Apache-2.0 | berhasil, dengan tambahan opsi |
| tract + v6 tiny | 31,1 MB | 6,2 MB | 37,3 MB | MIT atau Apache-2.0 / Apache-2.0 | berhasil |
| `ocrs` | 4,9 MB | 12,2 MB | 17,1 MB | MIT atau Apache-2.0 / CC-BY-SA-4.0 | berhasil |

Ukuran belum dimampatkan. Program uji juga berisi pembaca JPEG dan JSON, jadi tambahan di aplikasi bisa sedikit lebih kecil. Berkas Android hanya dirakit, belum dijalankan.

- **Kotak baris:** semua mesin memberi teks dan kotak per baris, cukup untuk lapisan teks PDF. Pada tabel, PP-OCR memberi satu kotak per sel dengan urutan yang tidak selalu dari kiri ke kanan, jadi aplikasi harus mengurutkannya. Pengelompokan paragraf seperti "blok" ML Kit juga harus dibuat sendiri.
- **Arah teks:** model arah dokumen PP-LCNet (6,7 MB tambahan) benar pada 36 dari 36 halaman yang diputar 90, 180, atau 270 derajat, dan pada 12 halaman tegak. PP-OCR sendiri tidak bisa menentukannya, jadi model ini tetap diperlukan.
- **Risiko `ocr-rs` 2.4.1:** paket ini mengunduh pustaka MNN jadi dari rilis bernama `dev` milik satu pengembang, tanpa pemeriksaan sidik berkas. Untuk aplikasi, rakit MNN dari sumbernya atau tunggu versi berikutnya, yang di repo sudah memeriksa sidik. Perakitan dari sumber belum saya coba.
- **Pemeliharaan:** perubahan terakhir `ocrs` 13 Desember 2026, `ocr-rs` 11 September 2026, `pure-onnx-ocr` (tract) 22 Oktober 2026, dan `oar-ocr` 28 Desember 2026.
- **`oar-ocr`** memakai ONNX Runtime lewat `ort`, yang masih versi pra-rilis. Paket ini aktif, tetapi belum saya jalankan.

## Cara mengukur

- Halaman berisi 3 surat, 2 laporan, 1 teks Inggris, 2 tabel, 2 struk, dan 2 formulir dengan nama dan angka karangan. Hurufnya 7 jenis, sebagian besar 9 sampai 12 poin.
- Halaman dirender sekitar 12 MP (struk 8 MP), diberi sisa miring dan perspektif, buram, bayangan, dan derau. Setelah itu dikecilkan ke 2200 piksel dengan JPEG mutu 88, sama seperti yang dilakukan aplikasi sebelum OCR.
- Kotak hasil dicocokkan ke baris kunci menurut letaknya. Jadi urutan baca tidak ikut dinilai.
- Waktu adalah nilai tengah, termasuk membuka JPEG, dengan 4 inti yang dipakai bersama pekerjaan lain. Waktunya bisa berubah sampai dua kali lipat saat komputer sibuk.
- Gambar dikecilkan ke 960 piksel untuk mencari baris, kecuali pada `ocrs` yang memakai ukurannya sendiri.

## Yang belum terbukti

- Tidak ada perbandingan langsung dengan ML Kit dan tidak ada angka dari HP. Waktu dan memori di HP bisa sangat berbeda.
- Semua halaman buatan. Kertas kusut, struk pudar, stempel, dan foto kamera asli belum diuji.
- Tulisan tangan belum diuji.
- Pembuat PP-OCRv6 menyebut 50 bahasa, tetapi saya tidak menemukan daftar yang menyebut bahasa Indonesia. Kemampuannya hanya terlihat dari uji ini.

## Mengulang

Butuh Rust, Python dengan Pillow dan numpy, serta font di awal `buat_halaman.py`. Tesseract tidak wajib. Salin `benchmark/ocr-trial` sebagai `program` ke folder kerja kosong, lalu jalankan:

```sh
sh program/unduh.sh        # model, dengan pemeriksaan SHA-256
sh program/jalankan.sh     # merakit, membuat halaman, mengukur, menilai
```

Pengukuran penuh memakan sekitar 4,5 menit, dan 70 detik di antaranya habis pada satu halaman Tesseract. Rakitan pertama bisa lebih dari 10 menit. Untuk Android, isi `ANDROID_NDK_HOME` dan `ANDROID_NDK_ROOT`, lalu dari folder `program`:

```sh
S=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-L native=$S -C link-arg=-lc++_static -C link-arg=-lc++abi"  # hanya untuk mnn
cargo ndk -t arm64-v8a -P 24 build --release -j 2 --features mnn
```

## Sumber

- Mesin: [ocrs](https://github.com/robertknight/ocrs), [ocr-rs](https://github.com/zibo-chen/rust-paddle-ocr), [pure-onnx-ocr](https://github.com/siska-tech/pure-onnx-ocr), [oar-ocr](https://github.com/GreatV/oar-ocr), [MNN](https://github.com/alibaba/MNN)
- Model: [PP-OCRv6 tiny](https://huggingface.co/PaddlePaddle/PP-OCRv6_tiny_rec), [makalah PP-OCRv6](https://arxiv.org/html/2606.13108), [PP-OCRv5 Latin](https://huggingface.co/PaddlePaddle/latin_PP-OCRv5_mobile_rec), [model ocrs](https://huggingface.co/robertknight/ocrs)
- ML Kit: [panduan Android](https://developers.google.com/ml-kit/vision/text-recognition/v2/android), [data yang dikirim](https://developers.google.com/ml-kit/android-data-disclosure). Ukurannya diukur dari paket yang terpasang di komputer ini.
