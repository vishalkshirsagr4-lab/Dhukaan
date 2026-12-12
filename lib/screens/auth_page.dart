import 'package:flutter/material.dart';
import '../data/sync_service.dart';

/// Merchant sign-up and sign-in screen.
class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _name = TextEditingController();
  final _mobile = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _register = true;
  bool _busy = false;
  bool _showPassword = false;
  bool _showConfirmPassword = false;
  String? _error;

  static const _api = String.fromEnvironment(
    'DHUKAAN_API_BASE_URL',
    defaultValue: 'https://dhukaan-api.vishalkshirsagr4.workers.dev',
  );

  @override
  void dispose() {
    _name.dispose();
    _mobile.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    final mobile = _mobile.text.replaceAll(RegExp(r'\D'), '');
    final password = _password.text;
    final confirmPassword = _confirmPassword.text;

    if (_register && name.length < 2) {
      setState(() => _error = 'Enter your full name.');
      return;
    }
    if (!RegExp(r'^\d{10}$').hasMatch(mobile)) {
      setState(() => _error = 'Enter a valid 10-digit mobile number.');
      return;
    }
    if (password.length < (_register ? 10 : 1) || password.length > 128) {
      setState(() => _error = _register
          ? 'Password must contain 10–128 characters.'
          : 'Enter your password (maximum 128 characters).');
      return;
    }
    if (_register && confirmPassword != password) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }

    setState(() { _busy = true; _error = null; });
    try {
      await SyncService.instance.authenticate(
        baseUrl: _api,
        mobile: mobile,
        password: password,
        register: _register,
        name: name,
      );
      // AuthGate observes SyncService.authState and opens the dashboard.
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.storefront_rounded, size: 54, color: Color(0xFF146B55)),
                  const SizedBox(height: 12),
                  Text('Dhukaan', textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
                  const SizedBox(height: 6),
                  Text(_register ? 'Create your merchant account' : 'Sign in to your shop',
                    textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 28),
                  if (_register) ...[
                    TextField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      autofillHints: const [AutofillHints.name],
                      decoration: const InputDecoration(
                        labelText: 'Full name *',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  TextField(
                    controller: _mobile,
                    keyboardType: TextInputType.phone,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    maxLength: 10,
                    decoration: const InputDecoration(
                      labelText: 'Mobile number *',
                      prefixIcon: Icon(Icons.phone_android),
                      prefixText: '+91 ',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _password,
                    obscureText: !_showPassword,
                    autofillHints: _register
                        ? const [AutofillHints.newPassword]
                        : const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: 'Password *',
                      helperText: _register ? 'Use at least 10 characters.' : null,
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        tooltip: _showPassword ? 'Hide password' : 'Show password',
                        onPressed: () => setState(() => _showPassword = !_showPassword),
                        icon: Icon(_showPassword ? Icons.visibility : Icons.visibility_off),
                      ),
                    ),
                    maxLength: 128,
                    onChanged: (_) { if (_error != null) setState(() => _error = null); },
                    onSubmitted: (_) => _busy ? null : _submit(),
                  ),
                  if (_register) ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: _confirmPassword,
                      obscureText: !_showConfirmPassword,
                      autofillHints: const [AutofillHints.newPassword],
                      maxLength: 128,
                      decoration: InputDecoration(
                        labelText: 'Confirm password *',
                        prefixIcon: const Icon(Icons.lock_outline),
                        counterText: '',
                        suffixIcon: IconButton(
                          tooltip: _showConfirmPassword ? 'Hide confirm password' : 'Show confirm password',
                          onPressed: () => setState(() => _showConfirmPassword = !_showConfirmPassword),
                          icon: Icon(_showConfirmPassword ? Icons.visibility : Icons.visibility_off),
                        ),
                      ),
                      onChanged: (_) { if (_error != null) setState(() => _error = null); },
                      onSubmitted: (_) => _busy ? null : _submit(),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      child: _busy
                          ? const SizedBox(width: 20, height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_register ? 'Create account' : 'Sign in'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() {
                      _register = !_register;
                      _error = null;
                      _confirmPassword.clear();
                      _showPassword = false;
                      _showConfirmPassword = false;
                    }),
                    child: Text(_register
                        ? 'Already have an account? Sign in'
                        : 'New to Dhukaan? Create an account'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Your shop records are saved locally. Cloud backup and sync require an internet connection.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
