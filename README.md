# DocScanner

DocScanner adalah aplikasi Android untuk memindai, mengedit, mengatur, dan membagikan dokumen. Aplikasi menggunakan **Flutter** untuk UI, **Rust** sebagai core pemrosesan gambar dan PDF, serta **Kotlin** untuk integrasi fitur Android.

## Fitur

- Memindai dokumen multi-halaman dengan kamera sendiri yang ditulis di Rust. Pemindai Google ML Kit menjadi cadangan.
- Mengimpor gambar dan PDF, serta menerima berkas melalui Android Share.
- Mengedit halaman secara non-destruktif: potong perspektif, putar, atur gambar, dan pilih filter.
- Filter dokumen: Asli, B&W Pro, Magic Color, Hapus Bayangan, dan Abu-abu.
- OCR on-device dengan Google ML Kit Text Recognition.
- Menyimpan tanda tangan dan menempatkannya pada halaman.
- Membuat PDF dengan estimasi ukuran, kompresi, nomor halaman, watermark, dan teks OCR yang dapat dicari.
- Menggabungkan dan mengurutkan halaman PDF tanpa merasterisasi ulang dokumen.
- Mengelola dokumen, pencarian, serta ekspor gambar dan PDF.

## Arsitektur

| Lapisan | Teknologi | Tanggung jawab |
| --- | --- | --- |
| UI dan state | Flutter / Dart | Layar aplikasi, navigasi, interaksi, state editor, dan metadata dokumen |
| Core engine | Rust + `flutter_rust_bridge` | Kamera scan (Camera2 NDK), deteksi tepi, pemrosesan gambar, crop perspektif, filter, thumbnail, estimasi ukuran, dan operasi PDF |
| Integrasi Android | Kotlin | ML Kit Document Scanner, share intent, penyimpanan MediaStore/SAF, dan thumbnail PDF |
| OCR | Google ML Kit | Pengenalan teks di perangkat dan penyediaan data untuk lapisan teks PDF |

Perubahan editor disimpan sebagai resep edit; gambar sumber tidak ditimpa saat pengguna mengubah crop, rotasi, atau filter. Pemrosesan inti berjalan lokal di perangkat. Rust menjalankan kamera, pipeline gambar, dan PDF, sedangkan ML Kit menyediakan OCR dan pemindai cadangan.

## Persyaratan Pengembangan

- Flutter SDK yang memenuhi batas di `pubspec.yaml` dan Android SDK.
- Android NDK `28.2.13676358` (versi yang ditetapkan pada konfigurasi Gradle).
- Rust stable, Cargo, dan Visual Studio C++ Build Tools untuk pengembangan di Windows.
- `cargo-ndk` dan `flutter_rust_bridge_codegen` versi `2.13.0`.
- Target Android Rust: `aarch64-linux-android`, `armv7-linux-androideabi`, dan `x86_64-linux-android`.

## Menyiapkan dan Menjalankan

Jalankan dari root repository:

```powershell
flutter pub get
flutter_rust_bridge_codegen generate
flutter analyze
flutter test
```

Jalankan pengujian Rust:

```powershell
cargo test --manifest-path rust/Cargo.toml
```

Sebelum build Android, pastikan target Rust sudah terpasang dan `ANDROID_NDK_HOME` menunjuk ke Android NDK yang sesuai. Dari folder `rust`, build library untuk ABI Android:

```powershell
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -P 24 -o ..\android\app\src\main\jniLibs build --release
```

Ulangi langkah ini setiap kali kode Rust atau versinya berubah. Build APK ditolak kalau library-nya lebih lama dari kodenya, karena aplikasi seperti itu berhenti di layar logo.

Lalu, dari root repository, build APK:

```powershell
flutter build apk --release
```

APK hasil build tersedia di `build\app\outputs\flutter-apk\app-release.apk`.

## Struktur Repository

```text
android/       Integrasi Android dan konfigurasi build
assets/        Ikon dan aset aplikasi
lib/           UI Flutter, model, state, dan service aplikasi
lib/src/rust/  Binding Dart hasil codegen flutter_rust_bridge
rust/          Core engine Rust, API FFI, pipeline gambar, dan PDF
test/          Tes Flutter
rust/tests/    Tes Rust untuk pemrosesan gambar dan PDF
```

## Kompatibilitas dan Data

- Minimum Android SDK: 24.
- `documents.json` disimpan di direktori privat aplikasi `DocScanner` agar data dokumen lama dapat dipertahankan saat migrasi dari versi sebelumnya.
- Izin akses penyimpanan luas tidak diperlukan untuk ekspor; penyimpanan publik menggunakan MediaStore atau pemilih dokumen sistem.

## Versi

Versi aplikasi dan crate Rust saat ini adalah `2.2.0`. Lihat `pubspec.yaml` dan `rust/Cargo.toml` untuk detail versi dan dependensi.
