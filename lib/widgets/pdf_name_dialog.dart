import 'package:flutter/material.dart';
import '../config/app_theme.dart';

/// Result returned by [showPdfNameDialog] for quick image-to-PDF export in ImageGalleryScreen.
class PdfNameResult {
  final String name;
  final String? watermarkText;
  final bool makeSearchable;

  const PdfNameResult({
    required this.name,
    this.watermarkText,
    this.makeSearchable = false,
  });
}

/// Prompts for a PDF filename, optional watermark text, and on-device searchable OCR layer.
Future<PdfNameResult?> showPdfNameDialog(
  BuildContext context, {
  required String defaultName,
  String? defaultWatermarkText,
}) {
  final pal = AppPalette.of(context);
  final nameController = TextEditingController(text: defaultName);
  final watermarkController = TextEditingController(
    text: defaultWatermarkText ?? '',
  );
  final makeSearchableNotifier = ValueNotifier<bool>(false);

  return showDialog<PdfNameResult>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: pal.sheet,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.cardRadius),
      title: Text(
        'Nama PDF',
        style: AppTheme.jakarta(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: pal.ink,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: nameController,
            autofocus: true,
            style: AppTheme.jakarta(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: pal.ink,
            ),
            decoration: const InputDecoration(
              labelText: 'Nama PDF',
              hintText: 'Masukkan nama PDF',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: watermarkController,
            style: AppTheme.jakarta(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: pal.ink,
            ),
            decoration: const InputDecoration(
              labelText: 'Watermark (opsional)',
              hintText: 'Contoh: SALINAN, kosongkan jika tidak perlu',
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Terisi otomatis dari pengaturan bawaan. Ubah atau kosongkan khusus untuk PDF ini.',
              style: AppTheme.jakarta(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: pal.body,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ValueListenableBuilder<bool>(
            valueListenable: makeSearchableNotifier,
            builder: (context, value, _) => CheckboxListTile(
              value: value,
              onChanged: (v) => makeSearchableNotifier.value = v ?? false,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: pal.sage,
              title: Text(
                'PDF Dapat Dicari (Tanam OCR)',
                style: AppTheme.jakarta(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: pal.ink,
                ),
              ),
              subtitle: Text(
                'Teks tiap halaman dapat dicari dan disalin secara offline.',
                style: AppTheme.jakarta(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: pal.body,
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () {
            final name = nameController.text.trim();
            if (name.isEmpty) return;
            final watermark = watermarkController.text.trim();
            Navigator.pop(
              ctx,
              PdfNameResult(
                name: name,
                watermarkText: watermark.isEmpty ? null : watermark,
                makeSearchable: makeSearchableNotifier.value,
              ),
            );
          },
          style: FilledButton.styleFrom(backgroundColor: pal.accent),
          child: const Text('Buat PDF'),
        ),
      ],
    ),
  );
}
