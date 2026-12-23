// Responsive layout helpers. Home Safety Inspection System is designed mobile-first: phone
// layouts are the default, and wider screens (tablets, desktop web) add
// side navigation and multi-column layouts on top.

import 'package:flutter/widgets.dart';

enum ScreenSize { phone, tablet, desktop }

/// Width breakpoints (logical pixels).
const double kTabletBreakpoint = 600;
const double kDesktopBreakpoint = 1024;

ScreenSize screenSizeFor(double width) => width < kTabletBreakpoint
    ? ScreenSize.phone
    : width < kDesktopBreakpoint
        ? ScreenSize.tablet
        : ScreenSize.desktop;

ScreenSize screenSizeOf(BuildContext context) =>
    screenSizeFor(MediaQuery.sizeOf(context).width);

/// Padding around page content.
double pagePadding(ScreenSize size) => switch (size) {
      ScreenSize.phone => 12,
      ScreenSize.tablet => 16,
      ScreenSize.desktop => 24,
    };

/// Lays [children] out in rows of up to [maxColumns] equal-width cards,
/// as many columns as fit at [minItemWidth] each, every card in a row
/// stretched to the tallest one's height. Unlike a fixed-aspect grid,
/// cards grow with their content, so nothing is clipped on small phones.
class ResponsiveCardRows extends StatelessWidget {
  final List<Widget> children;
  final double minItemWidth;
  final int maxColumns;
  final double gap;

  const ResponsiveCardRows({
    super.key,
    required this.children,
    this.minItemWidth = 300,
    this.maxColumns = 4,
    this.gap = 12,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = ((c.maxWidth + gap) / (minItemWidth + gap)).floor().clamp(1, maxColumns);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i += cols) ...[
            if (i > 0) SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var k = i; k < i + cols; k++) ...[
                    if (k > i) SizedBox(width: gap),
                    Expanded(child: k < children.length ? children[k] : const SizedBox()),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    });
  }
}
