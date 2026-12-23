// Registration / Login (Use Case 4.3.1).

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/twin/twin_host.dart';

class LoginRegisterScreen extends StatefulWidget {
  const LoginRegisterScreen({super.key});

  @override
  State<LoginRegisterScreen> createState() => _LoginRegisterScreenState();
}

class _LoginRegisterScreenState extends State<LoginRegisterScreen> {
  bool _isLogin = true;
  bool _submitting = false;
  String? _error;

  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final appState = context.read<AppState>();
    final error = _isLogin
        ? await appState.login(
            email: _emailCtrl.text, password: _passwordCtrl.text)
        : await appState.register(
            name: _nameCtrl.text,
            email: _emailCtrl.text,
            password: _passwordCtrl.text,
          );
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _error = error;
    });
    // On success, GoRouter's redirect (listening to AppState) takes over.
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final form = _FormPanel(
            translucent: !wide,
            isLogin: _isLogin,
            formKey: _formKey,
            nameCtrl: _nameCtrl,
            emailCtrl: _emailCtrl,
            passwordCtrl: _passwordCtrl,
            submitting: _submitting,
            error: _error,
            onToggle: () => setState(() {
              _isLogin = !_isLogin;
              _error = null;
            }),
            onSubmit: _submit,
          );

          if (!wide) {
            // Phones: one screen, with the login card as the focus. The
            // 3D twin (demo house under its shield) slowly turns behind
            // the card; the title and pitch sit above it and the feature
            // pills below it.
            return Stack(
              children: [
                Positioned(
                  left: -40,
                  right: -40,
                  top: constraints.maxHeight * 0.22,
                  bottom: 0,
                  child: TwinHost(
                    sceneJson: '{"backdrop":true}',
                    onRoomTap: (_) {},
                    interactive: false,
                  ),
                ),
                // Darkens the twin where text sits so it stays readable.
                const Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0, 0.3, 0.55, 1],
                          colors: [
                            AppColors.background,
                            Color(0xB314161B),
                            Color(0x3314161B),
                            Color(0xE614161B),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _HeroPanel(compact: true),
                        const SizedBox(height: 20),
                        form,
                        const SizedBox(height: 18),
                        const _FeaturePills(center: true),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }

          return Row(
            children: [
              const Expanded(flex: 5, child: _HeroPanel()),
              Expanded(
                flex: 4,
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: form,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HeroPanel extends StatelessWidget {
  final bool compact;
  const _HeroPanel({this.compact = false});

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: const [
            AppLogoMark(size: 40),
            SizedBox(width: 12),
            // Flexible so it wraps on small phones / large text settings.
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Home Safety Inspection System',
                      style: TextStyle(
                          fontFamily: AppFonts.display,
                          color: AppColors.ink,
                          fontWeight: FontWeight.w700,
                          fontSize: 19)),
                  Text('SENTINEL · PREVENTIVE HOME SAFETY',
                      style: TextStyle(
                          fontFamily: AppFonts.mono,
                          color: AppColors.gold,
                          letterSpacing: 1.4,
                          fontSize: 9.5)),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 18 : 36),
        Text.rich(
          TextSpan(children: [
            const TextSpan(text: 'Make home safety\n'),
            TextSpan(
                text: 'visible, preventive.',
                style: TextStyle(color: AppColors.gold.withValues(alpha: 0.95))),
          ]),
          style: AppFonts.displayStyle(compact ? 24 : 38, weight: FontWeight.w600),
        ),
        SizedBox(height: compact ? 8 : 14),
        Text(
          'AI-powered room inspection, a transparent Safety Score, appliance '
          'lifecycle tracking, ambient sound alerts, and AI-assisted floor '
          'plan & escape planning — no dedicated hardware required.',
          style: TextStyle(
              color: AppColors.ink2, fontSize: compact ? 12.5 : 13.5, height: 1.55),
        ),
        if (!compact) ...[
          const SizedBox(height: 22),
          const _FeaturePills(),
        ],
      ],
    );

    // Phones: the copy only; the screen lays out the twin, card and pills.
    if (compact) return content;

    // Wide: the 3D digital twin (demo house under its shield) fills the
    // panel behind the copy.
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.3, 0.1),
          radius: 1.1,
          colors: [Color(0xFF1C2029), AppColors.sidebar],
        ),
        border: Border(right: BorderSide(color: AppColors.line)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            left: 120,
            top: 160,
            child: TwinHost(sceneJson: '', onRoomTap: (_) {}),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(48, 56, 48, 56),
            child: Align(alignment: Alignment.topLeft, child: content),
          ),
        ],
      ),
    );
  }
}

class _FeaturePills extends StatelessWidget {
  final bool center;
  const _FeaturePills({this.center = false});

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: center ? WrapAlignment.center : WrapAlignment.start,
        spacing: 8,
        runSpacing: 8,
        children: const [
          _FeaturePill('AI Safety Inspector'),
          _FeaturePill('Appliance Passport'),
          _FeaturePill('Sound Guardian'),
          _FeaturePill('Escape Planner'),
        ],
      );
}

class _FeaturePill extends StatelessWidget {
  final String label;
  const _FeaturePill(this.label);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.card.withValues(alpha: 0.7),
        border: Border.all(color: AppColors.line2),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label,
          style: const TextStyle(
              color: AppColors.ink2, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}

class _FormPanel extends StatelessWidget {
  /// On phones the card is see-through so the twin shows behind it.
  final bool translucent;
  final bool isLogin;
  final GlobalKey<FormState> formKey;
  final TextEditingController nameCtrl;
  final TextEditingController emailCtrl;
  final TextEditingController passwordCtrl;
  final bool submitting;
  final String? error;
  final VoidCallback onToggle;
  final VoidCallback onSubmit;

  const _FormPanel({
    this.translucent = false,
    required this.isLogin,
    required this.formKey,
    required this.nameCtrl,
    required this.emailCtrl,
    required this.passwordCtrl,
    required this.submitting,
    required this.error,
    required this.onToggle,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(translucent ? 22 : 28),
      decoration: translucent
          ? BoxDecoration(
              color: AppColors.card.withValues(alpha: 0.58),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.gold.withValues(alpha: 0.28)),
              boxShadow: const [
                BoxShadow(color: Color(0x88000000), blurRadius: 32, offset: Offset(0, 16), spreadRadius: -14),
              ],
            )
          : cardDecoration(radius: 18),
      child: Form(
        key: formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isLogin ? 'Welcome back' : 'Create your account',
              style: AppFonts.displayStyle(24),
            ),
            const SizedBox(height: 4),
            Text(
              isLogin
                  ? 'Sign in to view your household safety status.'
                  : 'Register to start inspecting your home for hazards.',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 22),
            _SegmentToggle(isLogin: isLogin, onToggle: onToggle),
            const SizedBox(height: 20),
            if (!isLogin) ...[
              const Text('FULL NAME',
                  style: TextStyle(
                      fontFamily: AppFonts.mono,
                      fontSize: 10.5,
                      letterSpacing: 1.4,
                      color: AppColors.textMuted)),
              const SizedBox(height: 6),
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(hintText: 'Amber Tan'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 16),
            ],
            const Text('EMAIL',
                style: TextStyle(
                    fontFamily: AppFonts.mono,
                    fontSize: 10.5,
                    letterSpacing: 1.4,
                    color: AppColors.textMuted)),
            const SizedBox(height: 6),
            TextFormField(
              controller: emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(hintText: 'you@example.com'),
              validator: (v) => (v == null || !v.contains('@'))
                  ? 'Enter a valid email'
                  : null,
            ),
            const SizedBox(height: 16),
            const Text('PASSWORD',
                style: TextStyle(
                    fontFamily: AppFonts.mono,
                    fontSize: 10.5,
                    letterSpacing: 1.4,
                    color: AppColors.textMuted)),
            const SizedBox(height: 6),
            TextFormField(
              controller: passwordCtrl,
              obscureText: true,
              decoration: const InputDecoration(hintText: '••••••••'),
              onFieldSubmitted: (_) => onSubmit(),
              validator: (v) => (v == null || v.length < 6)
                  ? 'At least 6 characters'
                  : null,
            ),
            if (isLogin)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: submitting
                      ? null
                      : () => showDialog<void>(
                            context: context,
                            builder: (_) => _ResetPasswordDialog(initialEmail: emailCtrl.text),
                          ),
                  child: const Text('Forgot password?', style: TextStyle(fontSize: 12.5)),
                ),
              ),
            if (error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.critical.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(error!,
                    style: const TextStyle(
                        color: AppColors.critical, fontSize: 12.5)),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: submitting ? null : onSubmit,
                child: submitting
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.sidebar),
                      )
                    : Text(isLogin ? 'Login' : 'Create account'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sends a Firebase password-reset email. The message never says whether
/// an account exists for that address, so it can't be used to probe emails.
class _ResetPasswordDialog extends StatefulWidget {
  final String initialEmail;
  const _ResetPasswordDialog({required this.initialEmail});

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  late final _ctrl = TextEditingController(text: widget.initialEmail.trim());
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    final err = await context.read<AppState>().sendPasswordReset(_ctrl.text);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _sent = err == null;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Reset your password'),
      content: SizedBox(
        width: 380,
        child: _sent
            ? Text(
                'If an account exists for ${_ctrl.text.trim()}, a link to reset the '
                'password has been sent to it. Open the email, choose a new password, '
                'then come back and log in. Check your spam folder if it doesn’t arrive '
                'within a few minutes.',
                style: const TextStyle(height: 1.45),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Enter the email you registered with and we’ll send you a link '
                      'to choose a new password.',
                      style: TextStyle(height: 1.45)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _ctrl,
                    keyboardType: TextInputType.emailAddress,
                    autofocus: true,
                    decoration: const InputDecoration(hintText: 'you@example.com'),
                    onSubmitted: (_) => _sending ? null : _send(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!, style: const TextStyle(color: AppColors.critical, fontSize: 12.5)),
                  ],
                ],
              ),
      ),
      actions: _sent
          ? [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))]
          : [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(
                onPressed: _sending ? null : _send,
                child: Text(_sending ? 'Sending…' : 'Send reset link'),
              ),
            ],
    );
  }
}

class _SegmentToggle extends StatelessWidget {
  final bool isLogin;
  final VoidCallback onToggle;
  const _SegmentToggle({required this.isLogin, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.inset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
                label: 'Login', selected: isLogin, onTap: onToggle),
          ),
          Expanded(
            child: _SegmentButton(
                label: 'Register', selected: !isLogin, onTap: onToggle),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _SegmentButton(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: selected ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? Color.alphaBlend(AppColors.gold.withValues(alpha: 0.16), AppColors.cardHi)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
              color: selected ? AppColors.gold.withValues(alpha: 0.4) : Colors.transparent),
        ),
        alignment: Alignment.center,
        child: Text(label,
            style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                color: selected ? AppColors.ink : AppColors.textMuted)),
      ),
    );
  }
}
