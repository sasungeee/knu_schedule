import 'dart:convert';

import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:workmanager/workmanager.dart';

import '../models/models.dart';
import 'knu_api.dart';
import 'storage.dart';

const _refreshTask = 'knu_widget_refresh';
const _authKey = 'knu_widget_auth';
const _providers = ['KnuScheduleSmallWidget', 'KnuScheduleLargeWidget'];

@pragma('vm:entry-point')
void widgetCallbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    if (task != _refreshTask) return true;
    return WidgetService.refresh();
  });
}

class WidgetService {
  static String _groupKey(int widgetId) => 'widget_group_$widgetId';
  static String _scheduleKey(int groupId) => 'widget_schedule_$groupId';
  static String _errorKey(int groupId) => 'widget_error_$groupId';

  static Future<void>? _initialization;
  static Future<void> init() => _initialization ??= _initialize();

  static Future<void> _initialize() async {
    await Workmanager().initialize(widgetCallbackDispatcher);
    for (final oldTask in [
      'knu_widget_midnight_update',
      'knu_widget_lesson_transition',
    ]) {
      await Workmanager().cancelByUniqueName(oldTask);
    }
    await Workmanager().registerPeriodicTask(
      _refreshTask,
      _refreshTask,
      frequency: const Duration(minutes: 15),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  }

  static Future<List<HomeWidgetInfo>> installed() async {
    final widgets = await HomeWidget.getInstalledWidgets();
    return widgets
        .where(
          (widget) => _providers.any(
            (name) => widget.androidClassName?.endsWith('.$name') ?? false,
          ),
        )
        .toList();
  }

  static Future<Group?> groupFor(int widgetId) async {
    final raw = await HomeWidget.getWidgetData<String>(_groupKey(widgetId));
    if (raw == null) return null;
    return Group.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  static Future<void> setGroup(int widgetId, Group group) async {
    await HomeWidget.saveWidgetData(
      _groupKey(widgetId),
      jsonEncode(group.toJson()),
    );
    await redraw();
    await queueRefresh();
  }

  static Future<void> migrateLegacyGroup(PinnedGroups groups) async {
    final prefs = await SharedPreferences.getInstance();
    final legacyId = prefs.getInt('widget_group_id');
    if (legacyId == null) return;
    final group =
        groups.groups.where((group) => group.id == legacyId).firstOrNull ??
        groups.groups
            .where((group) => group.id == groups.primaryId)
            .firstOrNull;
    if (group != null) {
      for (final widget in await installed()) {
        final id = widget.androidWidgetId;
        if (id != null && await groupFor(id) == null) {
          await HomeWidget.saveWidgetData(
            _groupKey(id),
            jsonEncode(group.toJson()),
          );
        }
      }
    }
    await prefs.remove('widget_group_id');
    await prefs.remove('widget_group_name');
    await prefs.remove('knu_widget_schedule_cache');
    await redraw();
  }

  static Future<void> signedIn() async {
    if (await HomeWidget.getWidgetData<String>(_authKey) == null) {
      await HomeWidget.saveWidgetData(
        _authKey,
        DateTime.now().microsecondsSinceEpoch.toString(),
      );
    }
    await queueRefresh();
  }

  static Future<void> signedOut() async {
    await HomeWidget.saveWidgetData<String>(_authKey, null);
    await redraw();
  }

  static Future<void> queueRefresh() async {
    await init();
    await Workmanager().registerOneOffTask(
      '${_refreshTask}_now',
      _refreshTask,
      existingWorkPolicy: ExistingWorkPolicy.replace,
      constraints: Constraints(networkType: NetworkType.connected),
    );
  }

  static Future<void> redraw() async {
    for (final provider in _providers) {
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'ua.knu.knu_schedule.$provider',
      );
    }
  }

  static Future<bool> refresh() async {
    final auth = await HomeWidget.getWidgetData<String>(_authKey);
    if (auth == null) return true;
    final groups = <int, Group>{};
    for (final widget in await installed()) {
      final id = widget.androidWidgetId;
      if (id == null) continue;
      final group = await groupFor(id);
      if (group != null) groups[group.id] = group;
    }
    if (groups.isEmpty) return true;

    final api = KnuApi();
    try {
      final credentials = await AppStorage().loadCredentials();
      if (credentials == null) {
        throw const KnuAuthException(
          'Увімкніть «Запам’ятати мене» для оновлення віджета',
        );
      }
      await api.login(credentials.username, credentials.password);
      tzdata.initializeTimeZones();
      final now = tz.TZDateTime.now(tz.getLocation('Europe/Kyiv'));
      var success = true;
      for (final group in groups.values) {
        try {
          final schedule = await api.getSchedule(
            group,
            from: DateTime(now.year, now.month, now.day),
            through: DateTime(now.year, now.month, now.day + 6),
          );
          if (!await _isAuthorized(auth)) return true;
          await HomeWidget.saveWidgetData(
            _scheduleKey(group.id),
            jsonEncode({
              'auth': auth,
              'updated': schedule.loadedAt.millisecondsSinceEpoch,
              'lessons': [
                for (final day in schedule.days)
                  for (final lesson in day.lessons)
                    {
                      'date': day.date,
                      'start': lesson.timeStart,
                      'end': lesson.timeEnd,
                      'subject': lesson.subjectFull.isEmpty
                          ? lesson.subjectShort
                          : lesson.subjectFull,
                      'meta': [
                        lesson.typeLabel,
                        lesson.classroom,
                        lesson.teacher,
                      ].where((part) => part.isNotEmpty).join(' · '),
                    },
              ],
            }),
          );
          await HomeWidget.saveWidgetData<String>(_errorKey(group.id), null);
        } on Exception catch (error) {
          success = false;
          await _publishError(auth, group, error);
        }
      }
      return success;
    } on Exception catch (error) {
      for (final group in groups.values) {
        await _publishError(auth, group, error);
      }
      return error is KnuAuthException;
    } finally {
      api.dispose();
      await redraw();
    }
  }

  static Future<bool> _isAuthorized(String auth) async =>
      await HomeWidget.getWidgetData<String>(_authKey) == auth;

  static Future<void> _publishError(
    String auth,
    Group group,
    Exception error,
  ) async {
    if (!await _isAuthorized(auth)) return;
    await HomeWidget.saveWidgetData(
      _errorKey(group.id),
      jsonEncode({
        'auth': auth,
        'message': error is KnuAuthException
            ? error.message
            : 'Не вдалося отримати свіжий розклад',
      }),
    );
  }
}
