import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'services/update_service.dart' show updateService, UpdateProgress;
import 'services/widget_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
    ),
  );

  // Віджети + фонове оновлення о 00:00
  await WidgetService.init();

  runApp(const KnuScheduleApp());
}

class KnuScheduleApp extends StatelessWidget {
  const KnuScheduleApp({super.key});

  @override
  Widget build(BuildContext context) {
    final seed = const Color(0xFF1E3A8A);
    return MaterialApp(
      title: 'Розклад КНУ',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(centerTitle: false),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.black.withValues(alpha: 0.06)),
          ),
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(centerTitle: false),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      home: const UpdateProgressOverlay(child: HomeScreen()),
    );
  }
}

/// Тонка смужка прогресу знизу екрану (2–3 px) під час завантаження APK.
class UpdateProgressOverlay extends StatelessWidget {
  final Widget child;
  const UpdateProgressOverlay({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<UpdateProgress>(
      stream: updateService.progressStream,
      initialData: updateService.current,
      builder: (context, snapshot) {
        final p = snapshot.data ?? UpdateProgress.idle;
        return Stack(
          children: [
            child,
            if (p.isActive || p.isError)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p.isError && p.errorMessage != null)
                        Material(
                          color: Colors.red.shade800,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    p.errorMessage!,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 16, color: Colors.white),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  onPressed: updateService.dismissError,
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (p.isActive)
                        LinearProgressIndicator(
                          value: p.progress >= 0 ? p.progress : null,
                          minHeight: 3,
                          backgroundColor: Colors.transparent,
                          color: const Color(0xFF1E3A8A),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
