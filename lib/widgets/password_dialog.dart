import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/firebase_service.dart';
import '../theme/app_theme.dart';

class PasswordDialog extends StatefulWidget {
  const PasswordDialog.reset({
    super.key,
    required this.service,
    required this.initialEmail,
  }) : userId = null;

  const PasswordDialog.change({
    super.key,
    required this.service,
    required String this.userId,
  }) : initialEmail = '';

  final FirebaseService service;
  final String initialEmail;
  final String? userId;

  @override
  State<PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<PasswordDialog> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _sending = false;
  bool _done = false;
  String? _error;

  bool get _reset => widget.userId == null;

  @override
  void dispose() {
    _email.dispose();
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String _failure(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'invalid-email':
          return 'Enter a valid email address.';
        case 'network-request-failed':
          return 'Check your internet connection and try again.';
        case 'too-many-requests':
          return 'Too many attempts. Please try again later.';
        case 'weak-password':
        case 'password-does-not-meet-requirements':
          return 'Choose a stronger password and try again.';
        case 'requires-recent-login':
        case 'user-token-expired':
        case 'user-mismatch':
          return 'Please sign in again before changing your password.';
        case 'wrong-password':
        case 'invalid-credential':
        case 'invalid-login-credentials':
          if (!_reset) return 'Your current password is incorrect.';
      }
    }
    return _reset
        ? 'Unable to send a reset link right now. Please try again.'
        : 'Unable to change your password. Please try again.';
  }

  Future<void> _submit() async {
    if (_sending || _done || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      if (_reset) {
        await widget.service.sendPasswordResetEmailAsync(_email.text.trim());
      } else {
        await widget.service.changePasswordAsync(
          userId: widget.userId!,
          currentPassword: _current.text,
          newPassword: _next.text,
        );
      }
      if (mounted) setState(() => _done = true);
    } catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        backgroundColor: AppTheme.cardBackground,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        scrollable: true,
        title: Text(
          _reset ? 'Forgot Password?' : 'Change Password',
          style: const TextStyle(color: Colors.white, fontSize: 20),
        ),
        content: _done
            ? Text(
                _reset
                    ? 'If an account exists for this email, we’ll send a reset link. Check your inbox and spam folder.'
                    : 'Your password has been changed.',
                style: const TextStyle(color: Colors.white),
              )
            : Form(
                key: _form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_reset) ...[
                      const Text(
                        'Enter your email to request a password reset link.',
                        style: TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _email,
                        enabled: !_sending,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        decoration: const InputDecoration(
                          labelText: 'Email Address',
                        ),
                        validator: (value) =>
                            RegExp(
                              r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                            ).hasMatch(value?.trim() ?? '')
                            ? null
                            : 'Enter a valid email address.',
                        onFieldSubmitted: (_) => _submit(),
                      ),
                    ] else ...[
                      _passwordField(
                        _current,
                        'Current Password',
                        (v) =>
                            v.isEmpty ? 'Enter your current password.' : null,
                      ),
                      const SizedBox(height: 14),
                      _passwordField(_next, 'New Password', (v) {
                        if (v.length < 6 || v.trim().isEmpty) {
                          return 'Use at least 6 characters.';
                        }
                        if (v == _current.text) {
                          return 'Choose a different password.';
                        }
                        return null;
                      }),
                      const SizedBox(height: 14),
                      _passwordField(
                        _confirm,
                        'Confirm Password',
                        (v) =>
                            v == _next.text ? null : 'Passwords do not match.',
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
        actions: [
          if (!_sending)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_done ? 'Done' : 'Cancel'),
            ),
          if (!_done)
            FilledButton(
              onPressed: _sending ? null : _submit,
              child: Text(
                _sending
                    ? 'Please wait…'
                    : _reset
                    ? 'Send Reset Link'
                    : 'Save Password',
              ),
            ),
        ],
      ),
    );
  }

  Widget _passwordField(
    TextEditingController controller,
    String label,
    String? Function(String) validate,
  ) {
    final last = controller == _confirm;
    return TextFormField(
      controller: controller,
      enabled: !_sending,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: [
        controller == _current
            ? AutofillHints.password
            : AutofillHints.newPassword,
      ],
      decoration: InputDecoration(labelText: label, errorMaxLines: 2),
      validator: (value) => validate(value ?? ''),
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      onFieldSubmitted: last ? (_) => _submit() : null,
    );
  }
}
