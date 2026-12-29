# Plan perbaikan dan upgrade

Dasarnya `docs/AUDIT.md`. Tahap A dan B disetujui dan dikerjakan pada 29 Desember 2026, lihat `docs/PROGRESS.md`.

Aturan kerja:

- Semua di cabang `perbaikan-audit`, satu commit kecil per butir, tanpa push.
- Tes ditulis atau sudah gagal lebih dulu, baru kodenya diubah.
- Setelah setiap tahap, semua tes dijalankan dan `docs/PROGRESS.md` diperbarui.
- A56 tidak disentuh tanpa izin.

## Aturan nomor yang baru

1. Orang di daftar nama memakai nomor posisinya di daftar.
2. Orang yang belum hadir meninggalkan celah: 1, 3, 4. Begitu dia di-scan, dia mengisi nomor 2 dan yang lain tidak berubah.
3. Orang di luar daftar mendapat nomor setelah nomor terakhir di daftar.
4. Di grup tanpa daftar, nomor diberikan saat scan pertama dan tidak berubah walau scan-nya dihapus lalu diulang.
5. Nomor tampil di layar grup, jadi bisa dicek sebelum ekspor.
6. Nomor hanya berubah kalau daftar namanya sendiri diubah, misalnya ada nama yang disisipkan di tengah.

Celah di butir 2 adalah tafsiran saya atas "nomor orang lain tidak bergeser".

## Tahap A: tambalan mendesak

| No | Pekerjaan | Temuan | Ukuran | Selesai kalau |
| --- | --- | --- | --- | --- |
| A1 | Simpan nomor milik setiap orang dan pakai saat ekspor. Kenali dua orang bernama sama lewat nomornya. Grup lama diberi nomor sekali saat dibuka | B-01 | Sedang | 9 tes penomoran lulus, grup lama tetap terbaca |
| A2 | Antrekan semua perubahan daftar, dan ubah hanya dokumen yang bersangkutan | B-02 | Sedang | Tes B-02 lulus, beranda tidak menulis balik daftar lama |
| A3 | Tulis daftar dulu, baru hapus foto | B-03 | Kecil | Tes B-03 lulus |
| A4 | Kompres ke berkas baru. Batal kalau ada halaman gagal atau hasilnya lebih besar | B-04 | Kecil | Tes B-04 lulus |
| A5 | Tolak nama yang sudah dipakai, dan beri akhiran "(2)" pada ekspor yang namanya sama | B-05, B-06 | Kecil | Tes B-05 lulus |
| A6 | Minta sidik jari untuk semua aksi pada dokumen terkunci, dan jangan membuka kunci saat sensor bermasalah | S-01, S-02 | Kecil | Tes S-01 lulus |
| A7 | Matikan cadangan Google untuk isi scan | S-03 | Kecil | Manifest APK diperiksa |
| A8 | Perbaiki judul PDF | B-08 | Kecil | Tes B-08 lulus |

A1 dan A2 menyentuh penyimpanan yang sama, jadi dikerjakan berurutan. A4, A6, A7, dan A8 bisa paralel dengan subagent.

**Akibat A7:** saat ganti HP, dokumen tidak ikut pindah lewat cadangan Google. Itu sesuai janji "tanpa unggah cloud".

## Tahap B: upgrade

| No | Pekerjaan | Temuan | Ukuran | Hasil yang diharapkan |
| --- | --- | --- | --- | --- |
| B1 | Encoder JPEG libjpeg-turbo, halaman hitam putih disimpan abu-abu | P-01, P-03 | Sedang | PDF 40 halaman dari 23,5 menjadi sekitar 11 detik di komputer yang sama |
| B2 | Perkirakan resolusi dari jatah ukuran sebelum merender, dan patuhi batas ukuran | P-01, P-04, P-05 | Sedang | Lebih cepat lagi, memori turun, batas tidak terlewati |
| B3 | Pindahkan penyimpanan dan penomoran ke Rust dengan SQLite. `documents.json` lama disimpan sebagai cadangan | P-02 | Besar | Menyimpan satu orang tetap cepat pada 1000 orang |
| B4 | Bawa font di dalam aplikasi, buang izin yang tidak perlu, perbaiki kalimat privasi dan nomor versi | S-04, S-05 | Kecil | Tidak ada unduhan font, izin media hilang |
| B5 | Naikkan dependensi satu per satu, buang pustaka prosesor lain dari APK | D-01, D-02 | Sedang | `cargo audit` tanpa celah, APK lebih kecil |
| B6 | Pecah layar beranda dan editor, rapikan format dan Clippy, perbarui dokumentasi | Q-02 | Sedang | Perilaku sama, tes tetap lulus |
| B7 | Uji coba OCR di Rust, tanpa mengganti ML Kit | S-04 | Sedang | Laporan perbandingan ketepatan, kecepatan, dan ukuran |

B1 dan B2 menyentuh kode PDF yang sama, jadi berurutan. B3 berjalan sendiri karena paling berisiko. B4 bisa paralel dengan B1.

Hasil pemindai Google yang hilang saat aplikasi dimatikan Android (B-07) dan pemulihan daftar yang rusak (B-09) dikerjakan bersama B3.

## Risiko

| Risiko | Pencegahan |
| --- | --- |
| Migrasi merusak pustaka | Salin daftar lama dulu, baca ulang dan cocokkan jumlahnya, kembali ke daftar lama kalau berbeda |
| Nomor di PDF yang sudah pernah dibagikan berbeda dengan ekspor baru | Tidak bisa dihindari untuk grup yang urutan scan-nya beda dari daftar. Nomor baru terlihat di layar grup sebelum ekspor |
| Encoder baru mengubah tampilan foto | Bandingkan gambar sebelum dan sesudah, terutama teks berwarna |
| Hasil di komputer tidak sama dengan di HP | Ukur lagi di HP setelah diizinkan |

## Yang tidak termasuk

- Pindah penuh ke Rust. Alasannya ada di audit.
- Ganti id aplikasi atau kunci rilis (S-06). Aplikasi akan dianggap baru dan dokumen lama tidak ikut, jadi perlu keputusan sendiri.
- Enkripsi berkas. Bisa direncanakan setelah B3 kalau diinginkan.
- Rilis dan pemasangan ke HP.

## Penutup setelah semua selesai

1. Subagent baru meninjau seluruh perubahan.
2. `benchmark/run.sh` dijalankan di komputer yang sama dan dibandingkan dengan `benchmark/baseline.md`.
3. Laporan berisi hasil tes dan benchmark sebelum dan sesudah, lalu menunggu izin untuk push.
