# Audit DocScanner

Tanggal: 29 Desember 2026. Versi yang diperiksa: 2.2.0, commit `4f7296e`. Kode aplikasi tidak diubah.

Setiap temuan punya tanda bukti:

- **Tes**: ada tes yang gagal karena masalah ini.
- **Ukur**: ada angka dari benchmark atau dari APK yang dirakit.
- **Kode**: terlihat dari membaca kode, belum dibuktikan dengan dijalankan.

## Ringkasan

1. Bug penomoran sudah direproduksi. Akarnya satu: nomor PDF dihitung dari waktu scan, bukan dari posisi orangnya.
2. Ada empat cara data bisa hilang yang belum pernah dilaporkan (B-02 sampai B-05). Semuanya terbukti lewat tes.
3. Dokumen yang dikunci bisa dihapus lewat mode pilih tanpa sidik jari (S-01), dan dari kodenya juga bisa diekspor.
4. Bagian paling lambat adalah pembuatan JPEG saat ekspor PDF ukuran besar. Percobaan mengganti encoder saja memangkas waktunya sekitar separuh.
5. Pindah penuh ke Rust tidak disarankan. Memindahkan penyimpanan dan penomoran ke Rust layak.

## Apa yang dijalankan

| Pemeriksaan | Hasil |
| --- | --- |
| `flutter analyze` | bersih |
| `flutter test`, tes yang sudah ada | 90 lulus |
| `cargo test`, tes yang sudah ada | 51 lulus |
| Tes reproduksi penomoran (`test/people_numbering_test.dart`) | 8 gagal karena bug, 1 pembanding lulus |
| Tes temuan lain (`test/audit_findings_test.dart`, `rust/tests/audit_findings.rs`) | 7 gagal karena bug |
| `cargo clippy` | 8 peringatan, semuanya soal gaya |
| `cargo audit` | 6 celah di `zip`, 2 paket tidak dirawat |
| APK rilis arm64 | berhasil dirakit, 56,8 MB |

Aplikasinya juga dijalankan sungguhan di komputer Linux dengan pustaka Rust yang asli: beranda, grup, editor, dan pembuatan PDF per orang. Bug penomoran terlihat di sana. Untuk itu dibuat salinan proyek dengan target Linux, jadi repo ini tidak berubah.

**Yang belum diuji:** kamera, ML Kit, sidik jari, penyimpanan ke folder Download, dan kecepatan di HP. Semua itu butuh HP Android, dan saya tidak menyentuh A56 tanpa izin. Angka waktu di laporan ini berasal dari komputer 4 inti, jadi hanya cocok untuk perbandingan sebelum dan sesudah.

## Arsitektur dan alur

| Lapisan | Tugas | Tempat |
| --- | --- | --- |
| Flutter (Dart) | Layar, alur, penyimpanan daftar dokumen | `lib/` |
| Rust | Kamera (Camera2 NDK), deteksi tepi, potong dan luruskan, filter, JPEG, PDF, ZIP | `rust/src/` |
| Kotlin | Izin, permukaan kamera, sidik jari, simpan ke Download, pemindai Google sebagai cadangan | `android/app/src/main/kotlin/` |
| ML Kit | OCR dan arah teks | lewat plugin Flutter |

Alur utamanya:

1. **Scan.** Rust membuka kamera, mencari tepi kertas di setiap frame, dan memotret saat kertas diam. Foto masuk ke folder sementara `scan_session`.
2. **Periksa dan edit.** Setiap halaman menyimpan foto asli ditambah resep edit (`PageEditRecipe`), jadi edit bisa selalu dibatalkan.
3. **Simpan.** Foto dipindahkan ke folder dokumen. Daftarnya ada di `documents.json` dan `groups.json`, ditulis lewat berkas sementara dan punya satu cadangan.
4. **Scan banyak orang.** `PeopleScan` memegang urutan orang. Orang yang selesai disimpan di latar belakang sementara kamera lanjut ke orang berikutnya.
5. **Ekspor.** Rust menjalankan resep, mencari kualitas JPEG yang muat di batas ukuran, lalu menyusun PDF. Ekspor per orang memberi nama `1. Alwan.pdf`.

Yang sudah baik: edit tidak merusak foto asli, daftar yang rusak dipulihkan dari cadangan, scan yang terputus bisa dilanjutkan, deteksi tepi hanya sekitar 4 ms per frame, dan pembagian tugas Dart dan Rust jelas.

## Kritis

### B-01. Orang yang dilewati lalu di-scan belakangan dapat nomor paling bawah (Tes)

**Gejala.** Daftar Aditya, Bella, Citra, Dimas. Bella dilewati, lalu datang belakangan. Hasil ekspor sekarang:

| Seharusnya | Sekarang |
| --- | --- |
| 1. Aditya | 1. Aditya |
| 2. Bella | 2. Citra |
| 3. Citra | 3. Dimas |
| 4. Dimas | 4. Bella |

**Akar masalah.** `pdfFolders()` di `lib/features/groups/people_export.dart:27` memberi nomor menurut urutan di `documentsIn()`. Fungsi itu (`lib/models/doc_group.dart`) mengurutkan dokumen menurut `createdAt`, yaitu waktu scan. Tidak ada tempat yang menyimpan nomor milik seseorang. Layar grup memakai urutan daftar nama, jadi di sana Bella tetap terlihat di posisi kedua dan salahnya baru tampak saat ekspor.

Aturan ini dulu sengaja dibuat: keputusan 25 Desember berbunyi "nomor menurut urutan scan". Permintaan baru menggantikannya, jadi tes lama di `test/people_export_test.dart` ikut diubah nanti.

**Kasus serupa yang diperiksa:**

| Kasus | Hasil sekarang |
| --- | --- |
| Satu orang dilewati, belum datang | Salah. Semua orang setelahnya maju satu nomor |
| Beberapa orang dilewati, datang tidak berurutan | Salah |
| Orang pertama di daftar hadir paling akhir | Salah. Dia jadi nomor terakhir |
| Scan dihapus lalu di-scan ulang, dua kali | Salah. Dia pindah ke nomor terakhir |
| Grup tanpa daftar nama, scan dihapus lalu diulang | Salah. Di layar grup pun dia pindah ke bawah |
| Ada orang di luar daftar, lalu yang dilewati datang | Salah. Orang di luar daftar mengambil nomor milik orang lain |
| Dua orang bernama sama, salah satunya dilewati | Salah. Scan masuk ke orang yang salah dan "Tidak hadir" berlaku untuk keduanya |
| Menambah lembar dua kali ke orang yang sama | Benar. Nomornya tetap dan tidak ada orang ganda |

Tombol "Tidak hadir" hanya muncul untuk orang di daftar nama (`lib/features/camera/camera_screen.dart:383`). Grup tanpa daftar tidak punya cara melewati orang, dan nomor di grup itu hanya bisa berarti urutan scan pertama.

### B-02. Dua penyimpanan bersamaan saling menimpa atau gagal (Tes)

Setiap perubahan membaca seluruh daftar, mengubahnya, lalu menulisnya kembali, tanpa antrean (`lib/services/file_service.dart`). Semua penulisan juga memakai nama berkas sementara yang sama. Pada tes, lima perubahan bersamaan membuat penyimpanan gagal dengan `PathNotFoundException`.

Ini bisa terjadi di pemakaian nyata, karena orang sebelumnya disimpan di latar belakang. Beranda juga menulis balik daftar yang dipegangnya di memori (`saveDocuments(_allDocuments)`), sehingga dokumen yang baru masuk bisa hilang dari daftar.

### B-03. Menggabungkan dokumen menghapus foto sebelum daftar tersimpan (Tes)

`appendPagesToDocument` menghapus folder dokumen asal dulu, baru menulis daftar. Kalau penyimpanan penuh atau aplikasi mati di antaranya, dokumen asal masih ada di daftar tetapi fotonya sudah tidak ada. Salinan fotonya masih ada di folder tujuan, tetapi aplikasi tidak menampilkannya.

### B-04. "Kompres Ukuran" bisa membuang halaman PDF (Tes)

`recompressExistingPdf` menggambar ulang setiap halaman. Halaman yang gagal digambar dilewati tanpa pesan, lalu PDF aslinya ditimpa. Pada tes, PDF tiga halaman menjadi dua. Lapisan teks yang bisa dicari juga ikut hilang, dan hasilnya tetap dipakai walau lebih besar dari aslinya.

### B-05. Mengganti nama PDF atau gambar menimpa berkas lain (Tes)

Di Alat & File, mengganti nama "Rapor" menjadi "Tugas" menghapus "Tugas" yang sudah ada, tanpa peringatan. Tes membuktikannya untuk PDF. Layar gambar memakai kode yang sama.

## Tinggi

### S-01. Dokumen terkunci bisa dihapus tanpa sidik jari (Tes)

Menu dokumen meminta sidik jari, tetapi mode "Pilih" di beranda tidak. Tes menghapus dokumen terkunci dengan nol permintaan sidik jari. Dari kodenya, "Ekspor Gabungan", "Gabungkan ke dokumen lain", dan seret untuk gabung juga melewati kunci (Kode). Setelah digabung ke dokumen biasa, halamannya tidak terkunci lagi.

### S-02. Kunci terbuka sendiri kalau sidik jari tidak tersedia (Kode)

`MainActivity.kt:351` menjawab "berhasil" untuk semua keadaan selain siap pakai, termasuk saat sensor sedang bermasalah. Berkasnya juga tidak dienkripsi dan layar tidak dilindungi dari tangkapan layar. Fungsinya lebih tepat disebut penyembunyi daripada pengaman.

### S-03. Scan bisa ikut tersalin ke cadangan Google (Kode, manifest APK diperiksa)

`android:allowBackup` tidak diatur, dan [bawaannya aktif](https://developer.android.com/identity/data/autobackup). Folder dokumen aplikasi termasuk yang dicadangkan selama ukurannya di bawah 25 MB. Artinya pustaka kecil berisi foto KTP bisa ikut ke Google Drive, padahal Pengaturan menulis "tanpa unggah cloud".

### P-01. Ekspor PDF ukuran besar lambat (Ukur)

| Langkah | Sekarang | Percobaan dengan encoder libjpeg-turbo |
| --- | ---: | ---: |
| PDF 40 halaman, batas 8 MB | 23,5 detik | 11,1 detik |
| PDF 4 halaman, batas 8 MB | 2,8 detik | 1,2 detik |
| PDF 4 halaman, batas 2 MB | 0,19 detik | 0,14 detik |
| Satu foto penuh ke JPEG, Magic Color | 475 ms | 323 ms |
| Pratinjau 1280 px, Magic Color | 67 ms | 46 ms |

Ada dua penyebab. Encoder JPEG dari paket `image` tidak memakai instruksi SIMD: satu halaman penuh butuh 182 ms, sedangkan libjpeg-turbo 25 ms. Selain itu, setiap halaman dirender di resolusi penuh dan di-encode sampai enam kali lebih, walau jatah ukurannya jelas tidak akan cukup.

### P-02. Menyimpan satu orang makin berat seiring isi pustaka (Ukur)

| Isi pustaka | Ukuran daftar | Biaya daftar per orang baru |
| --- | ---: | ---: |
| 200 orang x 4 lembar, tanpa OCR | 356 KB | 21 ms |
| 200 orang x 4 lembar, dengan OCR | 8,3 MB | 426 ms |
| 1000 orang x 4 lembar, dengan OCR | 41 MB | 2,3 detik |

Seluruh daftar, termasuk teks OCR, dibaca dan ditulis ulang di thread layar. Di HP waktunya kemungkinan lebih lama, dan selama itu layar bisa tersendat.

## Sedang

| ID | Temuan | Bukti |
| --- | --- | --- |
| B-06 | Dua dokumen dengan nama ekspor sama menimpa PDF satu sama lain, dan dokumen pertama menunjuk ke PDF milik yang kedua | Kode |
| B-07 | Hasil pemindai Google atau dialog simpan hilang kalau Android mematikan layar aplikasi di tengah jalan, karena jawabannya hanya dipegang di memori | Kode |
| B-08 | Judul di dalam PDF salah kalau ada tanda kurung: "Tugas (1)" menjadi "Tugas \\(1\\)" | Tes |
| B-09 | Kalau kedua daftar rusak, aplikasi menampilkan pustaka kosong. Salinan rusaknya disimpan, tetapi tidak ada jalan memulihkannya dari aplikasi | Kode |
| P-03 | Halaman hitam putih dan abu-abu disimpan sebagai gambar berwarna. Versi abu-abu 5 sampai 16% lebih kecil dan encode-nya sekitar separuh waktu | Tes, Ukur |
| P-04 | Batas ukuran PDF bisa terlewati: batas 8 MB menghasilkan 9,2 MB pada 40 halaman yang penuh tekstur buatan | Ukur |
| P-05 | Memori puncak 435 sampai 525 MB saat membuat PDF batas 8 MB, dan 310 MB untuk satu halaman B&W Pro. HP dengan RAM kecil berisiko menutup aplikasi | Ukur |
| S-04 | "100% pemrosesan offline" tidak tepat. ML Kit [mengirim data pemakaian ke Google](https://developers.google.com/ml-kit/android-data-disclosure) dan font antarmuka diunduh dari Google Fonts, yang terlihat terjadi saat aplikasi dijalankan | Ukur, dokumentasi Google |
| S-05 | APK meminta izin membaca foto, video, dan audio. Itu bawaan paket `open_filex`, bukan kebutuhan aplikasi | Ukur |
| S-06 | Rilis ditandatangani kunci debug dan id aplikasinya masih `com.example...`. Mengubah salah satunya membuat HP menganggapnya aplikasi lain | Kode |
| D-01 | `zip` 2.6.1 punya 6 celah yang tercatat. Semuanya soal membuka ZIP, sedangkan aplikasi hanya membuat ZIP, jadi sekarang tidak bisa dieksploitasi | Ukur |
| D-02 | APK khusus arm64 masih membawa 18 MB pustaka OCR untuk prosesor lain | Ukur |
| Q-01 | Tes tidak menjaga kasus yang penting: penyimpanan bersamaan, gagal tulis, kunci dokumen, dan nomor orang | Tes |
| Q-02 | `home_screen.dart` 3.357 baris dan `editor_screen.dart` 2.293 baris, mencampur tampilan dengan logika simpan | Kode |

## Rendah

- **Penyimpanan:** foto dari halaman yang dihapus di editor tampaknya tidak pernah dibersihkan (Kode).
- **Kode:** galat ditelan diam-diam di beberapa tempat (`catch (_) {}`), termasuk saat menerima berkas dari aplikasi lain.
- **OCR:** pengenal teks dibuat ulang untuk setiap halaman.
- **UX:** nomor orang tidak terlihat di layar grup, jadi salahnya baru ketahuan setelah ekspor.
- **UX:** beberapa pesan galat menampilkan teks teknis mentah, dan tombol hapus di kisi halaman kecil serta tanpa label untuk pembaca layar.
- **UX:** Pengaturan menampilkan "v2.0" padahal versinya 2.2.0.
- **Dokumentasi:** README dan CONTRIBUTING sesuai kode. `CATATAN_PROYEK.md` dan sebagian `DESIGN.md` sudah usang.
- **Kode:** format belum seragam, 8 peringatan Clippy, dan paket `cupertino_icons` serta fungsi `deletePdf` tidak dipakai.

Sebagian butir ini sudah ada di `docs/issue-drafts.md`.

## Dependensi

Paket langsung yang tertinggal versi mayor:

| Paket | Terpasang | Terbaru | Pendapat |
| --- | --- | --- | --- |
| `zip` (Rust) | 2.6.1 | 9.10.1 | Naikkan, hanya dipakai di satu berkas |
| `google_mlkit_text_recognition` | 0.16.0 | 1.0.3 | Naikkan, lalu uji OCR di HP |
| `google_fonts` | 6.3.3 | 9.0.0 | Hapus, ganti dengan font yang dibawa aplikasi |
| `open_filex` | 4.7.0 | 5.0.0 | Naikkan atau buang izinnya |
| `share_plus`, `file_picker`, `signature` | 12, 11, 5 | 13, 13, 6 | Naikkan satu per satu |
| `intl` | 0.19.0 | 0.20.3 | Naikkan |
| `jni-sys` (Rust) | 0.3.1 | 0.4.1 | Biarkan, mengikuti `ndk-sys` |

`chrono` dan `paste` tercatat tidak dirawat lagi. Keduanya terbawa paket lain dan belum ada penggantinya.

## Kajian upgrade ke Rust

| Pilihan | Untung | Risiko | Saran |
| --- | --- | --- | --- |
| **Pindah penuh**, termasuk layar | Satu bahasa | Semua layar ditulis ulang. Sidik jari, dialog simpan, dan pemindai Google tetap butuh Kotlin. Tidak menyelesaikan bagian yang terukur lambat | Tidak |
| **Penyimpanan dan penomoran** ke Rust dengan SQLite | Layar tidak lagi menunggu daftar ditulis, perubahan bersamaan aman, menyimpan satu orang tidak bergantung pada isi pustaka | Data lama harus dipindahkan. Perlu cadangan dan tes migrasi | Ya, setelah tambalan |
| **Encoder JPEG** libjpeg-turbo, dipanggil dari Rust | Ekspor besar sekitar dua kali lebih cepat, terukur | Pustakanya ditulis dalam C dan perakitan butuh CMake. Sudah berhasil dirakit untuk Android arm64, kecepatannya di HP belum diukur | Ya |
| **OCR** di Rust, misalnya PaddleOCR lewat [`ocr-rs`](https://docs.rs/crate/ocr-rs/2.4.1) | Benar-benar offline, tidak ada data ke Google | Ketepatan, kecepatan, dan dukungan Android-nya belum terbukti | Uji coba dulu |

Ada juga versi Rust murni dari encoder itu, [`libjpeg-turbo-rs`](https://docs.rs/crate/libjpeg-turbo-rs). Usianya belum setahun dan dokumentasinya sendiri menyatakan tidak menjamin keamanan memori, jadi belum disarankan.

## Cara mengulang

```sh
flutter test test/people_numbering_test.dart test/audit_findings_test.dart
cargo test --manifest-path rust/Cargo.toml --test audit_findings
benchmark/run.sh   # hasil awal ada di benchmark/baseline.md
```

Tes itu memang gagal sampai bug-nya diperbaiki, jadi CI akan merah kalau tesnya di-push sekarang.
