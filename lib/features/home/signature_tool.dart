import 'dart:io';

import 'package:flutter/material.dart';

import '../../services/file_service.dart';
import '../signature/signature_actions_sheet.dart';
import '../signature/signature_library_screen.dart';
import '../signature/signature_screen.dart';
import 'home_sheets.dart';

/// Lets the user draw a signature or look at the saved ones. Returns whether a document should be
/// signed instead.
Future<bool> openSignatureTool(
  BuildContext context,
  FileService files, {
  required bool hasDocuments,
}) async {
  final task = await askSignatureTask(context, hasDocuments: hasDocuments);
  if (!context.mounted) return false;
  switch (task) {
    case SignatureTask.create:
      final path = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => SignatureScreen(fileService: files)),
      );
      if (path != null && context.mounted) {
        await showSignatureActionsSheet(
          context,
          file: File(path),
          fileService: files,
        );
      }
    case SignatureTask.showSaved:
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => SignatureLibraryScreen(fileService: files),
        ),
      );
    case SignatureTask.signDocument:
      return true;
    case null:
  }
  return false;
}
