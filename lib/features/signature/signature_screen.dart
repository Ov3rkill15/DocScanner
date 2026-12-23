import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:signature/signature.dart';
import '../../config/app_theme.dart';
import '../../services/file_service.dart';
import '../../services/signature_export_service.dart';

/// Drawing pad modal for creating a transparent PNG signature with 4 ink colors and 1.0-4.0 px stroke width.
/// Follows Light / Dark theme consistently while keeping the signing paper surface crisp white.
class SignatureScreen extends StatefulWidget {
  final String? pdfPath;
  final Color initialColor;
  final double initialStrokeWidth;
  final FileService? fileService;

  const SignatureScreen({
    super.key,
    this.pdfPath,
    this.initialColor = AppColors.penBlack,
    this.initialStrokeWidth = 2.4,
    this.fileService,
  });

  @override
  State<SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<SignatureScreen> {
  static const List<Color> _inkOptions = [
    AppColors.penBlack,
    AppColors.penBlue,
    AppColors.penSage,
    AppColors.penBrown,
  ];

  late Color _penColor;
  late double _penWidth;
  late SignatureController _signatureController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _penColor = widget.initialColor;
    _penWidth = widget.initialStrokeWidth.clamp(1.0, 4.0);
    _signatureController = SignatureController(
      penStrokeWidth: _penWidth,
      penColor: _penColor,
      exportBackgroundColor: Colors.transparent,
      exportPenColor: _penColor,
    );
  }

  @override
  void dispose() {
    _signatureController.dispose();
    super.dispose();
  }

  void _rebuildController({Color? color, double? width}) {
    final oldPoints = List<Point>.from(_signatureController.points);
    final oldCtrl = _signatureController;
    final nextColor = color ?? _penColor;
    final nextWidth = (width ?? _penWidth).clamp(1.0, 4.0);

    setState(() {
      _penColor = nextColor;
      _penWidth = nextWidth;
      _signatureController = SignatureController(
        penStrokeWidth: nextWidth,
        penColor: nextColor,
        exportBackgroundColor: Colors.transparent,
        exportPenColor: nextColor,
        points: oldPoints,
      );
    });
    oldCtrl.dispose();
  }

  Future<void> _saveSignature() async {
    if (_signatureController.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gambar tanda tangan terlebih dahulu')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final Uint8List? bytes = await SignatureExportService.renderDrawing(
        points: _signatureController.points,
        penColor: _penColor,
        penWidth: _penWidth,
      );
      if (bytes == null) {
        if (mounted) setState(() => _isSaving = false);
        return;
      }

      final sigDir = await (widget.fileService ?? FileService())
          .getSignaturesDirectory();
      final filePath = p.join(
        sigDir.path,
        'signature_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await File(filePath).writeAsBytes(bytes);

      if (!mounted) return;
      Navigator.pop(context, filePath);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal menyimpan tanda tangan: $e'),
          backgroundColor: AppColors.crimson,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final widthLabel = _penWidth.toStringAsFixed(1).replaceAll('.', ',');

    return Scaffold(
      backgroundColor: pal.canvas,
      appBar: AppBar(
        backgroundColor: pal.canvas,
        foregroundColor: pal.ink,
        leading: IconButton(
          icon: Icon(LucideIcons.x, size: 20, color: pal.ink),
          tooltip: 'Tutup',
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Buat Tanda Tangan',
          style: AppTheme.jakarta(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: pal.ink,
          ),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Goreskan tanda tangan di atas kertas putih di bawah ini',
                style: AppTheme.jakarta(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: pal.body,
                ),
              ),
              const SizedBox(height: 12),
              // Signing paper stays crisp white so actual ink color previews accurately
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: pal.border, width: 1.5),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      Positioned(
                        left: 28,
                        right: 28,
                        bottom: 54,
                        child: Container(
                          height: 1,
                          color: AppColors.hair,
                        ),
                      ),
                      Signature(
                        controller: _signatureController,
                        backgroundColor: Colors.transparent,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: pal.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: pal.border),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Text(
                          'Warna pena',
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: pal.ink,
                          ),
                        ),
                        const Spacer(),
                        ..._inkOptions.map((c) {
                          final selected = c.toARGB32() == _penColor.toARGB32();
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _rebuildController(color: c),
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Center(
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: c,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: selected
                                          ? pal.ink
                                          : Colors.white.withValues(alpha: 0.5),
                                      width: selected ? 2.5 : 1.2,
                                    ),
                                    boxShadow: selected
                                        ? [
                                            BoxShadow(
                                              color: c.withValues(alpha: 0.40),
                                              blurRadius: 0,
                                              spreadRadius: 2,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          'Ketebalan',
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: pal.ink,
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: pal.accent,
                              thumbColor: pal.accent,
                              inactiveTrackColor: pal.track,
                            ),
                            child: Slider(
                              value: _penWidth,
                              min: 1.0,
                              max: 4.0,
                              divisions: 30,
                              onChanged: (v) => _rebuildController(
                                width: double.parse(v.toStringAsFixed(1)),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text(
                            '$widthLabel px',
                            textAlign: TextAlign.right,
                            style: AppTheme.jakarta(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: pal.body,
                              tabular: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      onPressed: () => _signatureController.clear(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: pal.ink,
                        backgroundColor: pal.surface,
                        side: BorderSide(color: pal.border, width: 1.5),
                      ),
                      icon: Icon(LucideIcons.eraser, size: 17, color: pal.ink),
                      label: Text(
                        'Ulangi',
                        style: AppTheme.jakarta(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: pal.ink,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: _isSaving ? null : _saveSignature,
                        style: FilledButton.styleFrom(
                          backgroundColor: pal.accent,
                          foregroundColor: Colors.white,
                        ),
                        icon: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(LucideIcons.check, size: 18),
                        label: Text(
                          'Simpan Tanda Tangan',
                          style: AppTheme.jakarta(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
