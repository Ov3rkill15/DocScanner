import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../config/app_theme.dart';
import '../../widgets/app_logo.dart';
import '../home/home_screen.dart';

/// Fast (450ms) theme-consistent splash screen honoring MediaQuery.disableAnimations.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _logoScale;
  late final Animation<double> _scanProgress;
  late final Animation<double> _wordmarkOpacity;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );

    _logoOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
    );
    _logoScale = Tween<double>(begin: 0.92, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.45, curve: Curves.easeOutQuart),
      ),
    );
    _scanProgress =
        TweenSequence<double>([
          TweenSequenceItem(
            tween: Tween(
              begin: 0.18,
              end: 0.82,
            ).chain(CurveTween(curve: Curves.easeInOutCubic)),
            weight: 60,
          ),
          TweenSequenceItem(
            tween: Tween(
              begin: 0.82,
              end: BrandMark.restScanProgress,
            ).chain(CurveTween(curve: Curves.easeOutCubic)),
            weight: 40,
          ),
        ]).animate(
          CurvedAnimation(
            parent: _controller,
            curve: const Interval(0.15, 0.85),
          ),
        );
    _wordmarkOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.40, 0.90, curve: Curves.easeOut),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _goHome();
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.of(context).disableAnimations) {
        _controller.value = 1.0;
        Future.delayed(const Duration(milliseconds: 80), _goHome);
      } else {
        _controller.forward();
      }
    });
  }

  void _goHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    final disableMotion = MediaQuery.of(context).disableAnimations;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            const HomeScreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: Duration(milliseconds: disableMotion ? 0 : 180),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pal = AppPalette.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: pal.systemOverlay,
      child: Scaffold(
        backgroundColor: pal.canvas,
        body: Center(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Opacity(
                    opacity: _logoOpacity.value,
                    child: Transform.scale(
                      scale: _logoScale.value,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(color: pal.border),
                        ),
                        child: BrandMark(
                          size: 92,
                          scanProgress: _scanProgress.value,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  FadeTransition(
                    opacity: _wordmarkOpacity,
                    child: Column(
                      children: [
                        AppWordmark(fontSize: 24, color: pal.ink),
                        const SizedBox(height: 6),
                        Text(
                          'Pindai tajam, proses di perangkat.',
                          style: AppTheme.jakarta(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: pal.body,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
