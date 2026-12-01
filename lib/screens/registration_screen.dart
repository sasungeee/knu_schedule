import 'package:flutter/material.dart';

import '../models/cabinet.dart';
import '../services/knu_api.dart';

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({super.key, required this.api});

  final KnuApi api;

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  int? _code;
  bool _sending = false;
  RegistrationResult? _result;

  Future<void> _submit(int code) async {
    setState(() {
      _sending = true;
      _result = null;
    });
    RegistrationResult result;
    try {
      result = await widget.api.registerForLesson(code);
    } on KnuApiException catch (error) {
      result = (status: CabinetStatus.error, message: error.message);
    } on Exception {
      result = (
        status: CabinetStatus.warning,
        message: 'Не вдалося отримати відповідь від КНУ. Перевірте з’єднання.',
      );
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _code = null;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = _code;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Реєстрація на заняття')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Введіть код, який повідомив викладач',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Column(
                  children: [
                    for (final start in [1, 4, 7])
                      Row(
                        children: [
                          for (var digit = start; digit < start + 3; digit++)
                            Expanded(child: _digitButton(digit)),
                        ],
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: code == null || _sending
                            ? null
                            : () => _submit(code),
                        child: const Text('Зареєструватися'),
                      ),
                    ),
                    if (_sending) const LinearProgressIndicator(),
                    if (result != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Card(
                          color: switch (result.status) {
                            CabinetStatus.error =>
                              theme.colorScheme.errorContainer,
                            CabinetStatus.warning =>
                              theme.colorScheme.tertiaryContainer,
                            CabinetStatus.success =>
                              theme.colorScheme.primaryContainer,
                            CabinetStatus.info =>
                              theme.colorScheme.secondaryContainer,
                          },
                          child: ListTile(
                            leading: Icon(
                              result.status == CabinetStatus.success
                                  ? Icons.check_circle_outline
                                  : Icons.info_outline,
                            ),
                            title: Text(result.message),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _digitButton(int digit) {
    final selected = _code == digit;
    void choose() => setState(() {
      _code = digit;
      _result = null;
    });
    final child = Text('$digit', style: const TextStyle(fontSize: 24));
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Semantics(
        selected: selected,
        child: selected
            ? FilledButton(onPressed: _sending ? null : choose, child: child)
            : FilledButton.tonal(
                onPressed: _sending ? null : choose,
                child: child,
              ),
      ),
    );
  }
}
