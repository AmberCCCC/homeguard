// Android / iOS / macOS: the dashboard twin runs in a transparent WebView;
// room taps come back through the "HG" JavaScript channel. If the Three.js
// page doesn't report ready (no network for the CDN, no WebGL), or on other
// io platforms (Windows, Linux, tests), the Flutter-drawn twin is shown.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'twin_fallback.dart';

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
  WebViewController? _controller;
  bool _loaded = false;
  bool _ready = false;
  bool _failed = false;
  Timer? _watchdog;

  bool get _supported => Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    if (_supported) _init();
  }

  void _fail() {
    if (!mounted || _ready) return;
    setState(() => _failed = true);
  }

  Future<void> _init() async {
    _watchdog = Timer(const Duration(seconds: 10), _fail);
    try {
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.transparent)
        ..addJavaScriptChannel('HG', onMessageReceived: (m) {
          try {
            final data = jsonDecode(m.message);
            if (data is! Map) return;
            if (data['type'] == 'hg-twin-ready') {
              _ready = true;
              _watchdog?.cancel();
              _send();
            }
            if (data['type'] == 'hg-twin-room' && data['id'] is String) {
              widget.onRoomTap(data['id'] as String);
            }
          } catch (_) {}
        })
        ..setNavigationDelegate(NavigationDelegate(
          onPageFinished: (_) {
            _loaded = true;
            _send();
          },
        ));
      var html = await rootBundle.loadString('assets/twin/index.html');
      // An empty scene (login page) must still be valid JavaScript.
      final scene = widget.sceneJson.trim().isEmpty ? 'null' : widget.sceneJson;
      html = html.replaceFirst(
        '<script type="importmap">',
        '<script>window.__HG_SCENE__ = $scene;</script>\n<script type="importmap">',
      );
      await controller.loadHtmlString(html, baseUrl: 'https://homeguard.local/');
      if (mounted) setState(() => _controller = controller);
    } catch (_) {
      _fail();
    }
  }

  void _send() {
    if (!_loaded) return;
    _controller?.runJavaScript(
        'window.hgSetScene && window.hgSetScene(${jsonEncode(widget.sceneJson)});');
  }

  @override
  void didUpdateWidget(covariant TwinHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sceneJson != widget.sceneJson) _send();
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget view;
    if (!_supported || _failed) {
      view = TwinFallback(sceneJson: widget.sceneJson, onRoomTap: widget.onRoomTap);
    } else if (_controller == null) {
      // A spinner behind other UI would look like the screen is busy.
      view = widget.interactive
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : const SizedBox.shrink();
    } else {
      view = WebViewWidget(controller: _controller!);
    }
    return widget.interactive ? view : IgnorePointer(child: view);
  }
}
