// ignore_for_file: invalid_use_of_internal_member, invalid_use_of_protected_member
import 'package:coba_aplikasi_flutter/services/file_service.dart';
import 'package:coba_aplikasi_flutter/services/library/json_library_store.dart';
import 'package:coba_aplikasi_flutter/services/library/open_library.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.dart';
import 'package:coba_aplikasi_flutter/src/rust/frb_generated.io.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real library next to [RustLib], which tests may replace by a mock.
class _RealRust
    extends BaseEntrypoint<RustLibApi, RustLibApiImpl, RustLibWire> {
  @override
  ApiImplConstructor<RustLibApiImpl, RustLibWire> get apiImplConstructor =>
      RustLibApiImpl.new;

  @override
  WireConstructor<RustLibWire> get wireConstructor =>
      RustLibWire.fromExternalLibrary;

  @override
  Future<void> executeRustInitializers() async {}

  @override
  ExternalLibraryLoaderConfig get defaultExternalLibraryLoaderConfig =>
      RustLib.kDefaultExternalLibraryLoaderConfig;

  @override
  String get codegenVersion => RustLib.instance.codegenVersion;

  @override
  int get rustContentHash => RustLib.instance.rustContentHash;
}

_RealRust? _rust;

/// Rust as it is in the app. Needs `cargo build --release` in `rust/`.
RustLibApi get realRust => _rust!.api;

/// Saves in the database, without the daily backup, which would still run when a test deletes its
/// folder.
Future<void> useRustStore() async {
  if (_rust == null) {
    final rust = _RealRust();
    await rust.initImpl();
    _rust = rust;
  }
  FileService.forgetStores();
  FileService.openStore = (folder, onRepair) =>
      openLibrary(folder, onRepair, rust: realRust, backsUp: false);
}

/// Saves in the JSON lists, as the app does while it cannot move them into the database.
void useJsonStore() {
  FileService.forgetStores();
  FileService.openStore = (folder, onRepair) async =>
      JsonLibraryStore(folder, onRepair: onRepair);
}

/// Runs the tests in [body] once with each way to save the library.
void forEachStore(void Function() body) {
  group('database:', () {
    setUpAll(useRustStore);
    body();
  });
  group('JSON lists:', () {
    setUpAll(useJsonStore);
    tearDownAll(useRustStore);
    body();
  });
}

bool _isMocked = false;

/// Replaces Rust by [api] for everything but the library. Unlike [RustLib.initMock] it may be called
/// again, as [forEachStore] does.
void mockRust(RustLibApi api) {
  if (!_isMocked) RustLib.initMock(api: api);
  _isMocked = true;
}
