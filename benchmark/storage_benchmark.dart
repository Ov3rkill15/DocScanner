// ignore_for_file: avoid_print
// Measures the list of documents: reading, changing and saving it, and what the group screen does.
//
// Run with `flutter test benchmark/storage_benchmark.dart`. This is debug-mode Dart on a computer,
// so compare the numbers only with each other, before and after a change.
import 'dart:io';

import 'package:coba_aplikasi_flutter/features/groups/people_export.dart';
import 'package:coba_aplikasi_flutter/models/doc_group.dart';
import 'package:coba_aplikasi_flutter/services/ocr_service.dart';
import 'package:coba_aplikasi_flutter/models/scan_document.dart';
import 'package:coba_aplikasi_flutter/models/scan_page.dart';
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _runs = 9;

OcrResult _ocr() => OcrResult(
  fullText: List.filled(45, 'laporan praktikum fisika dasar').join('\n'),
  imageWidth: 1654,
  imageHeight: 2339,
  blocks: const [],
  lines: [
    for (var i = 0; i < 45; i++)
      OcrLine(
        text: 'laporan praktikum fisika dasar',
        left: 120.5,
        top: 100.0 + i * 48,
        width: 1100.25,
        height: 36.75,
      ),
  ],
);

Future<double> _median(Future<void> Function() step) async {
  final times = <double>[];
  for (var i = 0; i < _runs; i++) {
    final watch = Stopwatch()..start();
    await step();
    times.add(watch.elapsedMicroseconds / 1000);
  }
  times.sort();
  return times[_runs ~/ 2];
}

void main() {
  test('storage', () async {
    print(
      '| People x sheets | Text known | List KB | Load ms | Save ms '
      '| Save one new person ms | Number and search ms |',
    );
    print('| --- | --- | ---: | ---: | ---: | ---: | ---: |');
    for (final (people, hasOcr) in [
      (40, false),
      (200, false),
      (200, true),
      (1000, true),
    ]) {
      final dir = Directory.systemTemp.createTempSync('storage_benchmark');
      final files = FileService(baseDirOverride: () async => dir);
      final names = [for (var i = 0; i < people; i++) 'Mahasiswa $i'];
      final group = DocGroup(id: 'g', name: 'Kelas', names: names);
      await files.saveGroups([group]);
      final documents = [
        for (var i = 0; i < people; i++)
          ScanDocument(
            id: 'doc$i',
            name: names[i],
            folderPath: '${dir.path}/doc$i',
            groupId: 'g',
            createdAt: DateTime(2026, 1, 1, 0, 0, i),
            pages: [
              for (var j = 0; j < 4; j++)
                ScanPage(
                  id: 'p${i}_$j',
                  imagePath: '${dir.path}/doc$i/orig_p$j.jpg',
                  orderIndex: j,
                  cachedOcr: hasOcr ? _ocr() : null,
                ),
            ],
          ),
      ];
      await files.saveDocuments(documents);
      final load = await _median(files.loadDocuments);
      final save = await _median(() => files.saveDocuments(documents));
      // What `savePerson` does to the lists for each new person, without the photos.
      final person = await _median(() async {
        await files.loadDocuments();
        final all = await files.loadDocuments();
        await files.saveDocuments(all);
        await files.forgetPerson('g', (name: 'Seseorang', number: null));
      });
      final screen = await _median(() async {
        final tree = GroupTree([group], documents);
        tree.peopleIn('g');
        pdfFolders(tree, 'g');
        files.searchDocuments(documents, 'fisika');
      });
      final size = File('${dir.path}/documents.json').lengthSync() ~/ 1024;
      String ms(double value) => value.toStringAsFixed(1);
      print(
        '| $people x 4 | ${hasOcr ? 'yes' : 'no'} | $size | ${ms(load)} '
        '| ${ms(save)} | ${ms(person)} | ${ms(screen)} |',
      );
      dir.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
