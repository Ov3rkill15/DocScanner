#!/bin/sh
# Mengunduh model ke dl/ dan mnn/ di folder kerja, lalu mencocokkan sidik SHA-256.
set -e
cd "$(dirname "$0")/.."
mkdir -p dl mnn
get() { [ -s "$1" ] || curl -fsSL -o "$1" "$2"; }
O=https://github.com/GreatV/oar-ocr/releases/download/v0.7.0
for v in tiny small; do for k in det rec; do get dl/pp-ocrv6_${v}_$k.onnx $O/pp-ocrv6_${v}_$k.onnx; done; done
get dl/ppocrv6_tiny_dict.txt $O/ppocrv6_tiny_dict.txt
get dl/ppocrv6_small_dict.txt $O/ppocrv6_dict.txt
for k in detection recognition; do get dl/text-$k.onnx https://ocrs-models.s3-accelerate.amazonaws.com/text-$k.onnx; done
Z=https://raw.githubusercontent.com/zibo-chen/rust-paddle-ocr/664a945953e46186b37203fa4902a20d60a32809/models
for f in PP-OCRv6_tiny_det.mnn PP-OCRv6_tiny_rec.mnn ppocr_keys_v6_tiny.txt PP-OCRv6_small_det.mnn PP-OCRv6_small_rec.mnn ppocr_keys_v6_small.txt \
  PP-OCRv5_mobile_det.mnn latin_PP-OCRv5_mobile_rec_infer.mnn ppocr_keys_latin.txt PP-LCNet_x1_0_doc_ori.mnn; do get mnn/$f $Z/$f; done
sha256sum -c program/model.sha256
