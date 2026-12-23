// Data & Privacy (Settings > Data & Privacy): what the app stores, where,
// who can see it, and what leaves the device.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';

import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class DataPrivacyScreen extends StatelessWidget {
  const DataPrivacyScreen({super.key});

  static const _sections = <(IconData, Color, String, String)>[
    (
      Icons.cloud_outlined,
      ModuleColors.floorplan,
      'What is stored',
      'Your account (name, email and role) and your household data: '
          'inspections with their room photos, detected hazards, Safety '
          'Scores, appliances and maintenance reminders, the floor plan, '
          'alerts and your family group. It is kept in Google Cloud Firestore '
          'under your household, so signing in on another device shows the '
          'same data. Photos are reduced in size before they are saved.',
    ),
    (
      Icons.lock_outline_rounded,
      ModuleColors.dashboard,
      'Sign-in',
      'Sign-in uses Firebase Authentication. Your password goes only to '
          'Firebase; the app never stores or sees it after you sign in.',
    ),
    (
      Icons.groups_outlined,
      ModuleColors.family,
      'Who can see your data',
      'Only you, plus the family members you invite and who accept. They can '
          'view your household’s Safety Score, inspections, floor plan, '
          'appliances and alerts. They can change them only if you set them to '
          '“Can edit” in Family Group; only you can invite or remove people. Your name and '
          'email are visible only to you and the people you share a household '
          'with; other users cannot look you up. The owner can remove a member '
          'at any time, which ends their access, and a member can leave on '
          'their own. Firebase security rules '
          'enforce all of this on the server.',
    ),
    (
      Icons.auto_awesome_outlined,
      ModuleColors.inspector,
      'AI photo analysis',
      'When you analyse a room photo, a floor-plan photo or an appliance '
          'nameplate, that photo is sent to Google Gemini (or Groq as a '
          'backup) to detect hazards or read the label. Your name and email '
          'are not sent with it.',
    ),
    (
      Icons.graphic_eq_rounded,
      ModuleColors.sound,
      'Sound Guardian',
      'Sound is analysed on this device and is never recorded or uploaded. '
          'Only what it recognised (for example “Glass breaking”) and the time '
          'are saved, as an alert.',
    ),
    (
      Icons.mail_outline_rounded,
      ModuleColors.alerts,
      'Family invitations',
      'When you invite someone, their email address is saved with the '
          'invitation, and the phone app sends an invitation email to it.',
    ),
    (
      Icons.phone_android_rounded,
      ModuleColors.settings,
      'On this device only',
      'Display preferences (sound effects, visual effects) and the '
          'notifications for maintenance reminders are kept on this device.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Data & Privacy')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: _sections.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              if (i == _sections.length) return const _DeleteAccountCard();
              final (icon, color, title, body) = _sections[i];
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: cardDecoration(),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IconTile(icon: icon, color: color, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            body,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.5,
                              color: AppColors.ink2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Lets the user permanently delete their account and everything stored
/// for it, after typing their password again.
class _DeleteAccountCard extends StatelessWidget {
  const _DeleteAccountCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.critical.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.critical.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Delete your account',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text(
            'Permanently deletes your account and everything in your household: '
            'inspections and photos, hazards, scores, appliances, reminders, the '
            'floor plan and alerts. Your family members lose access, and you leave '
            'any household you joined. This cannot be undone.',
            style: TextStyle(fontSize: 12.5, height: 1.5, color: AppColors.ink2),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.critical,
              side: const BorderSide(color: AppColors.critical),
            ),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const _DeleteAccountDialog(),
            ),
            icon: const Icon(Icons.delete_forever_outlined, size: 18),
            label: const Text('Delete my account'),
          ),
        ],
      ),
    );
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _password = TextEditingController();
  bool _confirmed = false;
  bool _deleting = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    setState(() {
      _deleting = true;
      _error = null;
    });
    final nav = Navigator.of(context, rootNavigator: true);
    final err = await context.read<AppState>().deleteAccount(_password.text);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _deleting = false;
        _error = err;
      });
      return;
    }
    // Close the dialog and the Data & Privacy page; signed out, the app
    // returns to the login screen.
    nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final email = context.read<AppState>().currentUser?.email ?? '';
    return AlertDialog(
      title: const Text('Delete your account?'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Everything stored for $email will be deleted for good. '
              'Enter your password to confirm it’s you.',
              style: const TextStyle(height: 1.45),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              obscureText: true,
              enabled: !_deleting,
              decoration: const InputDecoration(hintText: 'Password'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _confirmed,
              onChanged: _deleting ? null : (v) => setState(() => _confirmed = v ?? false),
              title: const Text('I understand this cannot be undone',
                  style: TextStyle(fontSize: 13)),
            ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: AppColors.critical, fontSize: 12.5)),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: _deleting ? null : () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.critical),
          onPressed: (_deleting || !_confirmed || _password.text.isEmpty) ? null : _delete,
          child: Text(_deleting ? 'Deleting…' : 'Delete account'),
        ),
      ],
    );
  }
}

/// The small "Data & Privacy  >" row in Settings that opens the full page.
class DataPrivacyTile extends StatelessWidget {
  const DataPrivacyTile({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(builder: (_) => const DataPrivacyScreen()),
        ),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: cardDecoration(),
          child: const Row(
            children: [
              IconTile(
                icon: Icons.shield_outlined,
                color: ModuleColors.settings,
                size: 34,
              ),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Data & Privacy',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
