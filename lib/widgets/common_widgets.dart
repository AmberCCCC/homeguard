import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The module colour of the current page. Pages are wrapped in a theme whose
/// primary colour is their module colour (gold on the dashboard).
Color moduleColorOf(BuildContext context) =>
    Theme.of(context).colorScheme.primary;

bool _isDashboard(BuildContext context) =>
    moduleColorOf(context).toARGB32() == AppColors.gold.toARGB32();

/// Card background used across the app: solid graphite, slightly lighter at
/// the top, with a hairline edge. With [tint] the whole card carries a faint
/// wash of that colour (dashboard tiles).
BoxDecoration cardDecoration({Color? tint, double radius = 16}) {
  final top = tint == null
      ? AppColors.cardHi
      : Color.alphaBlend(tint.withValues(alpha: 0.11), AppColors.cardHi);
  final bottom = tint == null
      ? AppColors.card
      : Color.alphaBlend(tint.withValues(alpha: 0.05), AppColors.card);
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [top, bottom],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
        color: tint == null
            ? const Color(0x16FFFFFF)
            : tint.withValues(alpha: 0.22)),
    boxShadow: const [
      BoxShadow(
          color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 14), spreadRadius: -18),
    ],
  );
}

class AppLogoMark extends StatelessWidget {
  final double size;
  const AppLogoMark({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.goldLight, AppColors.gold, Color(0xFFA8842F)],
        ),
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: [
          BoxShadow(
              color: AppColors.gold.withValues(alpha: 0.25),
              blurRadius: size * 0.5,
              spreadRadius: -size * 0.15),
        ],
      ),
      alignment: Alignment.center,
      child: Icon(Icons.shield_rounded,
          color: AppColors.onGold, size: size * 0.58),
    );
  }
}

/// Small rounded icon tile tinted with [color].
class IconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const IconTile(
      {super.key, required this.icon, required this.color, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: color, size: size * 0.5),
    );
  }
}

class StatCard extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color? accent;
  final VoidCallback? onTap;

  const StatCard({
    super.key,
    required this.icon,
    required this.value,
    required this.label,
    this.accent,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = accent ?? moduleColorOf(context);
    final card = Container(
      decoration: cardDecoration(tint: color),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 2, color: color),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Row(
              children: [
                IconTile(icon: icon, color: color),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppFonts.displayStyle(24)),
                      const SizedBox(height: 2),
                      Text(label.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppFonts.label(size: 9.5)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return card;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: card),
    );
  }
}

/// Neutral pill with a coloured dot: colour only where it means something.
class DotChip extends StatelessWidget {
  final String text;
  final Color color;
  const DotChip({super.key, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: AppColors.ink2,
                  fontWeight: FontWeight.w700,
                  fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class SeverityChip extends StatelessWidget {
  final String severity;
  const SeverityChip({super.key, required this.severity});

  @override
  Widget build(BuildContext context) =>
      DotChip(text: severity, color: AppColors.forSeverityLabel(severity));
}

class RiskPill extends StatelessWidget {
  final String riskLevel;
  final int? score;
  const RiskPill({super.key, required this.riskLevel, this.score});

  @override
  Widget build(BuildContext context) => DotChip(
        text: score != null ? '$score — $riskLevel' : riskLevel,
        color: AppColors.forRiskLevel(riskLevel),
      );
}

/// The standard card. On module pages it carries a 2px top edge in the
/// module colour; on the dashboard pass [tint] to wash the whole card in the
/// colour of the module it summarises.
class SectionCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? tint;

  const SectionCard({
    super.key,
    this.title,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final dashboard = _isDashboard(context);
    final module = moduleColorOf(context);
    final Color? stripe = tint ?? (dashboard ? null : module);
    final dot = tint ?? (dashboard ? AppColors.muted2 : module);
    return Container(
      decoration: cardDecoration(tint: tint),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (stripe != null)
            Container(height: 2, color: stripe.withValues(alpha: 0.85)),
          Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title != null) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Flexible so a long title (e.g. a hazard name) wraps
                      // instead of overflowing past the trailing widget.
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                  color: dot, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 9),
                            Flexible(
                              child: Text(title!,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.ink)),
                            ),
                          ],
                        ),
                      ),
                      ?trailing,
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                ],
                child,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "// LABEL" eyebrow in the module colour.
class Eyebrow extends StatelessWidget {
  final String text;
  final Color? color;
  const Eyebrow(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final c = Color.lerp(color ?? moduleColorOf(context), AppColors.textMuted, 0.25)!;
    return Text('// ${text.toUpperCase()}', style: AppFonts.label(color: c));
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final module = moduleColorOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.04),
              border: Border.all(color: module.withValues(alpha: 0.35)),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 32, color: module),
          ),
          const SizedBox(height: 14),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          if (action != null) ...[
            const SizedBox(height: 16),
            action!,
          ],
        ],
      ),
    );
  }
}
