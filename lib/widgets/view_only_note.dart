import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Replaces an editing control while viewing a household joined through
/// its Family Group: members may view it, only its owner may change it.
class ViewOnlyNote extends StatelessWidget {
  /// What the owner can do here, e.g. "run inspections".
  final String action;
  const ViewOnlyNote({super.key, required this.action});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ModuleColors.family.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ModuleColors.family.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.visibility_outlined, size: 18, color: ModuleColors.family),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'View only: the owner of this home hasn’t given you permission to $action. They can change it in Family Group.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.ink2, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
