import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:knu_schedule/models/models.dart';
import 'package:knu_schedule/services/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

const first = Group(
  id: 1,
  name: 'П-1',
  facultyId: 1,
  facultyName: 'Факультет',
  course: 1,
);
const second = Group(
  id: 2,
  name: 'П-2',
  facultyId: 1,
  facultyName: 'Факультет',
  course: 2,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'Migrates remembered credentials out of plaintext preferences',
    () async {
      SharedPreferences.setMockInitialValues({
        'auth_username': 'test-user',
        'auth_password': 'test-password',
        'auth_remember': true,
      });
      final storage = AppStorage();
      final credentials = await storage.restoreCredentials();
      final prefs = await SharedPreferences.getInstance();

      expect(credentials, (username: 'test-user', password: 'test-password'));
      expect(await storage.loadCredentials(), credentials);
      expect(prefs.getKeys().where((key) => key.startsWith('auth_')), isEmpty);

      await storage.clearCredentials();
      expect(await storage.loadCredentials(), isNull);
    },
  );

  test(
    'Preserves the legacy pins and saves changes with a valid primary group',
    () async {
      SharedPreferences.setMockInitialValues({
        'pinned_groups': [
          jsonEncode(first.toJson()),
          jsonEncode(second.toJson()),
        ],
        'primary_group_id': second.id,
      });
      final storage = AppStorage();
      final settings = await storage.loadGroups();
      expect(settings.groups, [first, second]);
      expect(settings.primaryId, second.id);

      await storage.saveGroups(settings.unpin(second.id));
      final updated = await storage.loadGroups();
      expect(updated.groups, [first]);
      expect(updated.primaryId, first.id);

      await storage.saveGroups(updated.pin(second).withPrimary(second.id));
      expect((await storage.loadGroups()).primaryId, second.id);
    },
  );
}
