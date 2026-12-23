import 'package:flutter/material.dart';

import 'twin_fallback.dart';

/// Platforms with neither a browser nor a WebView: Flutter-drawn twin.
class TwinHost extends StatelessWidget {
  final String sceneJson;
  final ValueChanged<String> onRoomTap;
  /// false: decoration only (e.g. behind the phone login card); it turns
  /// on its own and never takes a tap, drag or scroll.
  final bool interactive;
  const TwinHost(
      {super.key, required this.sceneJson, required this.onRoomTap, this.interactive = true});

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(
        ignoring: !interactive,
        child: TwinFallback(sceneJson: sceneJson, onRoomTap: onRoomTap),
      );
}
