import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/update_service.dart';

void main() => runApp(const KnuScheduleApp());

class KnuScheduleApp extends StatelessWidget {
  const KnuScheduleApp({super.key});

  ThemeData _theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF1E3A8A),
      brightness: brightness,
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Розклад КНУ',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: const HomeScreen(),
    builder: (_, child) => _UpdateProgressOverlay(child: child!),
  );
}

class _UpdateProgressOverlay extends StatelessWidget {
  const _UpdateProgressOverlay({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => StreamBuilder<UpdateProgress>(
    stream: updateService.progressStream,
    initialData: updateService.current,
    builder: (context, snapshot) {
      final state = snapshot.data ?? UpdateProgress.idle;
      final colors = Theme.of(context).colorScheme;
      return Stack(
        children: [
          child,
          if (state.isActive || state.isError)
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Material(
                  color: state.isError
                      ? colors.errorContainer
                      : colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                  elevation: 4,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 16,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  state.progress == null
                                      ? state.status
                                      : '${state.status} ${(state.progress! * 100).round()}%',
                                  style: TextStyle(
                                    color: state.isError
                                        ? colors.onErrorContainer
                                        : colors.onSurface,
                                  ),
                                ),
                              ),
                              if (state.isError)
                                IconButton(
                                  tooltip: 'Закрити',
                                  onPressed: updateService.dismissError,
                                  icon: const Icon(Icons.close),
                                ),
                            ],
                          ),
                          if (state.isActive) ...[
                            const SizedBox(height: 8),
                            LinearProgressIndicator(value: state.progress),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
