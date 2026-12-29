#!/bin/sh
# Mengulang pengukuran dari folder kerja. Pakai: sh program/jalankan.sh   (lihat OCR-RUST.md untuk mengunduh model)
# Susunan: program/ (sumber ini), dl/ (model ONNX), mnn/ (model MNN), target/<mesin>/ (hasil rakitan).
set -e
cd "$(dirname "$0")/.."
mkdir -p hasil
[ -d halaman ] || python3 program/buat_halaman.py halaman
for f in ocrs mnn tract; do
  [ -x target/$f/release/ocr-trial ] || CARGO_TARGET_DIR=target/$f cargo build --release -j 2 --features $f --manifest-path program/Cargo.toml
done
O=target/ocrs/release/ocr-trial N=target/mnn/release/ocr-trial T=target/tract/release/ocr-trial
export RTEN_NUM_THREADS=4
$O halaman hasil/ocrs.json 3 0 4 dl/text-detection.onnx dl/text-recognition.onnx
$N halaman hasil/mnn_v5latin.json 3 960 4 mnn/PP-OCRv5_mobile_det.mnn mnn/latin_PP-OCRv5_mobile_rec_infer.mnn mnn/ppocr_keys_latin.txt
for v in tiny small; do
  $N halaman hasil/mnn_v6$v.json 3 960 4 mnn/PP-OCRv6_${v}_det.mnn mnn/PP-OCRv6_${v}_rec.mnn mnn/ppocr_keys_v6_$v.txt
  $T halaman hasil/tract_v6$v.json 3 960 4 dl/pp-ocrv6_${v}_det.onnx dl/pp-ocrv6_${v}_rec.onnx dl/ppocrv6_${v}_dict.txt
done
$N halaman_putar hasil/arah.json 1 960 4 mnn/PP-OCRv6_tiny_det.mnn mnn/PP-OCRv6_tiny_rec.mnn mnn/ppocr_keys_v6_tiny.txt mnn/PP-LCNet_x1_0_doc_ori.mnn
if command -v tesseract >/dev/null; then python3 program/tesseract_acuan.py halaman hasil/tesseract.json; fi
python3 program/nilai.py halaman/kunci.json hasil/ocrs.json hasil/mnn_*.json hasil/tract_*.json hasil/tess*.json
python3 -c "import json; p=json.load(open('hasil/arah.json'))['pages']; print('arah benar', sum(int(x['file'][:3]) == x['angle'] for x in p), 'dari', len(p))"
