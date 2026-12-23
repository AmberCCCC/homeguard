import 'dart:math' as math;

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'firebase_options.dart';
import 'providers/app_state.dart';
import 'services/alert_notifications.dart';
import 'services/ui_prefs.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase Authentication, Cloud Firestore and Cloud Storage backend
  // (Section 2.3.2 / System Architecture Diagram, Section 4.4).
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await UiPrefs.instance.load();
  await AlertNotifications.init();
  final appState = AppState();
  await appState.bootstrap();
  runApp(HomeGuardApp(appState: appState));
}

class HomeGuardApp extends StatefulWidget {
  final AppState appState;
  const HomeGuardApp({super.key, required this.appState});

  @override
  State<HomeGuardApp> createState() => _HomeGuardAppState();
}

class _HomeGuardAppState extends State<HomeGuardApp> {
  late final router = buildRouter(widget.appState);

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: widget.appState,
      child: MaterialApp.router(
        title: 'Home Safety Inspection System',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        themeMode: ThemeMode.dark,
        routerConfig: router,
        builder: (context, child) => FitToWindow(child: child ?? const SizedBox()),
      ),
    );
  }
}

/// Scales the whole desktop layout with the window, like the approved HTML
/// prototype: the UI is designed at 1440x860 and zoomed between 62% and
/// 125% so a full page fits any screen. Phones and tablets (< 1024 px) keep
/// native sizing so touch targets stay readable.
class FitToWindow extends StatelessWidget {
  final Widget child;
  const FitToWindow({super.key, required this.child});

  static const designWidth = 1440.0;
  static const designHeight = 860.0;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final w = mq.size.width, h = mq.size.height;
    if (w < 1024 || h <= 0) return child;
    final z = math.min(w / designWidth, h / designHeight).clamp(0.62, 1.25);
    if ((z - 1).abs() < 0.02) return child;
    final logical = Size(w / z, h / z);
    return ColoredBox(
      color: AppColors.background,
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(
          size: logical,
          child: MediaQuery(
            data: mq.copyWith(size: logical),
            child: child,
          ),
        ),
      ),
    );
  }
}
