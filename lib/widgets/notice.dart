import 'package:flutter/material.dart';

import '../config/app_theme.dart';

/// Tells that something worked, with an optional button to go on from there.
void showDone(
  BuildContext context,
  String text, {
  ({String label, VoidCallback onPressed})? action,
}) => ScaffoldMessenger.of(context).showSnackBar(
  SnackBar(
    backgroundColor: AppColors.sage,
    persist: action == null ? null : false,
    action: action == null
        ? null
        : SnackBarAction(
            label: action.label,
            textColor: Colors.white,
            onPressed: action.onPressed,
          ),
    content: Text(text, style: const TextStyle(color: Colors.white)),
  ),
);

/// Tells in plain words that something went wrong. What exactly goes to the log, as [error].
/// Nothing is shown when the screen of [context] is gone by now.
void showFailure(
  BuildContext context,
  String text, {
  Object? error,
  Duration? duration,
}) {
  if (error != null) debugPrint('$text $error');
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: AppColors.crimson,
      duration: duration ?? const Duration(seconds: 4),
      content: Text(text, style: const TextStyle(color: Colors.white)),
    ),
  );
}
