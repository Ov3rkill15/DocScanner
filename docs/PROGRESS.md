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
| B4 | Font dibawa aplikasi, izin internet dan media dibuang | Selesai, belum dicoba di HP | manifest APK diperiksa |
| B7 | Uji coba OCR di Rust | Selesai, ML Kit tetap dipakai | `docs/OCR-RUST.md` |
