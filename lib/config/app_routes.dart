import 'package:flutter/material.dart';

import '../features/crop/crop_screen.dart';
import '../features/editor/editor_screen.dart';
import '../features/home/home_screen.dart';
import '../features/id_card/id_card_mode_screen.dart';
import '../features/inspector/inspector_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/signature/signature_screen.dart';
import '../features/splash/splash_screen.dart';
import '../models/scan_document.dart';
import '../src/rust/pipeline/recipe.dart';

/// Named route constants for DocScanner v2 Dual-Mode Studio.
class AppRoutes {
  AppRoutes._();

  static const String splash = '/splash';
  static const String home = '/';
  static const String crop = '/crop';
  static const String editor = '/editor';
  static const String idCardMode = '/id-card-mode';
  static const String inspector = '/inspector';
  static const String signature = '/signature';
  static const String settings = '/settings';

  static Route<dynamic> generateRoute(RouteSettings routeSettings) {
    switch (routeSettings.name) {
      case splash:
        return PageRouteBuilder(
          settings: routeSettings,
          pageBuilder: (_, _, _) => const SplashScreen(),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
        );

      case home:
        return _buildRoute(const HomeScreen(), routeSettings);

      case crop:
        final arg = routeSettings.arguments;
        if (arg is Map<String, dynamic>) {
          return _buildRoute(
            CropScreen(
              imagePath: arg['imagePath'] as String,
              initialRotationQuarters:
                  (arg['rotationQuarters'] as int?) ?? 0,
            ),
            routeSettings,
          );
        }
        return _buildRoute(
          CropScreen(imagePath: arg as String),
          routeSettings,
        );

      case editor:
        final arg = routeSettings.arguments;
        if (arg is ScanDocument) {
          return _buildRoute(EditorScreen(document: arg), routeSettings);
        }
        final args = (arg as Map<String, dynamic>?) ?? const {};
        return _buildRoute(
          EditorScreen(
            document: args['document'] as ScanDocument?,
            imagePaths: args['imagePaths'] as List<String>?,
            fromScan: args['fromScan'] as bool? ?? false,
            documentId: args['documentId'] as String?,
            pageIds: args['pageIds'] as List<String>?,
            initialDocumentName: args['documentName'] as String?,
            initialCategory: (args['category'] as String?) ??
                DocumentCategories.document,
            groupId: args['groupId'] as String?,
            autoOpenInspectorTab:
                args['autoOpenInspectorTab'] as InspectorTab?,
          ),
          routeSettings,
        );

      case idCardMode:
        return _buildRoute(const IdCardModeScreen(), routeSettings);

      case inspector:
        final args = routeSettings.arguments as Map<String, dynamic>;
        return _buildRoute(
          InspectorScreen(
            recipe: args['recipe'] as PageEditRecipe,
            initialTab:
                (args['initialTab'] as InspectorTab?) ?? InspectorTab.ocr,
          ),
          routeSettings,
        );

      case signature:
        final pdfPath = routeSettings.arguments as String?;
        return _buildRoute(SignatureScreen(pdfPath: pdfPath), routeSettings);

      case AppRoutes.settings:
        return _buildRoute(const SettingsScreen(), routeSettings);

      default:
        return _buildRoute(const HomeScreen(), routeSettings);
    }
  }

  /// The app's page transition for a screen without a named route.
  static Route<dynamic> page(Widget page) =>
      _buildRoute(page, const RouteSettings());

  /// Fast, lightweight 190ms fade + subtle slide transition for 120Hz responsiveness.
  static Route<dynamic> _buildRoute(Widget page, RouteSettings routeSettings) {
    return PageRouteBuilder(
      settings: routeSettings,
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final disable =
            MediaQuery.maybeOf(context)?.disableAnimations ?? false;
        if (disable) {
          return child;
        }
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final slide = Tween<Offset>(
          begin: const Offset(0.06, 0.0),
          end: Offset.zero,
        ).animate(curved);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: slide,
            child: child,
          ),
        );
      },
      transitionDuration: const Duration(milliseconds: 190),
      reverseTransitionDuration: const Duration(milliseconds: 160),
    );
  }
}
