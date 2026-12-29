import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'config/app_routes.dart';
import 'config/app_theme.dart';
import 'models/app_settings.dart';
import 'services/settings_service.dart';
import 'src/rust/frb_generated.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(fontLicense);
  await RustLib.init();
  await SettingsService().loadSettings();

  runApp(const DocScannerApp());
}

/// The license of the bundled font, for the license page in Settings.
Stream<LicenseEntry> fontLicense() async* {
  yield LicenseEntryWithLineBreaks([
    'Plus Jakarta Sans',
  ], await rootBundle.loadString('assets/fonts/OFL.txt'));
}

class DocScannerApp extends StatelessWidget {
  const DocScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppSettings>(
      valueListenable: SettingsService.notifier,
      builder: (context, settings, _) {
        return MaterialApp(
          title: 'DocScanner',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: settings.flutterThemeMode,
          initialRoute: AppRoutes.splash,
          // By default Flutter also opens '/' below '/splash'. That second home screen would
          // show an outdated library on back, and could overwrite the current one.
          onGenerateInitialRoutes: (name) => [
            AppRoutes.generateRoute(RouteSettings(name: name)),
          ],
          onGenerateRoute: AppRoutes.generateRoute,
          builder: (context, child) {
            final brightness = Theme.of(context).brightness;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (brightness == Brightness.dark
                          ? SystemUiOverlayStyle.light
                          : SystemUiOverlayStyle.dark)
                      .copyWith(statusBarColor: Colors.transparent),
              child: child!,
            );
          },
        );
      },
    );
  }
}
