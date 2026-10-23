// Manage Family Group (Use Case 4.3.15). The member roster shown here
// follows the Dashboard's household switcher, same as every other
// screen -- switch to another household you've been granted access to
// and this shows ITS members. Only invite/remove stay locked to your
// own household (AppState.ownHouseholdId): you can look at someone
// else's Family Group, but only its actual owner can manage it, so
// those controls hide while viewing a household that isn't yours.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class FamilyGroupScreen extends StatelessWidget {
  const FamilyGroupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final members = appState.familyMembers;
    final viewingOwnHousehold = appState.householdId == appState.ownHouseholdId;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Family Group',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text(
                        viewingOwnHousehold
                            ? 'Invite people to view your household\'s Safety '
                                'Score, floor plan and alerts. They keep their '
                                'own household too -- this only adds yours as '
                                'something they can switch to.'
                            : 'You\'re viewing another household\'s Family '
                                'Group -- only its owner can invite or remove '
                                'members.',
                        style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                if (viewingOwnHousehold)
                  FilledButton.icon(
                    onPressed: () => _showInviteDialog(context),
                    icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                    label: const Text('Invite Member'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Household Members (${members.length + 1})',
            child: Column(
              children: [
                _OwnerTile(appState: appState),
                const Divider(height: 20),
                if (members.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      viewingOwnHousehold
                          ? 'No family members added yet. Invite someone using '
                              'the button above.'
                          : 'No other family members yet.',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                    ),
                  )
                else
                  ...members.map((m) => _MemberTile(
                        member: m,
                        isCurrentUser: m.userId == appState.currentUser!.userId,
                        canManage: viewingOwnHousehold,
                      )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showInviteDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    String? error;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Invite Family Member'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Full name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: emailCtrl,
                  decoration: const InputDecoration(labelText: 'Email'),
                  keyboardType: TextInputType.emailAddress,
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(error!, style: const TextStyle(color: AppColors.critical, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final err = await context.read<AppState>().inviteFamilyMember(
                      name: nameCtrl.text,
                      email: emailCtrl.text,
                    );
                if (err != null) {
                  setState(() => error = err);
                } else if (context.mounted) {
                  Navigator.pop(context);
                }
              },
              child: const Text('Send Invite'),
            ),
          ],
        ),
      ),
    );
  }
}

class _OwnerTile extends StatelessWidget {
  final AppState appState;
  const _OwnerTile({required this.appState});

  @override
  Widget build(BuildContext context) {
    final homeowner = appState.userById(appState.householdId) ?? appState.currentUser!;
    final isYou = homeowner.userId == appState.currentUser!.userId;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const CircleAvatar(
        backgroundColor: AppColors.gold,
        child: Icon(Icons.shield_rounded, color: AppColors.navyDark),
      ),
      title: Text(homeowner.name),
      subtitle: Text('${homeowner.email} · Homeowner${isYou ? ' (you)' : ''}'),
      trailing: const RiskPill(riskLevel: 'Owner'),
    );
  }
}

class _MemberTile extends StatelessWidget {
  final FamilyGroupMember member;
  final bool isCurrentUser;
  final bool canManage;
  const _MemberTile({
    required this.member,
    required this.isCurrentUser,
    required this.canManage,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: member.isPending
            ? AppColors.textMuted.withValues(alpha: 0.3)
            : AppColors.navy.withValues(alpha: 0.15),
        child: Icon(
          member.isPending ? Icons.hourglass_top_rounded : Icons.person_rounded,
          color: AppColors.navy,
        ),
      ),
      title: Text(
        (member.invitedName.isEmpty ? member.invitedEmail : member.invitedName) +
            (isCurrentUser ? ' (you)' : ''),
      ),
      subtitle: Text(
        '${member.invitedEmail} · ${member.isPending ? 'Invitation pending' : 'Joined ${DateFormat('d MMM yyyy').format(member.joinedAt)}'}',
      ),
      trailing: canManage
          ? IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.delete_outline_rounded, color: AppColors.critical),
              onPressed: () =>
                  context.read<AppState>().removeFamilyMember(member.memberId),
            )
          : null,
    );
  }
}
