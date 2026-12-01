import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:knu_schedule/models/models.dart';
import 'package:knu_schedule/services/widget_service.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('home_widget');

  test('Each Android widget instance resolves its own saved group', () async {
    const first = Group(
      id: 1,
      name: 'Група А',
      facultyId: 1,
      facultyName: 'Факультет',
      course: 1,
    );
    const second = Group(
      id: 2,
      name: 'Група Б',
      facultyId: 1,
      facultyName: 'Факультет',
      course: 1,
    );
    final settings = {
      'widget_group_101': jsonEncode(first.toJson()),
      'widget_group_102': jsonEncode(second.toJson()),
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getWidgetData');
      return settings[call.arguments['id']];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    expect(await WidgetService.groupFor(101), first);
    expect(await WidgetService.groupFor(102), second);
    expect(await WidgetService.groupFor(103), isNull);
  });
}
