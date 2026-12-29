// Web build: the Three.js 3D view runs in an <iframe> pointing at the
// bundled asset page, and receives the scene via postMessage.

import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../../router/popup_observer.dart';

class Plan3DHost extends StatefulWidget {
  final String sceneJson;
  const Plan3DHost({super.key, required this.sceneJson});

  @override
  State<Plan3DHost> createState() => _Plan3DHostState();
}

class _Plan3DHostState extends State<Plan3DHost> {
  static int _seq = 0;
  final String _viewType = 'hg-plan3d-${_seq++}';
  late final web.HTMLIFrameElement _iframe;
  late final JSFunction _onMessage;

  @override
  void initState() {
    super.initState();
    _iframe = web.HTMLIFrameElement()
      // Flutter web serves asset "assets/x" at "assets/assets/x".
      ..src = 'assets/assets/plan3d/index.html'
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%';
    _iframe.addEventListener('load', ((web.Event _) => _send()).toJS);
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) => _iframe);

    _onMessage = ((web.MessageEvent e) {
      final data = e.data.dartify();
      if (data is Map && data['type'] == 'hg-ready') _send();
    }).toJS;
    web.window.addEventListener('message', _onMessage);
    PopupObserver.popupOpen.addListener(_letClicksThrough);
    _letClicksThrough();
  }

  void _letClicksThrough() =>
      _iframe.style.pointerEvents = PopupObserver.popupOpen.value ? 'none' : 'auto';

  void _send() {
    _iframe.contentWindow?.postMessage(
      {'type': 'hg-scene', 'scene': widget.sceneJson}.jsify(),
      '*'.toJS,
    );
  }

  @override
  void didUpdateWidget(covariant Plan3DHost oldWidget) {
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
  Widget build(BuildContext context) => HtmlElementView(viewType: _viewType);
}
