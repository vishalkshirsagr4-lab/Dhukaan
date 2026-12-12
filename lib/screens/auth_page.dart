import 'package:flutter/material.dart';
import '../data/sync_service.dart';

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
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final mobile = _mobile.text.replaceAll(RegExp(r'\D'), '');
    final password = _password.text;

    if (_register && name.length < 2) {
      setState(() => _error = 'Enter your full name (at least 2 characters).');
      return;
    }
    if (!RegExp(r'^\d{10}$').hasMatch(mobile)) {
      setState(() => _error = 'Enter a valid 10-digit mobile number.');
      return;
    }
    if (_register && (password.length < 10 || password.length > 128)) {
      setState(() => _error = 'Password must contain 10–128 characters.');
      return;
    }
    if (password.isEmpty || password.length > 128) {
      setState(() => _error = 'Enter your password (maximum 128 characters).');
      return;
    }
    if (_register && password != _confirmPassword.text) {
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
    } catch (error) {
      if (!mounted) return;
      final message = error.toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('Exception: ', '');
      final lowerMessage = message.toLowerCase();
      final friendlyMessage = message.contains('SocketException')
          ? 'Could not connect. Check your internet connection and try again.'
          : message.contains('TimeoutException')
              ? 'The server took too long to respond. Please try again.'
              : lowerMessage.contains('email')
                  ? (_register
                      ? 'Dhukaan registration uses your 10-digit mobile number, not email. Please check your mobile number and try again. If this message continues, the app server needs updating.'
                      : 'Sign in with the 10-digit mobile number registered with your shop.')
                  : message;
      setState(() => _error = friendlyMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showPasswordHelp() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forgot password?'),
        content: const Text(
          'Self-service password recovery is not enabled yet. Contact the Dhukaan app administrator for account recovery. Never share your current password or verification codes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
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
                  Container(
                    width: 88,
                    height: 88,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE5F2ED),
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: const Icon(Icons.storefront_rounded,
                      size: 54, color: Color(0xFF146B55)),
                  ),
                  const SizedBox(height: 16),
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
                      textInputAction: TextInputAction.next,
                      maxLength: 80,
                      decoration: const InputDecoration(
                        labelText: 'Full name *',
                        prefixIcon: Icon(Icons.person_outline),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  TextField(
                    controller: _mobile,
                    keyboardType: TextInputType.phone,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    textInputAction: TextInputAction.next,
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
                    textInputAction: _register ? TextInputAction.next : TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Password *',
                      helperText: _register ? 'Use 10–128 characters.' : null,
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        onPressed: () => setState(() => _showPassword = !_showPassword),
                        icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                      ),
                    ),
                    onSubmitted: (_) { if (!_register && !_busy) _submit(); },
                  ),
                  if (_register) ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: _confirmPassword,
                      obscureText: !_showConfirmPassword,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: 'Confirm password *',
                        prefixIcon: const Icon(Icons.lock_reset_outlined),
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => _showConfirmPassword = !_showConfirmPassword),
                          icon: Icon(_showConfirmPassword ? Icons.visibility_off : Icons.visibility),
                        ),
                      ),
                      onSubmitted: (_) { if (!_busy) _submit(); },
                    ),
                  ],
                  if (!_register)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _busy ? null : _showPasswordHelp,
                        child: const Text('Forgot password?'),
                      ),
                    ),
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
                      _password.clear();
                      _confirmPassword.clear();
                    }),
                    child: Text(_register
                        ? 'Already have an account? Sign in'
                        : 'New to Dhukaan? Create an account'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Your shop records stay on this device. Cloud backup and sync need an internet connection.',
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
