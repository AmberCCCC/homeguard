import 'package:flutter/material.dart';

/// Fallback for platforms with neither a browser nor a WebView.
class Plan3DHost extends StatelessWidget {
  final String sceneJson;
  const Plan3DHost({super.key, required this.sceneJson});

  @override
  Widget build(BuildContext context) => const Center(
        child: Text('3D view is not available on this platform.'),
      );
}
