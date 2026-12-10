import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../widgets.dart';

/// Accepts 012 345 678, 85512345678 or +85512345678 and returns +85512345678.
String normalizePhone(String input) {
  var digits = input.replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.startsWith('+')) return digits;
  if (digits.startsWith('855')) return '+$digits';
  if (digits.startsWith('0')) digits = digits.substring(1);
  return '+855$digits';
}

final _phonePattern = RegExp(r'^\+[1-9][0-9]{7,14}$');

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _telegram = TextEditingController();
  bool _register = false;
  bool _usesTelegram = true;
  bool _busy = false;
  bool _hidden = true;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final phone = normalizePhone(_phone.text);
    await attempt(context, () async {
      if (_register) {
        await api.register({
          'phone': phone,
          'password': _password.text,
          'name': _name.text.trim(),
          'uses_telegram': _usesTelegram,
          if (!_usesTelegram && _telegram.text.trim().isNotEmpty)
            'telegram_phone': normalizePhone(_telegram.text),
        });
      }
      await api.login(phone, _password.text);
    });
    if (mounted) setState(() => _busy = false);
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
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.two_wheeler,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'RentGo',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium,
                    ),
                    Text(
                      'Rent motorcycles, cars and bicycles in Cambodia. Pay in Cash at pickup.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 24),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Sign in')),
                        ButtonSegment(
                          value: true,
                          label: Text('Create account'),
                        ),
                      ],
                      selected: {_register},
                      onSelectionChanged: (s) =>
                          setState(() => _register = s.first),
                    ),
                    const SizedBox(height: 16),
                    if (_register) ...[
                      TextFormField(
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: 'Full name',
                        ),
                        textCapitalization: TextCapitalization.words,
                        validator: (v) =>
                            (v ?? '').trim().isEmpty ? 'Enter your name' : null,
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone number',
                        helperText: 'For example 012 345 678',
                      ),
                      validator: (v) =>
                          _phonePattern.hasMatch(normalizePhone(v ?? ''))
                          ? null
                          : 'Enter a valid phone number',
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      obscureText: _hidden,
                      textInputAction: _register
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onFieldSubmitted: (_) {
                        if (!_register && !_busy) _submit();
                      },
                      decoration: InputDecoration(
                        labelText: 'Password',
                        helperText: _register ? '12 to 128 characters' : null,
                        suffixIcon: IconButton(
                          tooltip: _hidden ? 'Show password' : 'Hide password',
                          icon: Icon(
                            _hidden ? Icons.visibility : Icons.visibility_off,
                          ),
                          onPressed: () => setState(() => _hidden = !_hidden),
                        ),
                      ),
                      validator: (v) => (v ?? '').length < 12
                          ? 'At least 12 characters'
                          : null,
                    ),
                    if (_register) ...[
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('This number uses Telegram'),
                        value: _usesTelegram,
                        onChanged: (v) => setState(() => _usesTelegram = v),
                      ),
                      if (!_usesTelegram)
                        TextFormField(
                          controller: _telegram,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Telegram number (optional)',
                          ),
                          validator: (v) =>
                              (v ?? '').trim().isEmpty ||
                                  _phonePattern.hasMatch(normalizePhone(v!))
                              ? null
                              : 'Enter a valid phone number',
                        ),
                      const SizedBox(height: 8),
                      Text(
                        'New accounts are Customer accounts. An Administrator enables Owner access.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (!_register)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => const RecoveryPage(),
                                ),
                              ),
                        child: const Text('Forgot password?'),
                      ),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: _busy
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(_register ? 'Create account' : 'Sign in'),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Server: ${Api.baseUrl}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RecoveryPage extends StatefulWidget {
  const RecoveryPage({super.key});
  @override
  State<RecoveryPage> createState() => _RecoveryState();
}

class _RecoveryState extends State<RecoveryPage> {
  final fields = List.generate(4, (_) => TextEditingController());
  int step = 0;
  bool busy = false;
  @override
  void dispose() {
    for (final c in fields) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> next() async {
    final phone = normalizePhone(fields[0].text),
        code = fields[1].text.trim(),
        password = fields[2].text;
    if (step == 0 && !_phonePattern.hasMatch(phone)) {
      toast(context, 'Enter a valid phone number', error: true);
      return;
    }
    if (step == 1 && code.isEmpty) {
      toast(context, 'Enter your SMS code', error: true);
      return;
    }
    if (step == 2 &&
        (password.length < 12 ||
            password.length > 128 ||
            password != fields[3].text)) {
      toast(
        context,
        'Use 12–128 characters and match both passwords',
        error: true,
      );
      return;
    }
    setState(() => busy = true);
    final ok = await attempt(context, () async {
      if (step == 0) await api.post('auth/recover', {'phone': phone});
      if (step == 2) {
        await api.post('auth/reset', {'code': code, 'password': password});
      }
    });
    if (!mounted) return;
    setState(() => busy = false);
    if (!ok) return;
    if (step == 2) {
      toast(context, 'Password updated. Sign in again.');
      Navigator.pop(context);
      return;
    }
    setState(() => step++);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(['Recover account', 'Enter SMS code', 'New password'][step]),
    ),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (step == 1)
          const Text(
            'If registered, you will receive a code. It expires in 10 minutes and is verified when you save your password.',
          ),
        for (int i = step; i <= (step == 2 ? 3 : step); i++)
          TextField(
            key: ValueKey(i),
            enabled: !busy,
            controller: fields[i],
            obscureText: i >= 2,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: [
                'Registered phone',
                'SMS code',
                'New password (12–128 characters)',
                'Confirm password',
              ][i],
            ),
          ),
        FilledButton(
          onPressed: busy ? null : next,
          child: Text(['Send code', 'Continue', 'Save password'][step]),
        ),
        if (step > 0)
          TextButton(
            onPressed: busy ? null : () => setState(() => step--),
            child: const Text('Previous step'),
          ),
      ],
    ),
  );
}
