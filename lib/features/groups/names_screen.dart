import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/doc_group.dart';

/// Edits the names of the people in a group, one per line, so that a whole class can be pasted at
/// once. Returns the new list, or null when it was left without saving.
class NamesScreen extends StatefulWidget {
  final DocGroup group;

  const NamesScreen({super.key, required this.group});

  @override
  State<NamesScreen> createState() => _NamesScreenState();
}

class _NamesScreenState extends State<NamesScreen> {
  late final _text = TextEditingController(text: widget.group.names.join('\n'));
  late List<String> _names = widget.group.names;

  bool get _isChanged => _names.join('\n') != widget.group.names.join('\n');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Simpan perubahan daftar nama?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Buang'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (leave != null && mounted) Navigator.pop(context, leave ? null : _names);
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    final seen = <String>{};
    final twins = _names
        .where((name) => !seen.add(name.trim().toLowerCase()))
        .length;
    return PopScope(
      canPop: !_isChanged,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: pal.canvas,
        appBar: AppBar(title: const Text('Daftar nama')),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Tempel dari Excel atau WhatsApp, satu nama per baris. '
                  'Daftar ini dipakai semua grup di dalam '
                  '"${widget.group.name}".',
                  style: AppTheme.jakarta(fontSize: 13, color: pal.body),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: Semantics(
                    label: 'Daftar nama',
                    child: TextField(
                      controller: _text,
                      expands: true,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.words,
                      textAlignVertical: TextAlignVertical.top,
                      onChanged: (text) =>
                          setState(() => _names = parseNames(text)),
                      style: AppTheme.jakarta(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: pal.ink,
                        height: 1.6,
                      ),
                      decoration: const InputDecoration(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  twins == 0
                      ? '${_names.length} nama'
                      : '${_names.length} nama, $twins kembar',
                  style: AppTheme.jakarta(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: twins == 0 ? pal.body : pal.amberLabel,
                    tabular: true,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _isChanged
                      ? () => Navigator.pop(context, _names)
                      : null,
                  child: const Text('Simpan daftar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
