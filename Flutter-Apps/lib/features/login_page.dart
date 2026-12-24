import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../suite_theme.dart';
import 'server_connection.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    this.controller,
    this.serverUrl = '',
    this.onServerChanged,
    this.onServerTest,
  });
  final AppController? controller;
  final String serverUrl;
  final Future<void> Function(String)? onServerChanged;
  final Future<void> Function(String)? onServerTest;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _showPassword = false, _recovery = false;
  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      widget.controller?.authenticate(
        _email.text,
        _password.text,
        code: _code.text,
        recovery: _recovery,
      );
    }
  }

  Future<void> _settings() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ServerConnection(
      initialUrl: widget.serverUrl,
      onSave: widget.onServerChanged!,
      onTest: widget.onServerTest,
      editor: true,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null && widget.onServerChanged != null) {
      return ServerConnection(
        initialUrl: widget.serverUrl,
        onSave: widget.onServerChanged!,
        onTest: widget.onServerTest,
      );
    }
    final mfa = controller?.mfaToken != null;
    final busy = controller?.busy ?? false;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: suiteInk,
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(gradient: suiteHeader),
          child: SizedBox.expand(),
        ),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'Workspace access',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          if (widget.onServerChanged != null)
            IconButton(
              tooltip: 'Server settings',
              onPressed: busy || mfa ? null : _settings,
              icon: const Icon(Icons.settings_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _form,
                    child: AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: SuiteMark(size: 58),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Business Suite',
                            style: Theme.of(context).textTheme.headlineLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            mfa
                                ? 'Verify your sign-in'
                                : controller == null
                                ? 'Connect to your company server to sign in.'
                                : 'Sign in to your business workspace',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 18),
                          if (controller != null && !mfa) ...[
                            TextFormField(
                              controller: _email,
                              enabled: !busy,
                              decoration: const InputDecoration(
                                labelText: 'Work email',
                                prefixIcon: Icon(Icons.alternate_email),
                              ),
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              autofillHints: const [AutofillHints.username],
                              autocorrect: false,
                              validator: (v) =>
                                  v == null ||
                                      !RegExp(
                                        r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                      ).hasMatch(v.trim())
                                  ? 'Enter your work email'
                                  : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _password,
                              enabled: !busy,
                              obscureText: !_showPassword,
                              autofillHints: const [AutofillHints.password],
                              decoration: InputDecoration(
                                labelText: 'Password',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  tooltip: _showPassword
                                      ? 'Hide password'
                                      : 'Show password',
                                  onPressed: () => setState(
                                    () => _showPassword = !_showPassword,
                                  ),
                                  icon: Icon(
                                    _showPassword
                                        ? Icons.visibility_off
                                        : Icons.visibility,
                                  ),
                                ),
                              ),
                              onFieldSubmitted: (_) => _submit(),
                              validator: (v) => v == null || v.isEmpty
                                  ? 'Enter your password'
                                  : null,
                            ),
                          ] else if (mfa) ...[
                            TextFormField(
                              controller: _code,
                              enabled: !busy,
                              autofocus: true,
                              decoration: InputDecoration(
                                labelText: _recovery
                                    ? 'Recovery code'
                                    : 'Authenticator code',
                              ),
                              keyboardType: _recovery
                                  ? TextInputType.text
                                  : TextInputType.number,
                              onFieldSubmitted: (_) => _submit(),
                              validator: (v) => v == null || v.trim().isEmpty
                                  ? 'Enter your code'
                                  : null,
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Use a recovery code'),
                              value: _recovery,
                              onChanged: busy
                                  ? null
                                  : (v) => setState(() => _recovery = v),
                            ),
                            TextButton(
                              onPressed: busy ? null : controller?.cancelMfa,
                              child: const Text('Back to sign in'),
                            ),
                          ],
                          if (controller?.error != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              controller!.error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            if (controller.api.hasSession)
                              TextButton(
                                onPressed: controller.busy
                                    ? null
                                    : controller.loadAccount,
                                child: const Text('Retry loading account'),
                              ),
                          ],
                          if (controller != null) const SizedBox(height: 24),
                          if (controller != null)
                            FilledButton(
                              onPressed: busy ? null : _submit,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  busy
                                      ? 'Connecting…'
                                      : mfa
                                      ? 'Verify'
                                      : 'Sign in',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
