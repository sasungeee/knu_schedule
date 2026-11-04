import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../models/models.dart';
import 'knu_api.dart';
import 'storage.dart';

/// Імена ключів, які читає Android-віджет.
class WidgetKeys {
  static const title = 'title';
  static const subtitle = 'subtitle';
  static const error = 'error';
  static const updatedAt = 'updated_at';
  static const groupId = 'widget_group_id';
  static const groupName = 'widget_group_name';

  static const currentSubject = 'current_subject';
  static const currentTime = 'current_time';
  static const currentMeta = 'current_meta';
  static const nextSubject = 'next_subject';
  static const nextTime = 'next_time';
  static const nextMeta = 'next_meta';
}

const _widgetSmallName = 'KnuScheduleSmallWidget';
const _widgetLargeName = 'KnuScheduleLargeWidget';
const _midnightTask = 'knu_widget_midnight_update';
const _lessonTransitionTask = 'knu_widget_lesson_transition';
const _scheduleCacheKey = 'knu_widget_schedule_cache';

/// Топ-рівневий callback для Workmanager.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      if (task == _midnightTask || task == Workmanager.iOSBackgroundTask) {
        // Опівночі потрібен свіжий розклад на новий день.
        await WidgetService.updateWidgetData(force: true);
      } else if (task == _lessonTransitionTask) {
        // На початку/кінці пари достатньо перерахувати стан із кешу.
        await WidgetService.updateWidgetData();
      }
      return true;
    } catch (e, st) {
      debugPrint('Workmanager error: $e\n$st');
      await WidgetService._setError('Помилка фонового оновлення');
      return false;
    }
  });
}

class WidgetService {
  static final _storage = AppStorage();

  /// Ініціалізація фонової задачі та синхронізація віджета.
  static Future<void> init() async {
    try {
      await HomeWidget.setAppGroupId('group.ua.knu.knu_schedule');
    } catch (_) {}

    await Workmanager().initialize(callbackDispatcher, isInDebugMode: kDebugMode);
    await _scheduleMidnightUpdate();

    // Під час запуску програми завжди отримуємо актуальний розклад.
    await updateWidgetData(force: true);
  }

  static Future<void> _scheduleMidnightUpdate() async {
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    await Workmanager().registerPeriodicTask(
      _midnightTask,
      _midnightTask,
      frequency: const Duration(hours: 24),
      initialDelay: nextMidnight.difference(now),
      constraints: Constraints(networkType: NetworkType.connected),
      backoffPolicy: BackoffPolicy.linear,
      backoffPolicyDelay: const Duration(minutes: 15),
    );
  }

  /// Зберегти вибрану групу для віджета.
  static Future<void> setWidgetGroup(Group group) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(WidgetKeys.groupId, group.id);
    await prefs.setString(WidgetKeys.groupName, group.displayLabel);
    await HomeWidget.saveWidgetData<int>(WidgetKeys.groupId, group.id);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.groupName, group.name);
    await updateWidgetData(force: true);
  }

  static Future<Group?> getWidgetGroup() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(WidgetKeys.groupId);
    if (id == null) return null;

    final pinned = await _storage.loadPinned();
    try {
      return pinned.firstWhere((g) => g.id == id);
    } catch (_) {
      // Якщо групу відкріпили — беремо основну, а потім першу доступну.
      final primaryId = await _storage.loadPrimaryId();
      if (primaryId != null) {
        try {
          return pinned.firstWhere((g) => g.id == primaryId);
        } catch (_) {}
      }
      return pinned.isNotEmpty ? pinned.first : null;
    }
  }

  /// Оновлює віджет. Без force використовує кеш, щоб зміна пари
  /// відображалася навіть без інтернету.
  static Future<void> updateWidgetData({bool force = false}) async {
    try {
      final group = await getWidgetGroup();
      if (group == null) {
        await _clearScheduleCache();
        await _setContent(
          title: 'Розклад КНУ',
          subtitle: _todayLabel(),
          currentSubject: 'Групу не вибрано',
          currentTime: '',
          currentMeta: 'Натисніть, щоб обрати групу',
          nextSubject: '',
          nextTime: '',
          nextMeta: '',
          error: null,
        );
        return;
      }

      final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final cached = await _loadScheduleCache();
      final cacheIsCurrent = cached != null &&
          cached.groupId == group.id &&
          cached.date == todayKey;

      if (!force && cacheIsCurrent) {
        await _publishLessons(group, cached.lessons);
        return;
      }

      final creds = await _storage.loadCredentials();
      if (creds == null && cacheIsCurrent) {
        await _publishLessons(group, cached.lessons);
        return;
      }
      if (creds == null) {
        await _setContent(
          title: group.name,
          subtitle: _todayLabel(),
          currentSubject: 'Потрібен вхід',
          currentTime: '',
          currentMeta: 'Відкрийте програму та увійдіть в акаунт',
          nextSubject: '',
          nextTime: '',
          nextMeta: '',
          error: 'Потрібен вхід в акаунт',
        );
        return;
      }

      final api = KnuApi();
      try {
        api.setCredentials(creds.username, creds.password);
        await api.login(creds.username, creds.password);
        final result = await api.getSchedule(group);
        final today = DateFormat('dd.MM.yyyy').format(DateTime.now());
        final lessons = result
            .lessonsForDate(today)
            .map(_WidgetLesson.fromLesson)
            .toList()
          ..sort(_compareLessons);

        await _saveScheduleCache(group.id, todayKey, lessons);
        await _publishLessons(group, lessons);
      } finally {
        api.dispose();
      }
    } catch (e) {
      debugPrint('Widget update failed: $e');
      // Не прибираємо чинний розклад через тимчасову помилку мережі.
      try {
        final group = await getWidgetGroup();
        final cached = await _loadScheduleCache();
        final todayKey = DateFormat('yyyy-MM-dd').format(DateTime.now());
        if (group != null &&
            cached != null &&
            cached.groupId == group.id &&
            cached.date == todayKey) {
          await _publishLessons(group, cached.lessons);
          return;
        }
      } catch (cacheError) {
        debugPrint('Widget cache fallback failed: $cacheError');
      }
      await _setError(_friendlyError(e));
    }
  }

  static Future<void> _publishLessons(
    Group group,
    List<_WidgetLesson> lessons,
  ) async {
    final now = DateTime.now();
    final sorted = [...lessons]..sort(_compareLessons);

    final currentLessons = sorted.where((lesson) {
      final start = _timeOnDate(lesson.start, now);
      final end = _timeOnDate(lesson.end, now);
      return start != null &&
          end != null &&
          !now.isBefore(start) &&
          now.isBefore(end);
    }).toList();
    final current = currentLessons.isEmpty ? null : currentLessons.first;

    final upcoming = sorted.where((lesson) {
      final start = _timeOnDate(lesson.start, now);
      return start != null && start.isAfter(now);
    }).toList();
    final next = upcoming.isEmpty ? null : upcoming.first;

    String currentSubject;
    String currentTime = '';
    String currentMeta = '';

    if (current != null) {
      currentSubject = current.subject;
      currentTime = '${current.start}–${current.end}';
      currentMeta = current.meta;
    } else if (next != null) {
      final firstStart = _timeOnDate(sorted.first.start, now);
      currentSubject = firstStart != null && now.isBefore(firstStart)
          ? 'Заняття ще не почалися'
          : 'Зараз перерва';
    } else if (sorted.isEmpty) {
      currentSubject = 'Сьогодні пар немає';
    } else {
      currentSubject = 'На сьогодні все';
    }

    await _setContent(
      title: group.name,
      subtitle: _todayLabel(),
      currentSubject: currentSubject,
      currentTime: currentTime,
      currentMeta: currentMeta,
      nextSubject: next?.subject ?? 'Наступної пари немає',
      nextTime: next == null ? '' : '${next.start}–${next.end}',
      nextMeta: next?.meta ?? '',
      error: null,
    );

    await _scheduleNextTransition(sorted, now);
  }

  static int _compareLessons(_WidgetLesson a, _WidgetLesson b) {
    final aTime = _minutesFromTime(a.start) ?? 24 * 60;
    final bTime = _minutesFromTime(b.start) ?? 24 * 60;
    return aTime.compareTo(bTime);
  }

  static int? _minutesFromTime(String value) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(value.trim());
    if (match == null) return null;
    final hour = int.tryParse(match.group(1)!);
    final minute = int.tryParse(match.group(2)!);
    if (hour == null || minute == null || hour > 23 || minute > 59) {
      return null;
    }
    return hour * 60 + minute;
  }

  static DateTime? _timeOnDate(String value, DateTime date) {
    final minutes = _minutesFromTime(value);
    if (minutes == null) return null;
    return DateTime(date.year, date.month, date.day, minutes ~/ 60, minutes % 60);
  }

  /// Workmanager планує окреме оновлення на найближчу зміну стану:
  /// початок наступної пари або завершення поточної.
  static Future<void> _scheduleNextTransition(
    List<_WidgetLesson> lessons,
    DateTime now,
  ) async {
    final transitions = <DateTime>[];
    for (final lesson in lessons) {
      final start = _timeOnDate(lesson.start, now);
      final end = _timeOnDate(lesson.end, now);
      if (start != null && start.isAfter(now)) transitions.add(start);
      if (end != null && end.isAfter(now)) transitions.add(end);
    }

    if (transitions.isEmpty) return;
    transitions.sort();
    final next = transitions.first;
    final delay = next.difference(now);

    await Workmanager().registerOneOffTask(
      'knu_widget_transition_${next.millisecondsSinceEpoch}',
      _lessonTransitionTask,
      initialDelay: delay.isNegative ? Duration.zero : delay,
    );
  }

  static Future<void> _saveScheduleCache(
    int groupId,
    String date,
    List<_WidgetLesson> lessons,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _scheduleCacheKey,
      jsonEncode({
        'groupId': groupId,
        'date': date,
        'lessons': lessons.map((lesson) => lesson.toJson()).toList(),
      }),
    );
  }

  static Future<_WidgetScheduleCache?> _loadScheduleCache() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_scheduleCacheKey);
    if (raw == null || raw.isEmpty) return null;

    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final lessons = (json['lessons'] as List<dynamic>)
          .map((item) => _WidgetLesson.fromJson(item as Map<String, dynamic>))
          .toList();
      return _WidgetScheduleCache(
        groupId: json['groupId'] as int,
        date: json['date'] as String,
        lessons: lessons,
      );
    } catch (e) {
      debugPrint('Widget schedule cache is invalid: $e');
      return null;
    }
  }

  static Future<void> _clearScheduleCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_scheduleCacheKey);
  }

  static String _todayLabel() {
    final now = DateTime.now();
    const days = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Нд'];
    return '${days[now.weekday - 1]}, ${DateFormat('dd.MM.yyyy').format(now)}';
  }

  static String _friendlyError(Object e) {
    final s = e.toString().toLowerCase();
    if (s.contains('socket') ||
        s.contains('network') ||
        s.contains('connection')) {
      return 'Немає інтернету';
    }
    if (s.contains('auth') || s.contains('логін') || s.contains('password')) {
      return 'Помилка авторизації';
    }
    return 'Не вдалося оновити';
  }

  static Future<void> _setError(String message) async {
    final group = await getWidgetGroup();
    await _setContent(
      title: group?.name ?? 'Розклад КНУ',
      subtitle: _todayLabel(),
      currentSubject: message,
      currentTime: '',
      currentMeta: '',
      nextSubject: '',
      nextTime: '',
      nextMeta: '',
      error: message,
    );
  }

  static Future<void> _setContent({
    required String title,
    required String subtitle,
    required String currentSubject,
    required String currentTime,
    required String currentMeta,
    required String nextSubject,
    required String nextTime,
    required String nextMeta,
    required String? error,
  }) async {
    final now = DateFormat('HH:mm').format(DateTime.now());
    await HomeWidget.saveWidgetData<String>(WidgetKeys.title, title);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.subtitle, subtitle);
    await HomeWidget.saveWidgetData<String>(
      WidgetKeys.currentSubject,
      currentSubject,
    );
    await HomeWidget.saveWidgetData<String>(WidgetKeys.currentTime, currentTime);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.currentMeta, currentMeta);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.nextSubject, nextSubject);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.nextTime, nextTime);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.nextMeta, nextMeta);
    await HomeWidget.saveWidgetData<String>(WidgetKeys.error, error ?? '');
    await HomeWidget.saveWidgetData<String>(WidgetKeys.updatedAt, now);

    await HomeWidget.updateWidget(
      name: _widgetSmallName,
      androidName: _widgetSmallName,
    );
    await HomeWidget.updateWidget(
      name: _widgetLargeName,
      androidName: _widgetLargeName,
    );
  }
}

class _WidgetLesson {
  final String start;
  final String end;
  final String subject;
  final String classroom;
  final String type;
  final String teacher;

  const _WidgetLesson({
    required this.start,
    required this.end,
    required this.subject,
    required this.classroom,
    required this.type,
    required this.teacher,
  });

  factory _WidgetLesson.fromLesson(Lesson lesson) => _WidgetLesson(
        start: lesson.timeStart,
        end: lesson.timeEnd,
        subject: '${lesson.pairNumber}. ${lesson.subjectShort}',
        classroom: lesson.classroom,
        type: lesson.typeLabel,
        teacher: lesson.teacher,
      );

  factory _WidgetLesson.fromJson(Map<String, dynamic> json) => _WidgetLesson(
        start: json['start'] as String? ?? '',
        end: json['end'] as String? ?? '',
        subject: json['subject'] as String? ?? '',
        classroom: json['classroom'] as String? ?? '',
        type: json['type'] as String? ?? '',
        teacher: json['teacher'] as String? ?? '',
      );

  Map<String, String> toJson() => {
        'start': start,
        'end': end,
        'subject': subject,
        'classroom': classroom,
        'type': type,
        'teacher': teacher,
      };

  String get meta => [
        if (classroom.trim().isNotEmpty) classroom.trim(),
        if (type.trim().isNotEmpty) type.trim(),
        if (teacher.trim().isNotEmpty) teacher.trim(),
      ].join(' · ');
}

class _WidgetScheduleCache {
  final int groupId;
  final String date;
  final List<_WidgetLesson> lessons;

  const _WidgetScheduleCache({
    required this.groupId,
    required this.date,
    required this.lessons,
  });
}
