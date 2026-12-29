import 'package:flutter/widgets.dart';

/// Knows whether a dialog, bottom sheet or menu is open. On the web the 3D
/// views are iframes, which take every click over them even when a dialog is
/// drawn on top: they let clicks through while [popupOpen] is true.
class PopupObserver extends NavigatorObserver {
  static final popupOpen = ValueNotifier<bool>(false);
  static final _open = <Route<dynamic>>{};

  static void _set(Route<dynamic>? route, bool open) {
    if (route is! PopupRoute) return;
    open ? _open.add(route) : _open.remove(route);
    popupOpen.value = _open.isNotEmpty;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _set(route, true);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _set(route, false);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _set(route, false);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _set(oldRoute, false);
    _set(newRoute, true);
  }
}
