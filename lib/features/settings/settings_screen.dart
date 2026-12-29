import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../config/app_theme.dart';
import '../../config/app_version.dart';
import '../../models/app_settings.dart';
import '../../models/compression_level.dart';
import '../../models/recipe_extensions.dart';
import '../../services/file_service.dart';
import '../../services/settings_service.dart';
import '../../src/rust/pipeline/recipe.dart';

/// Modernized v2 SettingsScreen with target MB presets/slider, default filter,
/// PDF OCR/page-number/watermark defaults, theme mode selector, and Rust cache cleanup.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsService _settingsService = SettingsService();
  final FileService _fileService = FileService();

  AppSettings _settings = const AppSettings();
  final TextEditingController _watermarkController = TextEditingController();
  bool _isLoading = true;
  bool _isCleaning = false;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _watermarkController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final loaded = await _settingsService.loadSettings();
    if (!mounted) return;
    setState(() {
      _settings = loaded;
      _watermarkController.text = loaded.watermarkText ?? '';
      _isLoading = false;
    });
  }

  Future<void> _update(AppSettings Function(AppSettings) mutator) async {
    final next = mutator(_settings);
    setState(() => _settings = next);
    await _settingsService.saveSettings(next);
  }

  Future<void> _handleCleanupCache() async {
    setState(() => _isCleaning = true);
    try {
      final reclaimable = await _fileService.calculateOrphanedCacheSize();
      if (!mounted) return;
      setState(() => _isCleaning = false);

      if (reclaimable == 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tidak ada cache sisa yang perlu dibersihkan'),
          ),
        );
        return;
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text('Bersihkan Cache?'),
          content: Text(
            'Thumbnail lama dan salinan sementara tidak terpakai akan dihapus.\n\n'
            'Ruang yang dapat dibebaskan: ${_fileService.formatBytes(reclaimable)}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF4E7A5B),
              ),
              child: const Text('Bersihkan'),
            ),
          ],
        ),
      );

      if (confirmed != true) return;
      setState(() => _isCleaning = true);
      final freed = await _fileService.cleanupOrphanedCache();
      if (!mounted) return;
      setState(() => _isCleaning = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Berhasil membebaskan ${_fileService.formatBytes(freed)}',
          ),
          backgroundColor: const Color(0xFF4E7A5B),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isCleaning = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal membersihkan cache: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF16140F) : const Color(0xFFF6F4EF);
    final cardColor = isDark ? const Color(0xFF211E19) : Colors.white;
    final borderColor = isDark
        ? const Color(0xFF362F27)
        : const Color(0xFFE6E0D6);
    final inkColor = isDark ? const Color(0xFFF2ECE3) : const Color(0xFF1C1917);
    final muteColor = isDark
        ? const Color(0xFFA99C8C)
        : const Color(0xFF78716C);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        foregroundColor: inkColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, size: 20),
          tooltip: 'Kembali',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Pengaturan'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
              children: [
                _buildSectionLabel('PEMINDAIAN & EKSPOR', muteColor),
                const SizedBox(height: 8),
                _buildCard(
                  cardColor: cardColor,
                  borderColor: borderColor,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Target Ukuran PDF Bawaan',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: inkColor,
                                ),
                              ),
                              Text(
                                'Maks ${_settings.defaultTargetMb.toStringAsFixed(1)} MB',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFFC1502E),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: CompressionLevel.values.map((preset) {
                            final active =
                                (_settings.defaultTargetMb - preset.targetMb)
                                    .abs() <
                                0.15;
                            return Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () => _update(
                                    (s) => s.copyWith(
                                      defaultTargetMb: preset.targetMb,
                                    ),
                                  ),
                                  child: Container(
                                    height: 38,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: active
                                          ? inkColor
                                          : (isDark
                                                ? const Color(0xFF2B2720)
                                                : const Color(0xFFF2EEE7)),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          preset.label,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: active
                                                ? AppPalette.of(context).canvas
                                                : inkColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: inkColor,
                          thumbColor: inkColor,
                        ),
                        child: Slider(
                          value: _settings.defaultTargetMb.clamp(0.5, 8.0),
                          min: 0.5,
                          max: 8.0,
                          onChanged: (v) => setState(
                            () => _settings = _settings.copyWith(
                              defaultTargetMb: v,
                            ),
                          ),
                          onChangeEnd: (v) => _update(
                            (s) => s.copyWith(
                              defaultTargetMb: double.parse(
                                v.toStringAsFixed(1),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Divider(color: borderColor, height: 1),
                      SwitchListTile(
                        title: Text(
                          'Kamera DocScanner',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: inkColor,
                          ),
                        ),
                        subtitle: Text(
                          'Matikan untuk memakai pemindai Google',
                          style: TextStyle(fontSize: 12, color: muteColor),
                        ),
                        value: _settings.useInAppCamera,
                        activeThumbColor: const Color(0xFF4E7A5B),
                        onChanged: (v) =>
                            _update((s) => s.copyWith(useInAppCamera: v)),
                      ),
                      Divider(color: borderColor, height: 1),
                      ListTile(
                        title: Text(
                          'Filter Otomatis Setelah Scan',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: inkColor,
                          ),
                        ),
                        subtitle: Text(
                          'Diterapkan non-destruktif pada halaman baru',
                          style: TextStyle(fontSize: 12, color: muteColor),
                        ),
                        trailing: SizedBox(
                          width: 118,
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<DocumentFilter>(
                              isExpanded: true,
                              alignment: AlignmentDirectional.centerEnd,
                              value: _settings.defaultFilter,
                              onChanged: (flt) {
                                if (flt != null) {
                                  _update(
                                    (s) => s.copyWith(defaultFilter: flt),
                                  );
                                }
                              },
                              items: DocumentFilter.values
                                  .map(
                                    (f) => DropdownMenuItem(
                                      value: f,
                                      child: Text(
                                        f.uiLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFC1502E),
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _buildSectionLabel('OPSI PDF BAWAAN', muteColor),
                const SizedBox(height: 8),
                _buildCard(
                  cardColor: cardColor,
                  borderColor: borderColor,
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: Text(
                          'PDF Dapat Dicari (Tanam OCR)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: inkColor,
                          ),
                        ),
                        subtitle: Text(
                          'Sisipkan teks tak terlihat agar PDF dapat dicari',
                          style: TextStyle(fontSize: 12, color: muteColor),
                        ),
                        value: _settings.autoOcrOnExport,
                        activeThumbColor: Colors.white,
                        activeTrackColor: const Color(0xFF4E7A5B),
                        onChanged: (v) =>
                            _update((s) => s.copyWith(autoOcrOnExport: v)),
                      ),
                      Divider(color: borderColor, height: 1),
                      SwitchListTile(
                        title: Text(
                          'Nomor Halaman',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: inkColor,
                          ),
                        ),
                        subtitle: Text(
                          'Tampilkan penomoran "1 / N" di bagian bawah halaman',
                          style: TextStyle(fontSize: 12, color: muteColor),
                        ),
                        value: _settings.showPageNumbers,
                        activeThumbColor: Colors.white,
                        activeTrackColor: const Color(0xFF4E7A5B),
                        onChanged: (v) =>
                            _update((s) => s.copyWith(showPageNumbers: v)),
                      ),
                      Divider(color: borderColor, height: 1),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: TextField(
                          controller: _watermarkController,
                          decoration: const InputDecoration(
                            labelText: 'Teks Watermark Bawaan (opsional)',
                            hintText: 'Misal: SALINAN atau Nama/NIM',
                          ),
                          onChanged: (value) {
                            final trimmed = value.trim();
                            _update(
                              (s) => trimmed.isEmpty
                                  ? s.copyWith(clearWatermarkText: true)
                                  : s.copyWith(watermarkText: trimmed),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _buildSectionLabel('TAMPILAN & PENYIMPANAN', muteColor),
                const SizedBox(height: 8),
                _buildCard(
                  cardColor: cardColor,
                  borderColor: borderColor,
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(
                          LucideIcons.sunMoon,
                          color: inkColor,
                          size: 20,
                        ),
                        title: Text(
                          'Tema Aplikasi',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: inkColor,
                          ),
                        ),
                        subtitle: Text(
                          'Diterapkan konsisten di Beranda, Editor, Potong, & Ekspor',
                          style: TextStyle(fontSize: 12, color: muteColor),
                        ),
                        trailing: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _settings.themePreference,
                            onChanged: (val) {
                              if (val != null) {
                                _update(
                                  (s) => s.copyWith(themePreference: val),
                                );
                              }
                            },
                            items: const [
                              DropdownMenuItem(
                                value: 'system',
                                child: Text('Sistem'),
                              ),
                              DropdownMenuItem(
                                value: 'light',
                                child: Text('Terang'),
                              ),
                              DropdownMenuItem(
                                value: 'dark',
                                child: Text('Gelap'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Divider(color: borderColor, height: 1),
                      ListTile(
                        leading: const Icon(
                          LucideIcons.hardDrive,
                          color: Color(0xFF4E7A5B),
                          size: 20,
                        ),
                        title: Text(
                          'Bersihkan File Sementara',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: inkColor,
                          ),
                        ),
                        subtitle: Text(
                          'Hapus thumbnail lama & salinan cache tidak terpakai',
                          style: TextStyle(fontSize: 12, color: muteColor),
                        ),
                        trailing: _isCleaning
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                LucideIcons.chevronRight,
                                color: muteColor,
                                size: 18,
                              ),
                        onTap: _isCleaning ? null : _handleCleanupCache,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _buildSectionLabel('TENTANG APLIKASI', muteColor),
                const SizedBox(height: 8),
                _buildCard(
                  cardColor: cardColor,
                  borderColor: borderColor,
                  child: ListTile(
                    leading: const Icon(
                      LucideIcons.shieldCheck,
                      color: Color(0xFF4E7A5B),
                      size: 20,
                    ),
                    title: Text(
                      'DocScanner $appVersion',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: inkColor,
                      ),
                    ),
                    subtitle: Text(
                      'Dokumen diproses dan disimpan di HP ini. Aplikasi ini '
                      'tidak punya izin internet. Pemindai Google, kalau '
                      'dipakai, adalah bagian dari Google Play.',
                      style: TextStyle(fontSize: 12, color: muteColor),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _buildCard(
                  cardColor: cardColor,
                  borderColor: borderColor,
                  child: ListTile(
                    title: Text(
                      'Lisensi',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: inkColor,
                      ),
                    ),
                    subtitle: Text(
                      'Font dan paket yang dipakai aplikasi ini',
                      style: TextStyle(fontSize: 12, color: muteColor),
                    ),
                    trailing: Icon(
                      LucideIcons.chevronRight,
                      color: muteColor,
                      size: 18,
                    ),
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: 'DocScanner',
                      applicationVersion: appVersion,
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildSectionLabel(String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: color,
        ),
      ),
    );
  }

  Widget _buildCard({
    required Color cardColor,
    required Color borderColor,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor),
      ),
      // Lets the ripple of a row show on the card.
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}
