import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'firebase_options.dart';
import 'providers/app_state.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase Authentication, Cloud Firestore and Cloud Storage backend
  // (Section 2.3.2 / System Architecture Diagram, Section 4.4).
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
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
        title: 'HomeGuard AI',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        routerConfig: router,
      ),
    );
  }
}
