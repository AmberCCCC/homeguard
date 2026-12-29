import 'package:go_router/go_router.dart';

import '../providers/app_state.dart';
import '../screens/alerts/alerts_screen.dart';
import '../screens/appliance/add_appliance_screen.dart';
import '../screens/appliance/appliance_passport_screen.dart';
import '../screens/auth/login_register_screen.dart';
import '../screens/dashboard/safety_dashboard_screen.dart';
import '../screens/family/family_group_screen.dart';
import '../screens/floorplan/floor_plan_screen.dart';
import '../screens/guide/user_guide_screen.dart';
import '../screens/inspector/ai_safety_inspector_screen.dart';
import '../screens/inspector/inspection_detail_screen.dart';
import '../screens/inspector/inspection_history_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/shell/app_shell.dart';
import '../screens/sound/sound_guardian_screen.dart';
import 'popup_observer.dart';

GoRouter buildRouter(AppState appState) {
  return GoRouter(
    initialLocation: '/dashboard',
    observers: [PopupObserver()],
    refreshListenable: appState,
    redirect: (context, state) {
      final loggedIn = appState.isLoggedIn;
      final onLogin = state.matchedLocation == '/login';
      if (!loggedIn && !onLogin) return '/login';
      if (loggedIn && onLogin) return '/dashboard';
      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginRegisterScreen(),
      ),
      ShellRoute(
        observers: [PopupObserver()],
        builder: (context, state, child) =>
            AppShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (context, state) => const SafetyDashboardScreen(),
          ),
          GoRoute(
            path: '/inspector',
            builder: (context, state) => const AiSafetyInspectorScreen(),
          ),
          GoRoute(
            path: '/inspector/history',
            builder: (context, state) => const InspectionHistoryScreen(),
          ),
          GoRoute(
            path: '/inspector/history/:id',
            builder: (context, state) => InspectionDetailScreen(
              inspectionId: state.pathParameters['id']!,
            ),
          ),
          GoRoute(
            path: '/appliances',
            builder: (context, state) => const AppliancePassportScreen(),
          ),
          GoRoute(
            path: '/appliances/add',
            builder: (context, state) => const AddApplianceScreen(),
          ),
          GoRoute(
            path: '/appliances/edit/:id',
            builder: (context, state) => AddApplianceScreen(
              applianceId: state.pathParameters['id'],
            ),
          ),
          GoRoute(
            path: '/sound',
            builder: (context, state) => const SoundGuardianScreen(),
          ),
          GoRoute(
            path: '/floorplan',
            builder: (context, state) => const FloorPlanScreen(),
          ),
          GoRoute(
            path: '/family',
            builder: (context, state) => const FamilyGroupScreen(),
          ),
          GoRoute(
            path: '/alerts',
            builder: (context, state) => const AlertsScreen(),
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) => const SettingsScreen(),
          ),
          GoRoute(
            path: '/more',
            builder: (context, state) => const MoreScreen(),
          ),
          GoRoute(
            path: '/guide',
            builder: (context, state) => const UserGuideScreen(),
          ),
        ],
      ),
    ],
  );
}
