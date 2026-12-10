import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../services/api_client.dart';
import '../state/auth_controller.dart';
import '../widgets/common.dart';

/// Login and signup share one screen with a dark hatched hero.
class AuthFlow extends StatefulWidget {
  const AuthFlow({super.key});
  @override
  State<AuthFlow> createState() => _AuthFlowState();
}

class _AuthFlowState extends State<AuthFlow> {
  bool _signup = false;
  bool _loading = false;
  bool _showPassword = false;
  String _error = '';
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = context.read<AuthController>();
    final email = _email.text.trim();
    if (email.isEmpty ||
        _password.text.isEmpty ||
        (_signup && (_name.text.trim().isEmpty || _confirm.text.isEmpty))) {
      setState(
        () => _error = _signup
            ? 'Complete all fields to continue.'
            : 'Enter your email and password to continue.',
      );
      return;
    }
    if (_signup && _password.text != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() {
      _error = '';
      _loading = true;
    });
    try {
      if (_signup) {
        await auth.signup(_name.text.trim(), email, _password.text);
      } else {
        await auth.login(email, _password.text);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = context.select<AuthController, String>((a) => a.serverUrl);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: AgriColors.forest,
      // The form fills whatever height is left, so no forest band shows under it on tall screens.
      body: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: _AuthHero(
              title: _signup ? 'Create your account' : 'Welcome back',
              subtitle: _signup
                  ? 'Set up your farmer profile to get your field’s disease forecast.'
                  : 'Check your tomato field, scan leaves for disease and ask what to do.',
            ),
          ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Container(
                padding: EdgeInsets.fromLTRB(22, 12, 22, bottom + 24),
                decoration: const BoxDecoration(
                  color: AgriColors.surface,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                ),
                child: AutofillGroup(
                  child: Column(
                    children: [
                      if (_signup)
                        AgriTextField(
                          label: 'Full name',
                          controller: _name,
                          hint: 'Your name',
                          textCapitalization: TextCapitalization.words,
                          autofill: const [AutofillHints.name],
                        ),
                      AgriTextField(
                        label: 'Email address',
                        controller: _email,
                        hint: 'farmer@example.com',
                        keyboardType: TextInputType.emailAddress,
                        autofill: const [AutofillHints.email],
                      ),
                      AgriTextField(
                        label: 'Password',
                        controller: _password,
                        hint: _signup
                            ? 'Create a password'
                            : 'Enter your password',
                        obscure: !_showPassword,
                        autofill: [
                          _signup
                              ? AutofillHints.newPassword
                              : AutofillHints.password,
                        ],
                        suffix: IconButton(
                          tooltip: _showPassword
                              ? 'Hide password'
                              : 'Show password',
                          icon: Icon(
                            _showPassword
                                ? Icons.visibility_off
                                : Icons.visibility,
                            color: AgriColors.textMuted,
                          ),
                          onPressed: () =>
                              setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                      if (_signup)
                        AgriTextField(
                          label: 'Confirm password',
                          controller: _confirm,
                          hint: 'Repeat your password',
                          obscure: !_showPassword,
                        ),
                      if (_error.isNotEmpty) ErrorBanner(_error),
                      const SizedBox(height: 20),
                      PrimaryButton(
                        label: _signup ? 'Create account' : 'Log in',
                        icon: _signup ? Icons.person_add_alt_1 : Icons.login,
                        loading: _loading,
                        onPressed: _submit,
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _signup
                                ? 'Already have an account?'
                                : 'New to AgriBot?',
                            style: const TextStyle(color: AgriColors.textMuted),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _signup = !_signup;
                              _error = '';
                            }),
                            child: Text(
                              _signup ? 'Log in' : 'Create an account',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AgriColors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      TextButton.icon(
                        onPressed: () => showServerDialog(context),
                        icon: const Icon(
                          Icons.dns_outlined,
                          size: 16,
                          color: AgriColors.textFaint,
                        ),
                        label: Text(
                          'Server: $server',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AgriColors.textFaint,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthHero extends StatelessWidget {
  const _AuthHero({required this.title, required this.subtitle});
  final String title, subtitle;
  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    // The hero takes about two fifths of the screen so the form below never floats in empty space.
    final room = (MediaQuery.sizeOf(context).height * 0.4 - top - 260).clamp(32.0, 140.0);
    return Padding(
      padding: EdgeInsets.fromLTRB(24, top + 28, 24, 44),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.eco, color: AgriColors.mintStrong, size: 30),
          const SizedBox(width: 8),
          Text('AgriBot', style: AgriText.display.copyWith(color: AgriColors.textOnDark, fontSize: 30)),
        ]),
        SizedBox(height: 56 + room),
        Text(title, style: AgriText.display.copyWith(color: AgriColors.textOnDark, fontSize: 46)),
        const SizedBox(height: 10),
        Text(subtitle, style: AgriText.text.copyWith(color: AgriColors.textOnDarkMuted, fontSize: 17)),
      ]),
    );
  }
}

/// Lets the farmer point the app at a different backend without rebuilding.
Future<void> showServerDialog(BuildContext context) async {
  final auth = context.read<AuthController>();
  final controller = TextEditingController(text: auth.serverUrl);
  String? result;
  bool testing = false;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        backgroundColor: AgriColors.surface,
        title: const Text('Server address'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The computer running the AgriBot backend, e.g. http://192.168.1.20:5001',
              style: AgriText.small,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
            if (result != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(result!, style: AgriText.small),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: testing
                ? null
                : () async {
                    setState(() => testing = true);
                    final ok = await ApiClient.ping(
                      controller.text.trim().replaceAll(RegExp(r'/+$'), ''),
                    );
                    setState(() {
                      testing = false;
                      result = ok
                          ? 'Server reachable.'
                          : 'Could not reach that server.';
                    });
                  },
            child: Text(testing ? 'Testing…' : 'Test'),
          ),
          FilledButton(
            onPressed: () async {
              await auth.setServerUrl(controller.text);
              if (context.mounted) Navigator.pop(context);
            },
            style: FilledButton.styleFrom(backgroundColor: AgriColors.forest),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
}
