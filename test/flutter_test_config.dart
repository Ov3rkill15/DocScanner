import 'dart:async';

import 'support/stores.dart';

/// Every test saves its library the way the app does, also those that replace the rest of Rust.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await useRustStore();
  await testMain();
}
