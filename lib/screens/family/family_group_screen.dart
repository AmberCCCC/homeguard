// Manage Family Group (Use Case 4.3.15). The member roster shown here
// follows the Dashboard's household switcher, same as every other
// screen -- switch to another household you've been granted access to
// and this shows ITS members. Only invite/remove stay locked to your
// own household (AppState.ownHouseholdId): you can look at someone
// else's Family Group, but only its actual owner can manage it, so
// those controls hide while viewing a household that isn't yours.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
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
          if (appState.invitesForMe.isNotEmpty) ...[
            const InvitationsCard(),
            const SizedBox(height: 16),
          ],
          SectionCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Eyebrow('Shared household'),
                      const SizedBox(height: 4),
                      Text('Family Group', style: AppFonts.displayStyle(21)),
                      const SizedBox(height: 4),
                      Text(
                        viewingOwnHousehold
                            ? 'Invite people to view your household\'s Safety '
                                'Score, floor plan and alerts. Each member is '
                                '“View only” unless you set them to “Can edit”. '
                                'They keep their own household too.'
                            : 'You\'re viewing another household\'s Family '
                                'Group. Only its owner can invite or remove '
                                'members; you can leave it at any time.',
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
                  )
                else
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.critical,
                      side: const BorderSide(color: AppColors.critical),
                    ),
                    onPressed: () => _confirmLeave(
                        context,
                        (appState.userById(appState.householdId)?.name) ?? 'this household'),
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: const Text('Leave'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Constellation',
            trailing: Text('${members.where((m) => !m.isPending).length} JOINED · '
                '${members.where((m) => m.isPending).length} PENDING',
                style: AppFonts.label(size: 9)),
            child: _Constellation(
              owner: (appState.userById(appState.householdId) ?? appState.currentUser!).name,
              members: members,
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

  Future<void> _confirmLeave(BuildContext context, String owner) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave this household?'),
        content: Text(
            'You will no longer see $owner’s home, Safety Score or alerts. Your own '
            'household is not affected. To join again, $owner has to invite you again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.critical),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final err = await context.read<AppState>().leaveCurrentHousehold();
    messenger.showSnackBar(SnackBar(
        content: Text(err ?? 'You left $owner’s household. You’re back in your own home.')));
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
                if (err != null && !err.startsWith('EMAIL:')) {
                  setState(() => error = err);
                  return;
                }
                if (!context.mounted) return;
                final messenger = ScaffoldMessenger.of(context);
                final to = emailCtrl.text.trim();
                Navigator.pop(context);
                messenger.showSnackBar(SnackBar(
                  duration: const Duration(seconds: 6),
                  content: Text(err == null
                      ? 'Invitation emailed to $to. They join once they accept it in Home Safety Inspection System.'
                      : kIsWeb
                          // The website never emails (its build has no mailer secret).
                          ? 'Invitation saved. The website doesn’t send emails, so let $to know: '
                              'they’ll see the invitation when they sign in with that email. '
                              '(Inviting from the phone app also emails them.)'
                          : 'Invitation saved — $to will see it when they sign in, but the email '
                              'was not sent: ${err.substring(6)}'),
                ));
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
      leading: const AppLogoMark(size: 40),
      title: Text(homeowner.name),
      subtitle: Text('${homeowner.email} · Homeowner${isYou ? ' (you)' : ''}'),
      trailing: const RiskPill(riskLevel: 'Owner'),
    );
  }
}

/// The member's own profile name once they've joined (it follows any
/// change they make); before that, the name typed in the invitation.
String memberDisplayName(AppState app, FamilyGroupMember m) {
  final profile = m.userId == null ? null : app.userById(m.userId!);
  if (profile != null && profile.name.trim().isNotEmpty) return profile.name;
  return m.invitedName.isEmpty ? m.invitedEmail : m.invitedName;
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _tile(context),
        // On its own line, under the name, so it fits narrow phones.
        Padding(
          padding: const EdgeInsets.only(left: 56, bottom: 6),
          child: canManage
              ? _PermissionSwitch(member: member)
              : _PermissionLabel(canEdit: member.canEdit),
        ),
      ],
    );
  }

  Widget _tile(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: member.isPending
            ? AppColors.textMuted.withValues(alpha: 0.15)
            : ModuleColors.family.withValues(alpha: 0.16),
        child: Icon(
          member.isPending ? Icons.hourglass_top_rounded : Icons.person_rounded,
          color: member.isPending ? AppColors.textMuted : ModuleColors.family,
        ),
      ),
      title: Text(
        memberDisplayName(context.read<AppState>(), member) +
            (isCurrentUser ? ' (you)' : ''),
      ),
      subtitle: Text(
        '${member.invitedEmail} · ${member.isPending ? 'Invitation sent — waiting for them to accept' : 'Joined ${DateFormat('d MMM yyyy').format(member.joinedAt)}'}',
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

/// The owner picks what a member may do: view only, or view and edit.
class _PermissionSwitch extends StatelessWidget {
  final FamilyGroupMember member;
  const _PermissionSwitch({required this.member});

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<bool>(
      segments: const [
        ButtonSegment(value: false, label: Text('View only')),
        ButtonSegment(value: true, label: Text('Can edit')),
      ],
      selected: {member.canEdit},
      showSelectedIcon: false,
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
      ),
      onSelectionChanged: (v) async {
        try {
          await context.read<AppState>().setMemberCanEdit(member.memberId, v.first);
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('Could not change the permission: $e')));
          }
        }
      },
    );
  }
}

class _PermissionLabel extends StatelessWidget {
  final bool canEdit;
  const _PermissionLabel({required this.canEdit});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(canEdit ? Icons.edit_outlined : Icons.visibility_outlined,
          size: 14, color: AppColors.textMuted),
      const SizedBox(width: 5),
      Text(canEdit ? 'Can edit' : 'View only',
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
    ]);
  }
}

/// The household as a small constellation: the homeowner's shield at the
/// centre, members orbiting it (pending invites drawn dashed and dim).
class _Constellation extends StatelessWidget {
  final String owner;
  final List<FamilyGroupMember> members;
  const _Constellation({required this.owner, required this.members});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 230,
      child: LayoutBuilder(builder: (context, c) {
        final size = Size(c.maxWidth, 230);
        final centre = size.center(Offset.zero);
        final n = members.length;
        final r = math.min(size.width / 2 - 56, 82.0);
        Offset at(int i) {
          final a = -math.pi / 2 + (n == 0 ? 0 : i / n * 2 * math.pi);
          return centre + Offset(math.cos(a) * r * 1.5, math.sin(a) * r);
        }

        String initials(String name) => name
            .trim()
            .split(RegExp(r'\s+'))
            .where((p) => p.isNotEmpty)
            .take(2)
            .map((p) => p[0].toUpperCase())
            .join();

        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _OrbitPainter(
                    centre: centre,
                    rx: r * 1.5,
                    ry: r,
                    nodes: [for (var i = 0; i < n; i++) Offset.lerp(centre, at(i), t)!],
                    pending: [for (final m in members) m.isPending],
                  ),
                ),
              ),
              Positioned(
                left: centre.dx - 26,
                top: centre.dy - 26,
                child: Tooltip(
                  message: '$owner · Homeowner',
                  child: const AppLogoMark(size: 52),
                ),
              ),
              for (var i = 0; i < n; i++)
                Positioned(
                  left: Offset.lerp(centre, at(i), t)!.dx - 20,
                  top: Offset.lerp(centre, at(i), t)!.dy - 20,
                  child: Opacity(
                    opacity: t,
                    child: Tooltip(
                      message: memberDisplayName(context.read<AppState>(), members[i]) +
                          (members[i].isPending ? ' · invitation pending' : ' · member'),
                      child: Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.cardHi,
                          border: Border.all(
                            color: members[i].isPending
                                ? AppColors.textMuted.withValues(alpha: 0.5)
                                : ModuleColors.family,
                            width: 1.6,
                          ),
                        ),
                        child: Text(
                          initials(memberDisplayName(context.read<AppState>(), members[i])),
                          style: AppFonts.displayStyle(13,
                              color: members[i].isPending ? AppColors.textMuted : AppColors.ink),
                        ),
                      ),
                    ),
                  ),
                ),
              if (n == 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 6,
                  child: Text('Invite someone to add them to your constellation',
                      textAlign: TextAlign.center, style: AppFonts.label(size: 9)),
                ),
            ],
          ),
        );
      }),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  final Offset centre;
  final double rx, ry;
  final List<Offset> nodes;
  final List<bool> pending;
  _OrbitPainter({
    required this.centre,
    required this.rx,
    required this.ry,
    required this.nodes,
    required this.pending,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final orbit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.07);
    canvas.drawOval(Rect.fromCenter(center: centre, width: rx * 2, height: ry * 2), orbit);
    canvas.drawOval(Rect.fromCenter(center: centre, width: rx * 1.1, height: ry * 1.1), orbit);
    for (var i = 0; i < nodes.length; i++) {
      final p = Paint()
        ..strokeWidth = 1.3
        ..color = pending[i]
            ? AppColors.textMuted.withValues(alpha: 0.35)
            : ModuleColors.family.withValues(alpha: 0.55);
      if (pending[i]) {
        final d = nodes[i] - centre;
        final len = d.distance;
        if (len == 0) continue;
        final u = d / len;
        for (var s = 0.0; s < len; s += 8) {
          canvas.drawLine(centre + u * s, centre + u * math.min(s + 4, len), p);
        }
      } else {
        canvas.drawLine(centre, nodes[i], p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter old) => true;
}

/// Invitations to other households, waiting for this user's decision.
class InvitationsCard extends StatefulWidget {
  const InvitationsCard({super.key});

  @override
  State<InvitationsCard> createState() => _InvitationsCardState();
}

class _InvitationsCardState extends State<InvitationsCard> {
  String? _busy;

  Future<void> _act(String memberId, bool accept) async {
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = memberId);
    final err = accept ? await app.acceptInvite(memberId) : await app.declineInvite(memberId);
    if (!mounted) return;
    setState(() => _busy = null);
    messenger.showSnackBar(SnackBar(
      content: Text(err ??
          (accept
              ? 'Joined. Switch to that household from the Dashboard.'
              : 'Invitation declined.')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final invites = context.watch<AppState>().invitesForMe;
    return SectionCard(
      title: 'Invitations for you',
      tint: ModuleColors.family,
      child: Column(
        children: [
          for (final inv in invites)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                const IconTile(icon: Icons.mail_rounded, color: ModuleColors.family, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${inv.fromName} invited you to their household',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      if (inv.fromEmail.isNotEmpty)
                        Text(inv.fromEmail,
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (_busy == inv.member.memberId)
                  const SizedBox(
                      width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    TextButton(
                      onPressed: () => _act(inv.member.memberId, false),
                      child: const Text('Decline'),
                    ),
                    FilledButton(
                      onPressed: () => _act(inv.member.memberId, true),
                      child: const Text('Accept'),
                    ),
                  ]),
              ]),
            ),
        ],
      ),
    );
  }
}
