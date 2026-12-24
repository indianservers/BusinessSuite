import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../suite_theme.dart';

/// Shared by first launch and the server editor on the sign-in page.
class ServerConnection extends StatefulWidget {
  const ServerConnection({
    super.key,
    required this.onSave,
    this.onTest,
    this.initialUrl = '',
    this.editor = false,
  });
  final Future<void> Function(String) onSave;
  final Future<void> Function(String)? onTest;
  final String initialUrl;
  final bool editor;

  @override
  State<ServerConnection> createState() => _ServerConnectionState();
}

class _ServerConnectionState extends State<ServerConnection> {
  late String _url = widget.initialUrl;
  String? _error;
  bool _tested = false, _saving = false, _testing = false;
  bool get _busy => _saving || _testing;

  Future<void> _submit({bool test = false}) async {
    if (_busy) return;
    final address = _url.trim();
    if (address.isEmpty) {
      setState(() => _error = 'Enter your company server address.');
      return;
    }
    setState(() {
      _testing = test;
      _saving = !test;
      _error = null;
      _tested = false;
    });
    try {
      if (test) {
        await widget.onTest!(address);
        if (mounted) setState(() => _tested = true);
      } else {
        await widget.onSave(address);
        if (mounted && widget.editor) Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = switch (error) {
            ArgumentError() => '${error.message}',
            ApiFailure() => error.message,
            _ =>
              test
                  ? 'Could not reach the server.'
                  : 'Could not save server settings.',
          },
        );
      }
    } finally {
      if (mounted) setState(() => _saving = _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final field = TextFormField(
      initialValue: _url,
      enabled: !_busy,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      autocorrect: false,
      enableSuggestions: false,
      onFieldSubmitted: (_) => _submit(),
      onChanged: (value) {
        _url = value;
        if (_tested || _error != null) {
          setState(() {
            _tested = false;
            _error = null;
          });
        }
      },
      decoration: InputDecoration(
        prefixIcon: const Icon(LucideIcons.link, size: 19),
        labelText: 'Business Suite server URL',
        hintText: 'https://suite.example.com',
        floatingLabelBehavior: FloatingLabelBehavior.always,
        errorText: _error,
        errorMaxLines: 4,
        helperText: _tested ? 'Business Suite server reached.' : null,
        helperMaxLines: 2,
      ),
    );
    final test = TextButton.icon(
      icon: Icon(
        _tested ? Icons.check_circle_outline : Icons.wifi_tethering,
        size: 18,
      ),
      onPressed: _busy ? null : () => _submit(test: true),
      label: Text(_testing ? 'Testing…' : 'Test connection'),
    );
    if (widget.editor) {
      return AlertDialog(
        scrollable: true,
        title: const Text('Server settings'),
        content: field,
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          if (widget.onTest != null) test,
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: const Text('Save'),
          ),
        ],
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xff171542),
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xff191646), Color(0xff392184), Color(0xff171542)],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, box) {
                final compact = box.maxHeight < 560;
                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 18,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SuiteMark(size: 32),
                                  SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      'Business Suite',
                                      style: TextStyle(
                                        fontSize: 21,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (!compact) const _ModuleOrbit(),
                              if (compact) const SizedBox(height: 16),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(26),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    24,
                                    20,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        'Connect your workspace',
                                        style: Theme.of(context)
                                            .textTheme
                                            .headlineSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -.65,
                                              height: 1.12,
                                            ),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        'Enter the server address from your administrator. You’ll sign in next.',
                                        style: TextStyle(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                          height: 1.45,
                                        ),
                                      ),
                                      const SizedBox(height: 22),
                                      field,
                                      const SizedBox(height: 14),
                                      FilledButton.icon(
                                        onPressed: _busy ? null : _submit,
                                        iconAlignment: IconAlignment.end,
                                        icon: const Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 19,
                                        ),
                                        label: Text(
                                          _saving ? 'Connecting…' : 'Continue',
                                        ),
                                      ),
                                      if (widget.onTest != null) test,
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ModuleOrbit extends StatelessWidget {
  const _ModuleOrbit();

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: SizedBox(
        height: 188,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: reduce ? 1.0 : 0.0, end: 1.0),
          duration: reduce ? Duration.zero : const Duration(milliseconds: 640),
          curve: Curves.easeOutCubic,
          builder: (context, progress, _) => Stack(
            alignment: Alignment.center,
            children: [
              for (final width in [210.0, 314.0])
                Transform.rotate(
                  angle: -.19 * progress,
                  child: Container(
                    width: width,
                    height: width * .39,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .22),
                      ),
                      borderRadius: BorderRadius.all(
                        Radius.elliptical(width / 2, width * .2),
                      ),
                    ),
                  ),
                ),
              for (final (icon, color, x, y) in const [
                (LucideIcons.users, Color(0xff65ebbc), -.85, .22),
                (LucideIcons.calendarDays, Color(0xffffc075), -.45, -.65),
                (
                  LucideIcons.chartNoAxesColumnIncreasing,
                  Color(0xff73dcff),
                  .44,
                  .6,
                ),
                (LucideIcons.shoppingCart, Color(0xffffa88b), .85, -.34),
                (LucideIcons.listChecks, Color(0xfff8a1ed), -.32, .75),
                (LucideIcons.zap, Color(0xffdfc1ff), .28, -.8),
              ])
                Align(
                  alignment: Alignment(x * progress, y * progress),
                  child: Transform.scale(
                    scale: progress,
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color(0xff302364),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: color.withValues(alpha: .5)),
                      ),
                      child: Icon(icon, size: 19, color: color),
                    ),
                  ),
                ),
              Transform.scale(
                scale: .75 + .25 * progress,
                child: const SuiteMark(size: 64),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
