import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/cabinet.dart';
import '../models/models.dart';
import '../services/knu_api.dart';
import '../services/storage.dart';
import '../services/widget_service.dart';
import 'cabinet_screen.dart';
import 'login_screen.dart';
import 'picker_screen.dart';
import 'registration_screen.dart';
import 'schedule_screen.dart';
import 'update_action.dart';
import 'widget_group_picker.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _Menu { registration, update, logout }

class _HomeScreenState extends State<HomeScreen> {
  static const _widgetChannel = MethodChannel('ua.knu.knu_schedule/widget');

  final _storage = AppStorage();
  final _api = KnuApi();
  PinnedGroups _groups = const PinnedGroups([], null);
  bool _initializing = true;
  bool _authenticated = false;
  bool _savingGroups = false;
  bool _handlingWidgets = false;
  int _tab = 0;
  ({int id, String mode})? _widgetRequest;

  @override
  void initState() {
    super.initState();
    _widgetChannel.setMethodCallHandler((call) async {
      if (call.method == 'widgetRequest') await _readWidgetRequest();
    });
    unawaited(_readWidgetRequest());
    unawaited(_restore());
  }

  @override
  void dispose() {
    _widgetChannel.setMethodCallHandler(null);
    _api.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      final credentials = await _storage.restoreCredentials();
      if (credentials != null && mounted) {
        await _api.login(credentials.username, credentials.password);
        await _onLogin();
      }
    } on Exception {
      // The sign-in screen allows the user to retry or enter different credentials.
    } finally {
      if (mounted) {
        setState(() => _initializing = false);
        _processWidgetRequestAfterFrame();
      }
    }
  }

  Future<void> _onLogin() async {
    final groups = await _storage.loadGroups();
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _authenticated = true;
      _tab = 0;
    });
    unawaited(_refreshWidgets(groups));
    _processWidgetRequestAfterFrame();
  }

  Future<void> _refreshWidgets(PinnedGroups groups) async {
    try {
      if (_widgetRequest?.mode != 'create') {
        await WidgetService.migrateLegacyGroup(groups);
      }
      await WidgetService.signedIn();
    } on Exception {
      if (mounted) _message('Не вдалося запустити оновлення віджетів');
    }
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Вийти з акаунта?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Скасувати'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Вийти'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _initializing = true);
    try {
      await Future.wait([
        _storage.clearCredentials(),
        WidgetService.signedOut(),
        _api.logout(),
      ]);
    } on Exception {
      if (mounted) _message('Не вдалося завершити всі дії під час виходу');
    } finally {
      _api.clearCredentials();
      if (mounted) {
        setState(() {
          _initializing = false;
          _authenticated = false;
        });
      }
    }
  }

  Future<Group?> _pickGroup() => Navigator.of(context)
      .push<Group>(MaterialPageRoute(builder: (_) => PickerScreen(api: _api)));

  Future<void> _addGroup() async {
    final group = await _pickGroup();
    if (group != null && mounted) await _saveGroups(_groups.pin(group));
  }

  Future<void> _saveGroups(PinnedGroups groups) async {
    if (_savingGroups) return;
    setState(() => _savingGroups = true);
    try {
      await _storage.saveGroups(groups);
      if (mounted) setState(() => _groups = groups);
    } on Exception {
      if (mounted) _message('Не вдалося зберегти групи');
    } finally {
      if (mounted) setState(() => _savingGroups = false);
    }
  }

  List<Group> get _sortedGroups => [
    ..._groups.groups.where((group) => group.id == _groups.primaryId),
    ..._groups.groups.where((group) => group.id != _groups.primaryId),
  ];

  Future<void> _readWidgetRequest() async {
    try {
      final request = await _widgetChannel.invokeMapMethod<String, Object>(
        'consumeWidgetRequest',
      );
      if (request == null || !mounted) return;
      _widgetRequest = (
        id: request['id'] as int,
        mode: request['mode'] as String,
      );
      _processWidgetRequestAfterFrame();
    } on MissingPluginException {
      // Widget actions are only available with the Android host.
    }
  }

  void _processWidgetRequestAfterFrame() {
    if (!_authenticated ||
        _initializing ||
        _handlingWidgets ||
        _widgetRequest == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_processWidgetRequest());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _processWidgetRequest() async {
    final request = _widgetRequest;
    if (request == null ||
        _handlingWidgets ||
        !_authenticated ||
        _initializing) {
      return;
    }
    _handlingWidgets = true;
    _widgetRequest = null;
    var saved = false;
    try {
      final group = await WidgetService.groupFor(request.id);
      if (!mounted) return;
      if (request.mode == 'open' && group != null) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        unawaited(_openSchedule(group));
      } else {
        saved = await _configureWidget(request.id, group);
      }
    } on Exception {
      if (mounted) _message('Не вдалося відкрити віджет');
    } finally {
      if (request.mode == 'create' && mounted) {
        await _widgetChannel.invokeMethod<void>('completeWidgetConfiguration', {
          'saved': saved,
        });
      }
      _handlingWidgets = false;
      _processWidgetRequestAfterFrame();
    }
  }

  Future<bool> _configureWidget(int id, Group? current) async {
    final group = await Navigator.of(context).push<Group>(
      MaterialPageRoute(
        builder: (_) => WidgetGroupPicker(
          groups: _sortedGroups,
          current: current,
          pickGroup: _pickGroup,
        ),
      ),
    );
    if (group == null || !mounted) return false;
    await WidgetService.setGroup(id, group);
    return true;
  }

  Future<void> _openSchedule(Group group) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ScheduleScreen(group: group, api: _api),
    ),
  );

  void _openCabinet(CabinetPage page) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CabinetScreen(page: page, api: _api),
      ),
    );
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _onMenu(_Menu action) {
    switch (action) {
      case _Menu.registration:
        Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => RegistrationScreen(api: _api)),
        );
      case _Menu.update:
        unawaited(showUpdateAction(context));
      case _Menu.logout:
        unawaited(_logout());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_authenticated) {
      return LoginScreen(api: _api, storage: _storage, onSuccess: _onLogin);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_tab == 0 ? 'Академічні групи' : 'Кабінет'),
        actions: [
          PopupMenuButton<_Menu>(
            tooltip: 'Акаунт і налаштування',
            icon: const Icon(Icons.account_circle_outlined),
            onSelected: _onMenu,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: _Menu.registration,
                child: Text('Зареєструватися на заняття'),
              ),
              PopupMenuItem(
                value: _Menu.update,
                child: Text('Перевірити оновлення'),
              ),
              PopupMenuItem(
                value: _Menu.logout,
                child: Text('Вийти з акаунта'),
              ),
            ],
          ),
        ],
      ),
      body: _tab == 0 ? _buildGroups() : _buildCabinet(),
      floatingActionButton: _tab == 0 && _groups.groups.isNotEmpty
          ? FloatingActionButton.extended(
              onPressed: _savingGroups ? null : _addGroup,
              icon: const Icon(Icons.group_add_outlined),
              label: const Text('Додати групу'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            label: 'Розклад',
          ),
          NavigationDestination(
            icon: Icon(Icons.school_outlined),
            label: 'Кабінет',
          ),
        ],
      ),
    );
  }

  Widget _buildGroups() {
    final theme = Theme.of(context);
    final groups = _sortedGroups;
    if (groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_month_outlined,
                size: 72,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'Немає закріплених груп',
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _savingGroups ? null : _addGroup,
                icon: const Icon(Icons.add),
                label: const Text('Обрати групу'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            'Обрані групи',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final group in groups)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              leading: CircleAvatar(
                backgroundColor: group.id == _groups.primaryId
                    ? theme.colorScheme.primary
                    : theme.colorScheme.surfaceContainerHighest,
                foregroundColor: group.id == _groups.primaryId
                    ? theme.colorScheme.onPrimary
                    : theme.colorScheme.onSurface,
                child: Text(
                  group.name.characters.take(2).toString(),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              title: Text(
                group.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text('${group.facultyName}\n${group.course} курс'),
              isThreeLine: true,
              onTap: () => _openSchedule(group),
              trailing: PopupMenuButton<bool>(
                tooltip: 'Дії з групою',
                enabled: !_savingGroups,
                onSelected: (makePrimary) => _saveGroups(
                  makePrimary
                      ? _groups.withPrimary(group.id)
                      : _groups.unpin(group.id),
                ),
                itemBuilder: (_) => [
                  if (group.id != _groups.primaryId)
                    const PopupMenuItem(
                      value: true,
                      child: Text('Зробити основною'),
                    ),
                  const PopupMenuItem(value: false, child: Text('Відкріпити')),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCabinet() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Card(
        child: ListTile(
          leading: const Icon(Icons.fact_check_outlined),
          title: Text(CabinetPage.individualPlan.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openCabinet(CabinetPage.individualPlan),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.event_note_outlined),
          title: Text(CabinetPage.examSession.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openCabinet(CabinetPage.examSession),
        ),
      ),
    ],
  );
}
