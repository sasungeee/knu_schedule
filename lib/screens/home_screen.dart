import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/knu_api.dart';
import '../services/storage.dart';
import '../services/update_service.dart' show updateService;
import '../services/widget_service.dart';
import 'login_screen.dart';
import 'picker_screen.dart';
import 'schedule_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _widgetChannel = MethodChannel('ua.knu.knu_schedule/widget');

  final _storage = AppStorage();
  final _api = KnuApi();
  List<Group> _pinned = [];
  int? _primaryId;
  bool _loading = true;
  bool _authenticated = false;
  bool _checkingAuth = true;
  bool _pendingWidgetSetup = false;
  bool _openingWidgetSetup = false;

  @override
  void initState() {
    super.initState();
    _widgetChannel.setMethodCallHandler(_handleWidgetChannelCall);
    _bootstrap();
    _consumeWidgetSetupRequest();
  }

  Future<dynamic> _handleWidgetChannelCall(MethodCall call) async {
    if (call.method == 'openWidgetSetup') {
      try {
        await _widgetChannel.invokeMethod<bool>('consumeWidgetSetupRequest');
      } catch (_) {}
      _pendingWidgetSetup = true;
      await _tryOpenWidgetSetup();
    }
    return null;
  }

  Future<void> _consumeWidgetSetupRequest() async {
    try {
      final requested = await _widgetChannel.invokeMethod<bool>(
            'consumeWidgetSetupRequest',
          ) ??
          false;
      if (requested) {
        _pendingWidgetSetup = true;
        await _tryOpenWidgetSetup();
      }
    } catch (e) {
      debugPrint('Could not read widget launch action: $e');
    }
  }

  Future<void> _tryOpenWidgetSetup() async {
    if (!_pendingWidgetSetup ||
        !_authenticated ||
        _loading ||
        _openingWidgetSetup ||
        !mounted) {
      return;
    }

    _pendingWidgetSetup = false;
    _openingWidgetSetup = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openWidgetSetupFlow();
    });
  }

  Future<void> _openWidgetSetupFlow() async {
    try {
      if (mounted) await _configureWidget();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не вдалося налаштувати віджет: $e')),
        );
      }
    } finally {
      _openingWidgetSetup = false;
      if (mounted && _pendingWidgetSetup) {
        await _tryOpenWidgetSetup();
      }
    }
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    setState(() {
      _checkingAuth = true;
      _loading = true;
    });

    final creds = await _storage.loadCredentials();
    if (creds != null) {
      try {
        _api.setCredentials(creds.username, creds.password);
        await _api.login(creds.username, creds.password);
        if (!mounted) return;
        setState(() {
          _authenticated = true;
          _checkingAuth = false;
        });
        await _reload();
        // Тиха перевірка оновлень + оновлення віджета
        _checkUpdate(silent: true);
        WidgetService.updateWidgetData();
        await _tryOpenWidgetSetup();
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _authenticated = false;
          _checkingAuth = false;
          _loading = false;
        });
        return;
      }
    }

    if (!mounted) return;
    setState(() {
      _authenticated = false;
      _checkingAuth = false;
      _loading = false;
    });
  }

  Future<void> _reload() async {
    final pinned = await _storage.loadPinned();
    final primary = await _storage.loadPrimaryId();
    if (!mounted) return;
    setState(() {
      _pinned = pinned;
      _primaryId = primary;
      _loading = false;
    });
  }

  Future<void> _onLoginSuccess() async {
    setState(() {
      _authenticated = true;
      _loading = true;
    });
    await _reload();
    _checkUpdate(silent: true);
    WidgetService.updateWidgetData();
    await _tryOpenWidgetSetup();
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Вийти?'),
        content: const Text(
          'Сесію буде завершено. Збережені групи залишаться, '
          'але для перегляду розкладу потрібен повторний вхід.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Скасувати'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Вийти'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _api.logout();
    await _storage.clearCredentials();
    if (!mounted) return;
    setState(() {
      _authenticated = false;
    });
  }

  Future<void> _openPicker() async {
    try {
      final added = await Navigator.of(context).push<Group>(
        MaterialPageRoute(builder: (_) => PickerScreen(api: _api)),
      );
      if (added != null) {
        await _storage.pin(added);
        await _reload();
      }
    } on KnuAuthException {
      if (!mounted) return;
      setState(() => _authenticated = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сесія закінчилась. Увійдіть знову.')),
      );
    }
  }

  Future<void> _openSchedule(Group group) async {
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ScheduleScreen(group: group, api: _api),
        ),
      );
    } on KnuAuthException {
      if (!mounted) return;
      setState(() => _authenticated = false);
    }
  }

  Future<void> _setPrimary(Group g) async {
    await _storage.setPrimary(g.id);
    await _reload();
  }

  Future<void> _unpin(Group g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Відкріпити?'),
        content: Text('Група ${g.name} буде прибрана з обраних.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Скасувати'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Відкріпити'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _storage.unpin(g.id);
      await _reload();
    }
  }

  Future<void> _configureWidget() async {
    if (_pinned.isEmpty) {
      await _pickGroupForWidget();
      return;
    }

    final current = await WidgetService.getWidgetGroup();
    if (!mounted) return;

    final selected = await showModalBottomSheet<Group>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  'Група для віджета',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              ..._pinned.map((g) {
                final isSelected = current?.id == g.id;
                return ListTile(
                  leading: Icon(
                    isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: isSelected ? Theme.of(ctx).colorScheme.primary : null,
                  ),
                  title: Text(g.name),
                  subtitle: Text('${g.facultyName} · ${g.course} курс'),
                  onTap: () => Navigator.pop(ctx, g),
                );
              }),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (selected != null) {
      await WidgetService.setWidgetGroup(selected);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Віджет: ${selected.name}')),
      );
    }
  }

  Future<void> _pickGroupForWidget() async {
    try {
      final selected = await Navigator.of(context).push<Group>(
        MaterialPageRoute(builder: (_) => PickerScreen(api: _api)),
      );
      if (selected == null) return;

      await _storage.pin(selected);
      await _reload();
      await WidgetService.setWidgetGroup(selected);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Віджет налаштовано: ${selected.name}')),
      );
    } on KnuAuthException {
      if (!mounted) return;
      setState(() => _authenticated = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сесія закінчилась. Увійдіть знову.')),
      );
    }
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    late final ({String version, String tag, String apkUrl, String? sha256Url, String body})? info;
    try {
      info = await updateService.checkForUpdate();
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не вдалося перевірити оновлення: $e')),
        );
      }
      return;
    }
    if (!mounted) return;

    if (info == null) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('У вас остання версія')),
        );
      }
      return;
    }

    // Створюємо non-null локальну змінну: Dart не переносить promotion
    // nullable-змінної через callback builder-а діалогу.
    final updateInfo = info!;

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Доступна нова версія'),
        content: Text(
          'Версія ${updateInfo.version} вже доступна.\n\n'
          '${updateInfo.body.trim().isEmpty ? "Оновлення містить виправлення та покращення." : updateInfo.body}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Пізніше'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Оновити'),
          ),
        ],
      ),
    );

    if (go == true) {
      await updateService.downloadAndInstall(
        updateInfo.apkUrl,
        updateInfo.version,
        sha256Url: updateInfo.sha256Url,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingAuth) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!_authenticated) {
      return LoginScreen(
        api: _api,
        storage: _storage,
        onSuccess: _onLoginSuccess,
      );
    }

    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Розклад КНУ'),
        actions: [
          IconButton(
            tooltip: 'Додати групу',
            onPressed: _openPicker,
            icon: const Icon(Icons.add),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'logout') _logout();
              if (v == 'widget') _configureWidget();
              if (v == 'update') _checkUpdate();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'widget',
                child: Text('Група для віджета'),
              ),
              PopupMenuItem(
                value: 'update',
                child: Text('Перевірити оновлення'),
              ),
              PopupMenuItem(
                value: 'logout',
                child: Text('Вийти з акаунту'),
              ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _pinned.isEmpty
              ? _EmptyState(onAdd: _openPicker)
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                    itemCount: _pinned.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            'Обрані групи',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        );
                      }
                      final g = _pinned[i - 1];
                      final isPrimary = g.id == _primaryId;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          leading: CircleAvatar(
                            backgroundColor: isPrimary
                                ? theme.colorScheme.primary
                                : theme.colorScheme.surfaceContainerHighest,
                            foregroundColor: isPrimary
                                ? theme.colorScheme.onPrimary
                                : theme.colorScheme.onSurface,
                            child: Text(
                              g.name.length >= 2
                                  ? g.name.substring(0, 2)
                                  : g.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          title: Text(
                            g.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${g.facultyName}\n${g.course} курс',
                          ),
                          isThreeLine: true,
                          trailing: PopupMenuButton<String>(
                            onSelected: (v) {
                              if (v == 'primary') _setPrimary(g);
                              if (v == 'unpin') _unpin(g);
                            },
                            itemBuilder: (_) => [
                              if (!isPrimary)
                                const PopupMenuItem(
                                  value: 'primary',
                                  child: Text('Зробити основною'),
                                ),
                              const PopupMenuItem(
                                value: 'unpin',
                                child: Text('Відкріпити'),
                              ),
                            ],
                          ),
                          onTap: () => _openSchedule(g),
                        ),
                      );
                    },
                  ),
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openPicker,
        icon: const Icon(Icons.group_add),
        label: const Text('Додати групу'),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptyState({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_month_outlined,
              size: 72,
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 16),
            Text(
              'Немає закріплених груп',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Додай свою групу один раз — і розклад відкриватиметься без вибору факультету та курсу.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Обрати групу'),
            ),
          ],
        ),
      ),
    );
  }
}
