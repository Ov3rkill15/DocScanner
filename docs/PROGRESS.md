# Progres perbaikan

Rencananya ada di `docs/PLAN.md`, temuannya di `docs/AUDIT.md`. Semua di cabang `perbaikan-audit` dan belum di-push.

| No | Pekerjaan | Status | Bukti |
| --- | --- | --- | --- |
| A1 | Nomor orang tetap | Selesai | `test/people_numbering_test.dart`, 18 tes lulus |
| A2 | Antrean perubahan daftar | Selesai | 3 tes B-02 di `test/audit_findings_test.dart` |
| A3 | Foto dihapus setelah daftar tersimpan | Selesai | tes B-03 |
| A4 | Kompres PDF ke berkas baru | Selesai | tes B-04 |
| A5 | Nama yang sama tidak menimpa berkas lain | Selesai | tes B-05 dan B-06 |
| A6 | Sidik jari untuk semua aksi, sensor bermasalah tidak membuka kunci | Selesai, belum dicoba di HP | tes S-01, bagian Kotlin hanya dirakit |
| A7 | Tidak ikut cadangan Google | Selesai | manifest APK diperiksa |
| A8 | Judul PDF | Selesai | tes B-08 |
| B1 | Encoder libjpeg-turbo, halaman tanpa warna disimpan abu-abu | Selesai | tes P-03 |
| B2 | Resolusi diperkirakan dari jatah ukuran | Selesai | `rust/src/pdf/budget.rs`, 7 tes |
| B3 | Daftar dokumen dan grup pindah ke SQLite lewat Rust | Selesai, belum dicoba di HP | `test/library_store_test.dart`, `rust/tests/library.rs`. Menyimpan satu orang baru pada 1000 orang dengan teks: dari 2333 ms menjadi 1,8 ms di komputer |
| B-09 | Dokumen yang hilang dari daftar rusak kembali dari fotonya | Selesai | `test/library_store_test.dart` |
| B4 | Font dibawa aplikasi, izin internet dan media dibuang | Selesai, belum dicoba di HP | manifest APK diperiksa |
| B5 | Paket diperbarui, pustaka prosesor lain dibuang dari APK (D-01, D-02) | Selesai, belum dicoba di HP | `cargo audit` tanpa temuan, APK arm64 dari 56,8 menjadi 38,8 MB |
| B-07 | Hasil pemindai tidak hilang kalau Android menutup aplikasi di tengah jalan | Selesai, belum dicoba di HP | `test/home_navigation_test.dart` |
| B6 | Layar besar dipecah | Selesai | semua tes layar lulus |
| Baru | Foto memenuhi halaman PDF, tanpa pinggiran putih | Selesai | `a_page_has_the_shape_of_its_photo` |
| Baru | Teks contoh di kolom isian dihapus | Selesai | `test/no_example_text_test.dart` |
| Baru | Pemberitahuan kalau PDF lebih besar dari ukuran pilihan | Selesai | `test/export_sheet_test.dart`, `test/people_export_test.dart` |
| B7 | Uji coba OCR di Rust | Selesai, ML Kit tetap dipakai | `docs/OCR-RUST.md` |

Aturan nomor tetap di Dart (`GroupTree`), tidak ikut pindah ke Rust seperti judul B3 di rencana. Dengan begitu aturannya hanya ada di satu tempat, dan layar bisa memakainya langsung. Daftar JSON lama disimpan sebagai `documents.before-sqlite.json` dan `groups.before-sqlite.json`. Kalau pemindahannya gagal, aplikasi tetap memakai daftar JSON dan mencoba lagi saat dibuka berikutnya. Dokumen yang kembali dari fotonya tidak terkunci, karena tanda kuncinya ikut hilang bersama daftarnya.
