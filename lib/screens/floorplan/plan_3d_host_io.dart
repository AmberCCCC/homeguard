// Android / iOS / macOS: the Three.js 3D view runs in a WebView. The
// page and its furniture models are loaded from the app's assets; the
// models are inlined as data: URIs because a WebView page loaded from a
// string can't fetch local files.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

class Plan3DHost extends StatefulWidget {
  final String sceneJson;
  const Plan3DHost({super.key, required this.sceneJson});

  @override
  State<Plan3DHost> createState() => _Plan3DHostState();
}

class _Plan3DHostState extends State<Plan3DHost> {
  static const _page = 'assets/plan3d/index.html';
  static const _modelsDir = 'assets/plan3d/models/';

  WebViewController? _controller;
  bool _loaded = false;

  bool get _supported => Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    if (_supported) _init();
  }

  Future<void> _init() async {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF121519))
      ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
        _loaded = true;
        _send();
      }));

    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final models = <String, String>{};
    for (final key in manifest.listAssets()) {
      if (!key.startsWith(_modelsDir) || !key.endsWith('.glb')) continue;
      final bytes = await rootBundle.load(key);
      models[key.substring(_modelsDir.length)] =
          'data:model/gltf-binary;base64,${base64Encode(bytes.buffer.asUint8List())}';
    }
    var html = await rootBundle.loadString(_page);
    html = html.replaceFirst(
      '<script type="importmap">',
      '<script>window.__HG_MODELS__ = ${jsonEncode(models)};'
          'window.__HG_SCENE__ = ${widget.sceneJson};</script>\n'
          '<script type="importmap">',
    );
    await controller.loadHtmlString(html, baseUrl: 'https://homeguard.local/');
    if (mounted) setState(() => _controller = controller);
  }

  void _send() {
    if (!_loaded) return;
    _controller?.runJavaScript(
        'window.hgSetScene && window.hgSetScene(${jsonEncode(widget.sceneJson)});');
  }

  @override
  void didUpdateWidget(covariant Plan3DHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sceneJson != widget.sceneJson) _send();
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'The 3D view runs in the web and mobile apps. On desktop, open '
            'Home Safety Inspection System in Chrome (flutter run -d chrome) to see it.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final c = _controller;
    if (c == null) return const Center(child: CircularProgressIndicator());
    // Let the WebView claim touch drags/pinches so Three.js OrbitControls can
    // rotate, pan and zoom; without this the surrounding scroll view steals
    // the gestures and the 3D view can't be moved on mobile.
    return WebViewWidget(
      controller: c,
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
      },
    );
  }
}
