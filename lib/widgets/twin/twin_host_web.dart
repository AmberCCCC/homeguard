// Web build: the dashboard twin (assets/twin/index.html) runs in an
// <iframe>; the scene goes in and room taps come back via postMessage.

import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../../router/popup_observer.dart';

class TwinHost extends StatefulWidget {
  final String sceneJson;
  final ValueChanged<String> onRoomTap;
  /// false: decoration only (e.g. behind the phone login card); it turns
  /// on its own and never takes a tap, drag or scroll.
  final bool interactive;
  const TwinHost(
      {super.key, required this.sceneJson, required this.onRoomTap, this.interactive = true});

  @override
  State<TwinHost> createState() => _TwinHostState();
}

class _TwinHostState extends State<TwinHost> {
  static int _seq = 0;
  final String _viewType = 'hg-twin-${_seq++}';
  late final web.HTMLIFrameElement _iframe;
  late final JSFunction _onMessage;

  @override
  void initState() {
    super.initState();
    _iframe = web.HTMLIFrameElement()
      // Flutter web serves asset "assets/x" at "assets/assets/x".
      ..src = 'assets/assets/twin/index.html'
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.background = 'transparent'
      ..setAttribute('allowtransparency', 'true');
    _iframe.addEventListener('load', ((web.Event _) => _send()).toJS);
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) => _iframe);

    _onMessage = ((web.MessageEvent e) {
      if (e.source != _iframe.contentWindow) return;
      final data = e.data.dartify();
      if (data is! Map) return;
      if (data['type'] == 'hg-twin-ready') _send();
      if (data['type'] == 'hg-twin-room' && data['id'] is String) {
        widget.onRoomTap(data['id'] as String);
      }
    }).toJS;
    web.window.addEventListener('message', _onMessage);
    PopupObserver.popupOpen.addListener(_letClicksThrough);
    _letClicksThrough();
  }

  void _letClicksThrough() => _iframe.style.pointerEvents =
      widget.interactive && !PopupObserver.popupOpen.value ? 'auto' : 'none';

  void _send() {
    _iframe.contentWindow?.postMessage(
      {'type': 'hg-scene', 'scene': widget.sceneJson}.jsify(),
      '*'.toJS,
    );
  }

  @override
  void didUpdateWidget(covariant TwinHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sceneJson != widget.sceneJson) _send();
  }

  @override
  void dispose() {
    PopupObserver.popupOpen.removeListener(_letClicksThrough);
    web.window.removeEventListener('message', _onMessage);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = HtmlElementView(viewType: _viewType);
    return widget.interactive ? view : IgnorePointer(child: view);
  }
}
