import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../config/app_theme.dart';
import 'group_dialogs.dart';
import 'people_scan.dart';

/// Lets the user say whose pages are being scanned. With [hasPages] those taken already move along.
/// [unlock] is asked before pages are added to someone whose scan is locked.
Future<void> showPeopleSheet(
  BuildContext context,
  PeopleScan people, {
  required bool hasPages,
  required Future<bool> Function(ScanPerson) unlock,
}) async {
  const pal = AppPalette.dark;
  final someoneElse = ScanPerson('');
  final chosen = await showModalBottomSheet<ScanPerson>(
    context: context,
    isScrollControlled: true,
    backgroundColor: pal.sheet,
    shape: RoundedRectangleBorder(borderRadius: AppRadius.sheetRadius),
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.75,
    ),
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
            child: Text(
              hasPages ? 'Lembar ini milik siapa?' : 'Scan siapa?',
              style: AppTheme.jakarta(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: pal.ink,
              ),
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: people.people.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) {
                  return ListTile(
                    leading: Icon(LucideIcons.pencil, size: 19, color: pal.ink),
                    title: _text('Tulis nama lain', pal.ink),
                    onTap: () => Navigator.pop(sheet, someoneElse),
                  );
                }
                final person = people.people[i - 1];
                final status = person.isScanned
                    ? 'Sudah discan, lembar baru ditambahkan'
                    : person.isAbsent
                    ? 'Tidak hadir'
                    : null;
                return ListTile(
                  leading: Icon(
                    person == people.current ? LucideIcons.check : null,
                    size: 19,
                    color: pal.ink,
                  ),
                  title: _text(
                    person.name,
                    status == null ? pal.ink : pal.body,
                  ),
                  subtitle: status == null
                      ? null
                      : Text(
                          status,
                          style: AppTheme.jakarta(
                            fontSize: 12.5,
                            color: pal.body,
                          ),
                        ),
                  trailing: person.number == null
                      ? null
                      : Text(
                          '${person.number}',
                          style: AppTheme.jakarta(
                            fontSize: 13.5,
                            color: pal.body,
                            tabular: true,
                          ),
                        ),
                  onTap: () => Navigator.pop(sheet, person),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
  if (chosen == null || !context.mounted) return;
  Future<void> choose(ScanPerson person) async {
    if (person == people.current || !person.isLocked || await unlock(person)) {
      people.choose(person);
    }
  }

  if (chosen != someoneElse) return choose(chosen);
  final name = await askName(
    context,
    title: 'Nama orang',
    initial: people.current.isListed ? '' : people.current.name,
    action: 'Pakai',
  );
  if (name != null) await choose(people.personNamed(name));
}

Text _text(String text, Color color) => Text(
  text,
  maxLines: 2,
  overflow: TextOverflow.ellipsis,
  style: AppTheme.jakarta(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: color,
  ),
);
