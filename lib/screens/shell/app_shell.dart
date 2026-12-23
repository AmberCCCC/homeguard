// App navigation shell, mobile-first:
//
//   phone   (< 600 px)     app bar + bottom navigation bar (5 tabs; the
//                          less-used sections live under "More")
//   tablet  (600-1024 px)  navigation rail with every section
//   desktop (>= 1024 px)   slim dark dock that expands on hover, plus a
//                          header with breadcrumb, command palette (Ctrl+K),
//                          AI status and alert bell
//
// Every page is themed with its module colour (Inspector teal, Appliances
// amber, ...), which drives its card edges and primary buttons. An unread
// critical alert puts the shell in "alert mode": a red banner and edge.
//
// On phones, sub-pages show a back arrow and the system Back button goes
// to the parent page instead of closing the app.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/sfx/sfx.dart';
import '../../services/ui_prefs.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/responsive.dart';
import 'intro_tour.dart';

class _NavItem {
  final IconData icon;
  final String label;
  final String path;
  const _NavItem(this.icon, this.label, this.path);
}

/// Every section, as shown in the tablet rail and the desktop sidebar.
const _navItems = [
  _NavItem(Icons.space_dashboard_rounded, 'Safety Dashboard', '/dashboard'),
  _NavItem(Icons.photo_camera_rounded, 'AI Safety Inspector', '/inspector'),
  _NavItem(Icons.history_rounded, 'Inspection History', '/inspector/history'),
  _NavItem(Icons.kitchen_rounded, 'Appliance Passport', '/appliances'),
  _NavItem(Icons.graphic_eq_rounded, 'Sound Guardian', '/sound'),
  _NavItem(Icons.grid_view_rounded, 'Floor Plan & Escape', '/floorplan'),
  _NavItem(Icons.groups_rounded, 'Family Group', '/family'),
  _NavItem(Icons.notifications_active_rounded, 'Alerts', '/alerts'),
];

/// The phone's bottom navigation tabs.
class _Tab {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final String path;
  final bool Function(String location) owns;
  const _Tab(this.icon, this.selectedIcon, this.label, this.path, this.owns);
}

final _tabs = [
  _Tab(Icons.space_dashboard_outlined, Icons.space_dashboard_rounded, 'Home', '/dashboard',
      (l) => l.startsWith('/dashboard')),
  _Tab(Icons.photo_camera_outlined, Icons.photo_camera_rounded, 'Inspect', '/inspector',
      (l) => l.startsWith('/inspector')),
  _Tab(Icons.grid_view_outlined, Icons.grid_view_rounded, 'Floor Plan', '/floorplan',
      (l) => l.startsWith('/floorplan')),
  _Tab(Icons.kitchen_outlined, Icons.kitchen_rounded, 'Appliances', '/appliances',
      (l) => l.startsWith('/appliances')),
  _Tab(Icons.menu_rounded, Icons.menu_open_rounded, 'More', '/more',
      (l) => const ['/more', '/sound', '/family', '/alerts', '/settings', '/guide']
          .any((p) => l.startsWith(p))),
];

/// Where Back goes from a sub-page (null at the top of a section).
String? parentLocation(String location) {
  if (location.startsWith('/inspector/history/')) return '/inspector/history';
  if (location == '/inspector/history') return '/inspector';
  if (location.startsWith('/appliances/')) return '/appliances';
  if (const ['/sound', '/family', '/alerts', '/settings', '/guide'].contains(location)) return '/more';
  return null;
}

String titleFor(String location) {
  if (location.startsWith('/inspector/history/')) return 'Inspection';
  if (location.startsWith('/appliances/add')) return 'Add Appliance';
  if (location.startsWith('/appliances/edit')) return 'Edit Appliance';
  if (location == '/more') return 'More';
  if (location.startsWith('/guide')) return 'User Guide';
  if (location.startsWith('/settings')) return 'Settings';
  for (final item in _navItems.reversed) {
    if (location == item.path || location.startsWith('${item.path}/')) return item.label;
  }
  return 'Home Safety Inspection System';
}

/// "SENTINEL / INSPECTOR / HISTORY" breadcrumb for the header.
String _crumbFor(String location) {
  final parts = location.split('/').where((p) => p.isNotEmpty).toList();
  if (parts.length > 2) parts.removeRange(2, parts.length);
  return ['sentinel', ...parts].join(' / ').toUpperCase();
}

final _themeCache = <int, ThemeData>{};

/// The app theme with [color] as the primary (module) colour.
ThemeData moduleTheme(Color color) =>
    _themeCache.putIfAbsent(color.toARGB32(), () => AppTheme.dark(accent: color));

/// The oldest unread critical alert, which puts the shell in alert mode.
HgAlert? _urgentAlert(AppState s) {
  for (final a in s.alerts) {
    if (!a.read && a.severity == HazardSeverity.critical) return a;
  }
  return null;
}

class AppShell extends StatelessWidget {
  final Widget child;
  final String location;
  const AppShell({super.key, required this.child, required this.location});

  bool _isSelected(String path) {
    if (path == '/inspector') return location == '/inspector';
    return location == path || location.startsWith('$path/');
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final size = screenSizeOf(context);
    final parent = parentLocation(location);
    final module = ModuleColors.forLocation(location);
    final urgent = _urgentAlert(appState);

    // System Back: up to the parent page, then to Home, then out.
    Widget withBack(Widget scaffold) => PopScope(
          canPop: location == '/dashboard',
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) context.go(parent ?? '/dashboard');
          },
          child: Theme(
            data: moduleTheme(module),
            child: _ShellEffects(
              location: location,
              urgentId: urgent?.alertId,
              unread: appState.unreadAlertCount,
              inviteIds: [for (final i in appState.invitesForMe) i.member.memberId],
              notice: appState.notice,
              child: size == ScreenSize.desktop
                  ? scaffold
                  : Stack(children: [
                      Positioned.fill(child: scaffold),
                      Positioned.fill(child: IntroTourOverlay(location: location)),
                    ]),
            ),
          ),
        );

    final content = ColoredBox(
      color: AppColors.background,
      child: Column(
        children: [
          if (urgent != null && location != '/alerts')
            _AlertBanner(alert: urgent, compact: size == ScreenSize.phone),
          if (!appState.canEditHousehold)
            _ViewOnlyBanner(
                owner: appState.userById(appState.householdId)?.name ?? 'a family member'),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(pagePadding(size)),
              child: child,
            ),
          ),
        ],
      ),
    );

    if (size == ScreenSize.phone) {
      final tabIndex = _tabs.indexWhere((t) => t.owns(location));
      return withBack(Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          leading: parent == null
              ? null
              : IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => context.go(parent),
                ),
          automaticallyImplyLeading: false,
          titleSpacing: parent == null ? 16 : 0,
          title: Row(
            children: [
              if (parent == null) ...[
                const AppLogoMark(size: 26),
                const SizedBox(width: 10),
              ],
              Flexible(child: Text(titleFor(location), overflow: TextOverflow.ellipsis)),
            ],
          ),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: Container(
              height: 2,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [
                  urgent != null ? AppColors.critical : module.withValues(alpha: 0.7),
                  Colors.transparent,
                ]),
              ),
            ),
          ),
          actions: [_AlertBell(count: appState.unreadAlertCount)],
        ),
        body: SafeArea(top: false, bottom: false, child: content),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.line)),
          ),
          child: NavigationBar(
            selectedIndex: tabIndex < 0 ? 0 : tabIndex,
            height: 66,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: (i) => context.go(_tabs[i].path),
            destinations: [
              for (final t in _tabs)
                NavigationDestination(
                  // Unread alerts + invitations waiting, both found under More.
                  icon: t.path == '/more'
                      ? _badged(Icon(t.icon),
                          appState.unreadAlertCount + appState.invitesForMe.length)
                      : Icon(t.icon),
                  selectedIcon: Icon(t.selectedIcon),
                  label: t.label,
                ),
            ],
          ),
        ),
      ));
    }

    if (size == ScreenSize.tablet) {
      final railIndex = _navItems.indexWhere((i) => _isSelected(i.path));
      return withBack(Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Row(
            children: [
              Container(
                decoration: const BoxDecoration(
                  border: Border(right: BorderSide(color: AppColors.line)),
                ),
                child: NavigationRail(
                  selectedIndex: railIndex < 0 ? null : railIndex,
                  labelType: NavigationRailLabelType.all,
                  leading: const Padding(
                    padding: EdgeInsets.only(top: 8, bottom: 4),
                    child: AppLogoMark(size: 30),
                  ),
                  trailing: Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: 'Settings',
                            icon: const Icon(Icons.settings_rounded, color: AppColors.textMuted),
                            onPressed: () => context.go('/settings'),
                          ),
                          IconButton(
                            tooltip: 'Logout',
                            icon: const Icon(Icons.logout_rounded, color: AppColors.textMuted),
                            onPressed: () => appState.logout(),
                          ),
                        ]),
                      ),
                    ),
                  ),
                  onDestinationSelected: (i) => context.go(_navItems[i].path),
                  destinations: [
                    for (final item in _navItems)
                      NavigationRailDestination(
                        icon: item.path == '/alerts'
                            ? _badged(Icon(item.icon), appState.unreadAlertCount)
                            : item.path == '/family'
                                ? _badged(Icon(item.icon), appState.invitesForMe.length)
                                : Icon(item.icon),
                        label: Text(_shortLabel(item.label), textAlign: TextAlign.center),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    _TopHeader(location: location, parent: parent, urgent: urgent != null),
                    Expanded(child: content),
                  ],
                ),
              ),
            ],
          ),
        ),
      ));
    }

    return withBack(Scaffold(
      backgroundColor: AppColors.background,
      body: _CommandShortcut(
        child: Stack(
          children: [
            Positioned.fill(
              left: _Dock.collapsed,
              child: Column(
                children: [
                  _TopHeader(location: location, parent: parent, urgent: urgent != null),
                  Expanded(child: content),
                ],
              ),
            ),
            Positioned.fill(
              left: _Dock.collapsed,
              child: IntroTourOverlay(location: location),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: _Dock(location: location, appState: appState),
            ),
          ],
        ),
      ),
    ));
  }

  static String _shortLabel(String label) => switch (label) {
        'Safety Dashboard' => 'Dashboard',
        'AI Safety Inspector' => 'Inspector',
        'Inspection History' => 'History',
        'Appliance Passport' => 'Appliances',
        'Sound Guardian' => 'Sound',
        'Floor Plan & Escape' => 'Floor Plan',
        'Family Group' => 'Family',
        _ => label,
      };
}

Widget _badged(Widget icon, int count) => Badge(
      label: Text('$count'),
      isLabelVisible: count > 0,
      backgroundColor: AppColors.critical,
      child: icon,
    );

String _initial(String? name) =>
    (name?.isNotEmpty ?? false) ? name![0].toUpperCase() : '?';

class _Avatar extends StatelessWidget {
  final String? name;
  final double size;
  const _Avatar({required this.name, this.size = 36});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AppColors.goldLight, AppColors.gold],
          ),
          border: Border.all(color: AppColors.background, width: 2),
        ),
        child: Text(_initial(name),
            style: AppFonts.displayStyle(size * 0.42, color: AppColors.onGold, weight: FontWeight.w700)),
      );
}

/// Unread critical alert: a red strip above the page.
class _AlertBanner extends StatelessWidget {
  final HgAlert alert;
  final bool compact;
  const _AlertBanner({required this.alert, required this.compact});

  @override
  Widget build(BuildContext context) {
    final appState = context.read<AppState>();
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24, vertical: 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [
          AppColors.critical.withValues(alpha: 0.22),
          AppColors.critical.withValues(alpha: 0.06),
        ]),
        border: const Border(bottom: BorderSide(color: AppColors.critical, width: 1)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: AppColors.critical, size: 18),
          const SizedBox(width: 10),
          if (!compact) ...[
            Text('CRITICAL', style: AppFonts.label(color: AppColors.critical)),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(alert.message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: AppColors.ink, fontWeight: FontWeight.w600)),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: AppColors.critical,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 30),
            ),
            onPressed: () => context.go('/alerts'),
            child: const Text('View'),
          ),
          IconButton(
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded, size: 16, color: AppColors.textMuted),
            onPressed: () => appState.markAlertRead(alert.alertId),
          ),
        ],
      ),
    );
  }
}

/// The phone's "More" tab: the sections that don't fit in the bottom bar.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final user = appState.currentUser;
    Widget tile(IconData icon, String label, String path, {int badge = 0}) {
      final c = ModuleColors.forLocation(path);
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => context.go(path),
            child: Ink(
              decoration: cardDecoration(radius: 14),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                IconTile(icon: icon, color: c, size: 38),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(label,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                ),
                if (badge > 0) _badged(const SizedBox(width: 8, height: 8), badge),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ]),
            ),
          ),
        ),
      );
    }

    return ListView(
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(16),
          decoration: cardDecoration(tint: AppColors.gold),
          child: Row(children: [
            _Avatar(name: user?.name, size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user?.name ?? '',
                      overflow: TextOverflow.ellipsis,
                      style: AppFonts.displayStyle(17)),
                  const SizedBox(height: 2),
                  Text(user?.email ?? '',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
                ],
              ),
            ),
          ]),
        ),
        tile(Icons.history_rounded, 'Inspection History', '/inspector/history'),
        tile(Icons.graphic_eq_rounded, 'Sound Guardian', '/sound'),
        tile(Icons.groups_rounded, 'Family Group', '/family',
            badge: appState.invitesForMe.length),
        tile(Icons.notifications_active_rounded, 'Alerts', '/alerts',
            badge: appState.unreadAlertCount),
        tile(Icons.settings_rounded, 'Settings', '/settings'),
        tile(Icons.menu_book_rounded, 'User Guide', '/guide'),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => appState.logout(),
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('Log out'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ],
    );
  }
}

/// Desktop dock: 76 px of icons that slides open to full labels on hover,
/// over the page rather than pushing it.
class _Dock extends StatefulWidget {
  static const collapsed = 76.0;
  static const expanded = 252.0;
  final String location;
  final AppState appState;
  const _Dock({required this.location, required this.appState});

  @override
  State<_Dock> createState() => _DockState();
}

class _DockState extends State<_Dock> {
  bool _open = false;

  bool _isSelected(String path) {
    final location = widget.location;
    if (path == '/inspector') return location == '/inspector';
    return location == path || location.startsWith('$path/');
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final user = appState.currentUser;
    return MouseRegion(
      onEnter: (_) => setState(() => _open = true),
      onExit: (_) => setState(() => _open = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: _open ? _Dock.expanded : _Dock.collapsed,
        decoration: BoxDecoration(
          color: AppColors.sidebar,
          border: const Border(right: BorderSide(color: AppColors.line)),
          boxShadow: _open
              ? const [BoxShadow(color: Color(0xAA000000), blurRadius: 60, offset: Offset(24, 0), spreadRadius: -30)]
              : const [],
        ),
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: _Dock.expanded,
            maxWidth: _Dock.expanded,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(19, 20, 16, 18),
                    child: Row(
                      children: [
                        const AppLogoMark(size: 38),
                        const SizedBox(width: 14),
                        Expanded(
                          child: AnimatedOpacity(
                            opacity: _open ? 1 : 0,
                            duration: const Duration(milliseconds: 120),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Home Safety Inspection System',
                                    maxLines: 1,
                                    style: AppFonts.displayStyle(15, weight: FontWeight.w700)),
                                Text('SENTINEL', style: AppFonts.label(size: 9, color: AppColors.gold)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: IntroTour.instance,
                      builder: (context, _) => ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final item in _navItems)
                          _DockTile(
                            spot: IntroTour.instance.spotPath == item.path,
                            expanded: _open,
                            icon: item.icon,
                            label: item.label,
                            color: ModuleColors.forLocation(item.path),
                            selected: _isSelected(item.path),
                            badge: item.path == '/alerts' && appState.unreadAlertCount > 0
                                ? appState.unreadAlertCount
                                : item.path == '/family' && appState.invitesForMe.isNotEmpty
                                    ? appState.invitesForMe.length
                                    : null,
                            onTap: () => context.go(item.path),
                          ),
                      ],
                    ),
                    ),
                  ),
                  const Divider(height: 1),
                  _DockTile(
                    expanded: _open,
                    icon: Icons.settings_rounded,
                    label: 'Settings',
                    color: ModuleColors.settings,
                    selected: widget.location.startsWith('/settings'),
                    onTap: () => context.go('/settings'),
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 12, 16),
                    child: Row(
                      children: [
                        _Avatar(name: user?.name, size: 40),
                        const SizedBox(width: 14),
                        Expanded(
                          child: AnimatedOpacity(
                            opacity: _open ? 1 : 0,
                            duration: const Duration(milliseconds: 120),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  user?.name ?? '',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  user?.role.name == 'homeowner' ? 'Homeowner' : 'Family Member',
                                  style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Logout',
                          icon: const Icon(Icons.logout_rounded, color: AppColors.textMuted, size: 19),
                          onPressed: () => appState.logout(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockTile extends StatefulWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool selected;
  final int? badge;
  final VoidCallback onTap;
  final EdgeInsets margin;
  final bool spot;
  final bool expanded;

  const _DockTile({
    this.spot = false,
    this.expanded = true,
    required this.icon,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
    this.badge,
    this.margin = const EdgeInsets.symmetric(vertical: 2),
  });

  @override
  State<_DockTile> createState() => _DockTileState();
}

class _DockTileState extends State<_DockTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected || widget.spot;
    final c = widget.color;
    return Padding(
      padding: widget.margin,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: widget.spot
              ? [BoxShadow(color: c.withValues(alpha: 0.55), blurRadius: 18, spreadRadius: -2)]
              : const [],
        ),
        child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: sel
              ? c.withValues(alpha: 0.13)
              : _hover
                  ? Colors.white.withValues(alpha: 0.04)
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: widget.onTap,
            child: SizedBox(
              height: 46,
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 20,
                    decoration: BoxDecoration(
                      color: sel ? c : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 22,
                    child: widget.badge != null
                        ? _badged(Icon(widget.icon, size: 21, color: sel || _hover ? c : AppColors.textMuted),
                            widget.badge!)
                        : Icon(widget.icon, size: 21, color: sel || _hover ? c : AppColors.textMuted),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: AnimatedOpacity(
                      opacity: widget.expanded ? 1 : 0,
                      duration: const Duration(milliseconds: 120),
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: TextStyle(
                          color: sel ? AppColors.ink : AppColors.ink2,
                          fontWeight: sel ? FontWeight.w700 : FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _TopHeader extends StatelessWidget {
  final String location;
  final String? parent;
  final bool urgent;
  const _TopHeader({required this.location, this.parent, required this.urgent});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final module = ModuleColors.forLocation(location);
    final wide = MediaQuery.sizeOf(context).width >= 1180;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 14, 20, 14),
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border(
          bottom: BorderSide(
              color: urgent ? AppColors.critical.withValues(alpha: 0.7) : AppColors.line,
              width: urgent ? 2 : 1),
        ),
      ),
      child: Row(
        children: [
          if (parent != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(
                tooltip: 'Back',
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.card,
                  side: const BorderSide(color: AppColors.line2),
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                onPressed: () => context.go(parent!),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: module, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(_crumbFor(location),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppFonts.label(
                            size: 10, color: Color.lerp(module, AppColors.textMuted, 0.3)!)),
                  ),
                ]),
                const SizedBox(height: 3),
                Text(titleFor(location),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppFonts.displayStyle(22)),
              ],
            ),
          ),
          if (wide) ...[
            _HeaderPill(
              onTap: () => showCommandPalette(context),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.search_rounded, size: 16, color: AppColors.textMuted),
                const SizedBox(width: 8),
                const Text('Command',
                    style: TextStyle(fontSize: 12.5, color: AppColors.ink2, fontWeight: FontWeight.w600)),
                const SizedBox(width: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.line2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('Ctrl K', style: AppFonts.label(size: 9)),
                ),
              ]),
            ),
            const SizedBox(width: 10),
          ] else ...[
            IconButton(
              tooltip: 'Command palette',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => showCommandPalette(context),
            ),
          ],
          _AiCore(
            live: appState.hasLiveAiKey,
            provider: appState.hasLiveAiKey ? appState.liveAiProviderName : null,
            showLabel: wide,
          ),
          const SizedBox(width: 6),
          _AlertBell(count: appState.unreadAlertCount),
        ],
      ),
    );
  }
}

class _HeaderPill extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const _HeaderPill({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: AppColors.line2),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: child,
          ),
        ),
      );
}

/// AI engine status: a small orb, cyan when a live vision model is
/// configured, gold in the offline prototype mode.
class _AiCore extends StatelessWidget {
  final bool live;
  final String? provider;
  final bool showLabel;
  const _AiCore({required this.live, required this.provider, required this.showLabel});

  @override
  Widget build(BuildContext context) {
    final c = live ? AppColors.cyan : AppColors.gold;
    final label = live ? 'AI · ${provider ?? 'live'}' : 'Prototype AI mode';
    final orb = Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [c.withValues(alpha: 0.95), c.withValues(alpha: 0.25)]),
        boxShadow: [BoxShadow(color: c.withValues(alpha: 0.45), blurRadius: 12, spreadRadius: -2)],
      ),
      child: Center(
        child: Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        ),
      ),
    );
    return Tooltip(
      message: live
          ? 'Live AI vision: $provider'
          : 'No AI key configured: inspections use the offline prototype analyser',
      child: showLabel
          ? _HeaderPill(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                orb,
                const SizedBox(width: 9),
                Text(label,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.ink2)),
              ]),
            )
          : Padding(padding: const EdgeInsets.all(8), child: orb),
    );
  }
}

class _AlertBell extends StatelessWidget {
  final int count;
  const _AlertBell({required this.count});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Alerts',
      onPressed: () => context.go('/alerts'),
      icon: _badged(const Icon(Icons.notifications_rounded), count),
    );
  }
}

// ------------------------------------------------------------ command palette

class _CommandShortcut extends StatelessWidget {
  final Widget child;
  const _CommandShortcut({required this.child});

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => showCommandPalette(context),
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => showCommandPalette(context),
        },
        child: Focus(autofocus: true, child: child),
      );
}

class _Command {
  final IconData icon;
  final String label;
  final String hint;
  final Color color;
  final void Function(GoRouter router, AppState appState) run;
  const _Command(this.icon, this.label, this.hint, this.color, this.run);
}

List<_Command> _commands() => [
      for (final item in _navItems)
        _Command(item.icon, item.label, 'Go to', ModuleColors.forLocation(item.path),
            (c, _) => c.go(item.path)),
      _Command(Icons.add_a_photo_rounded, 'New inspection', 'Action', ModuleColors.inspector,
          (c, _) => c.go('/inspector')),
      _Command(Icons.add_rounded, 'Add appliance', 'Action', ModuleColors.appliances,
          (c, _) => c.go('/appliances/add')),
      _Command(Icons.done_all_rounded, 'Mark all alerts as read', 'Action', ModuleColors.alerts,
          (_, s) => s.markAllAlertsRead()),
      _Command(Icons.settings_rounded, 'Settings', 'Go to', ModuleColors.settings,
          (c, _) => c.go('/settings')),
      _Command(Icons.play_circle_outline_rounded, 'Replay intro tour', 'Action', AppColors.cyan,
          (r, _) => IntroTour.instance.start(r)),
      _Command(
          UiPrefs.instance.sfxOn ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          'Sound effects: ${UiPrefs.instance.sfxOn ? 'turn off' : 'turn on'}',
          'Setting',
          ModuleColors.settings, (_, _) {
        UiPrefs.instance.setSfx(!UiPrefs.instance.sfxOn);
        Sfx.ok();
      }),
      for (final l in FxLevel.values)
        if (l != UiPrefs.instance.fx)
          _Command(Icons.auto_awesome_rounded, 'Visual effects: ${l.label}', 'Setting',
              ModuleColors.settings, (_, _) => UiPrefs.instance.setFx(l)),
      _Command(Icons.logout_rounded, 'Log out', 'Account', ModuleColors.settings,
          (_, s) => s.logout()),
    ];

/// Ctrl+K: jump anywhere or run an action by typing.
Future<void> showCommandPalette(BuildContext context) {
  final appState = context.read<AppState>();
  final router = GoRouter.of(context);
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (dialogContext) => _CommandPalette(onRun: (cmd) {
      Navigator.of(dialogContext).pop();
      cmd.run(router, appState);
    }),
  );
}

class _CommandPalette extends StatefulWidget {
  final ValueChanged<_Command> onRun;
  const _CommandPalette({required this.onRun});

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  String _q = '';
  int _sel = 0;

  List<_Command> get _matches {
    final q = _q.trim().toLowerCase();
    final all = _commands();
    if (q.isEmpty) return all;
    return all.where((c) => c.label.toLowerCase().contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final list = _matches;
    if (_sel >= list.length) _sel = 0;
    return Dialog(
      alignment: const Alignment(0, -0.55),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                setState(() => _sel = list.isEmpty ? 0 : (_sel + 1) % list.length),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                setState(() => _sel = list.isEmpty ? 0 : (_sel - 1 + list.length) % list.length),
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                child: TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Jump to a page or run an action…',
                  ),
                  onChanged: (v) => setState(() {
                    _q = v;
                    _sel = 0;
                  }),
                  onSubmitted: (_) {
                    if (list.isNotEmpty) widget.onRun(list[_sel]);
                  },
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  children: [
                    for (var i = 0; i < list.length; i++)
                      ListTile(
                        dense: true,
                        selected: i == _sel,
                        selectedTileColor: Colors.white.withValues(alpha: 0.05),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        leading: IconTile(icon: list[i].icon, color: list[i].color, size: 32),
                        title: Text(list[i].label,
                            style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
                        trailing: Text(list[i].hint.toUpperCase(), style: AppFonts.label(size: 9)),
                        onTap: () => widget.onRun(list[i]),
                      ),
                    if (list.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Text('No matches', style: TextStyle(color: AppColors.textMuted)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interface sounds driven by the shell: a soft tick on taps, a sweep when
/// the page changes, an alarm when a new critical alert arrives and a calm
/// chime once every alert has been read.
class _ShellEffects extends StatefulWidget {
  final String location;
  final String? urgentId;
  final int unread;
  final List<String> inviteIds;
  final String? notice;
  final Widget child;
  const _ShellEffects(
      {required this.location,
      required this.urgentId,
      required this.unread,
      this.inviteIds = const [],
      this.notice,
      required this.child});

  @override
  State<_ShellEffects> createState() => _ShellEffectsState();
}

class _ShellEffectsState extends State<_ShellEffects> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Sound Guardian was left on last time: listen again.
      context.read<AppState>().resumeSoundGuardianIfWanted();
      // Invitations already waiting at sign-in.
      final waiting = widget.inviteIds.where(_asked.add).toList();
      if (waiting.isNotEmpty) _askAboutInvite(waiting.first);
    });
  }

  @override
  void didUpdateWidget(covariant _ShellEffects old) {
    super.didUpdateWidget(old);
    if (old.location != widget.location && IntroTour.instance.step == null) Sfx.nav();
    if (widget.urgentId != null && widget.urgentId != old.urgentId) Sfx.alert();
    if (old.unread > 0 && widget.unread == 0) Sfx.calm();
    if (widget.notice != null && widget.notice != old.notice) {
      final text = widget.notice!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        context.read<AppState>().clearNotice();
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(text), duration: const Duration(seconds: 6)));
      });
    }
    final fresh = widget.inviteIds.where((id) => !old.inviteIds.contains(id) && _asked.add(id));
    if (fresh.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _askAboutInvite(fresh.first));
    }
  }

  /// Invitations already offered in a pop-up this session.
  static final _asked = <String>{};

  Future<void> _askAboutInvite(String memberId) async {
    if (!mounted) return;
    final app = context.read<AppState>();
    final inv = app.invitesForMe.where((i) => i.member.memberId == memberId).firstOrNull;
    if (inv == null) return;
    Sfx.ok();
    final accept = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.mail_rounded, color: ModuleColors.family, size: 32),
        title: const Text('Family invitation'),
        content: Text('${inv.fromName}${inv.fromEmail.isEmpty ? '' : ' (${inv.fromEmail})'} invited '
            'you to join their household. You will see its Safety Score, floor plan and '
            'escape route, and receive its safety alerts. Your own household stays yours.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Later')),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Decline')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept')),
        ],
      ),
    );
    if (accept == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final err = accept ? await app.acceptInvite(memberId) : await app.declineInvite(memberId);
    messenger.showSnackBar(SnackBar(
      content: Text(err ??
          (accept ? 'Joined ${inv.fromName}\'s household. Switch to it from the Dashboard.' : 'Invitation declined.')),
    ));
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => Sfx.click(),
        child: widget.child,
      );
}

/// Shown on every page while viewing a household joined through its
/// Family Group: members may look, only the owner may change anything.
class _ViewOnlyBanner extends StatelessWidget {
  final String owner;
  const _ViewOnlyBanner({required this.owner});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      color: ModuleColors.family.withValues(alpha: 0.16),
      child: Row(children: [
        const Icon(Icons.visibility_outlined, size: 17, color: ModuleColors.family),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Viewing $owner’s home — view only. Ask $owner for “Can edit” in Family Group, or switch back to your own home on the Dashboard.',
            style: const TextStyle(fontSize: 12.5, color: AppColors.ink2, height: 1.35),
          ),
        ),
      ]),
    );
  }
}
