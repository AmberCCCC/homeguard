import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class _NavItem {
  final IconData icon;
  final String label;
  final String path;
  const _NavItem(this.icon, this.label, this.path);
}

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

const double _wideBreakpoint = 900;

class AppShell extends StatelessWidget {
  final Widget child;
  final String location;
  const AppShell({super.key, required this.child, required this.location});

  bool _isSelected(String path) {
    if (path == '/inspector') {
      return location == '/inspector';
    }
    return location == path || location.startsWith('$path/');
  }

  String _titleFor(String location) {
    for (final item in _navItems) {
      if (_isSelected(item.path) && location.startsWith(item.path)) {
        return item.label;
      }
    }
    if (location.startsWith('/settings')) return 'Settings';
    return 'HomeGuard AI';
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final isWide = MediaQuery.of(context).size.width >= _wideBreakpoint;

    final sidebar = _Sidebar(location: location, appState: appState);

    if (isWide) {
      return Scaffold(
        body: Row(
          children: [
            sidebar,
            Expanded(
              child: Column(
                children: [
                  _TopHeader(title: _titleFor(location)),
                  const Divider(height: 1),
                  Expanded(
                    child: Container(
                      color: AppColors.offWhite,
                      padding: const EdgeInsets.all(24),
                      child: child,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_titleFor(location)),
        actions: [_AlertBell(count: appState.unreadAlertCount)],
      ),
      drawer: Drawer(child: sidebar),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final String location;
  final AppState appState;
  const _Sidebar({required this.location, required this.appState});

  bool _isSelected(String path) =>
      location == path || location.startsWith('$path/');

  @override
  Widget build(BuildContext context) {
    final user = appState.currentUser;
    return Container(
      width: 272,
      color: AppColors.navy,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  AppLogoMark(size: 34),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('HomeGuard AI',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15)),
                        Text('Preventive Home Safety',
                            style: TextStyle(
                                color: Colors.white60, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: _navItems
                    .map((item) => _SidebarTile(
                          icon: item.icon,
                          label: item.label,
                          selected: _isSelected(item.path),
                          badge: item.path == '/alerts' &&
                                  appState.unreadAlertCount > 0
                              ? appState.unreadAlertCount
                              : null,
                          onTap: () {
                            if (Scaffold.of(context).hasDrawer &&
                                Scaffold.of(context).isDrawerOpen) {
                              Navigator.of(context).pop();
                            }
                            context.go(item.path);
                          },
                        ))
                    .toList(),
              ),
            ),
            const Divider(color: Colors.white24, height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.gold,
                    child: Text(
                      (user?.name.isNotEmpty ?? false)
                          ? user!.name[0].toUpperCase()
                          : '?',
                      style: const TextStyle(
                          color: AppColors.navyDark,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          user?.name ?? '',
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          user?.role.name == 'homeowner'
                              ? 'Homeowner'
                              : 'Family Member',
                          style:
                              const TextStyle(color: Colors.white54, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Settings',
                    icon: const Icon(Icons.settings_rounded,
                        color: Colors.white70, size: 20),
                    onPressed: () => context.go('/settings'),
                  ),
                  IconButton(
                    tooltip: 'Logout',
                    icon: const Icon(Icons.logout_rounded,
                        color: Colors.white70, size: 20),
                    onPressed: () => appState.logout(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final int? badge;
  final VoidCallback onTap;

  const _SidebarTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? AppColors.gold.withValues(alpha: 0.15) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Icon(icon,
                    size: 19,
                    color: selected ? AppColors.gold : Colors.white70),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: selected ? Colors.white : Colors.white70,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                if (badge != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.critical,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text('$badge',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopHeader extends StatelessWidget {
  final String title;
  const _TopHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return Container(
      color: AppColors.offWhite,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Row(
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const Spacer(),
          if (!appState.hasLiveAiKey)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text('Prototype AI mode',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            ),
          _AlertBell(count: appState.unreadAlertCount),
        ],
      ),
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
      icon: Badge(
        label: Text('$count'),
        isLabelVisible: count > 0,
        backgroundColor: AppColors.critical,
        child: const Icon(Icons.notifications_rounded),
      ),
    );
  }
}
