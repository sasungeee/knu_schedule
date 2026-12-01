import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

typedef Credentials = ({String username, String password});

class PinnedGroups {
  const PinnedGroups(this.groups, this.primaryId);

  final List<Group> groups;
  final int? primaryId;

  PinnedGroups withPrimary(int id) =>
      groups.any((group) => group.id == id) ? PinnedGroups(groups, id) : this;

  PinnedGroups pin(Group group) => groups.contains(group)
      ? this
      : PinnedGroups([...groups, group], primaryId ?? group.id);

  PinnedGroups unpin(int id) {
    final remaining = groups.where((group) => group.id != id).toList();
    return PinnedGroups(
      remaining,
      primaryId == id ? remaining.firstOrNull?.id : primaryId,
    );
  }
}

class AppStorage {
  static const _groupsKey = 'group_preferences';
  static const _credentialsKey = 'knu_credentials';
  static const _legacyUsername = 'auth_username';
  static const _legacyPassword = 'auth_password';
  static const _legacyRemember = 'auth_remember';

  final _secure = const FlutterSecureStorage();

  Future<PinnedGroups> loadGroups() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_groupsKey);
    final saved = value == null
        ? null
        : jsonDecode(value) as Map<String, dynamic>;
    final legacy = prefs.getStringList('pinned_groups') ?? const [];
    final groups =
        (saved?['groups'] as List<dynamic>? ?? legacy.map(jsonDecode))
            .map((group) => Group.fromJson(group as Map<String, dynamic>))
            .toList();
    final primary =
        (saved?['primaryId'] ?? prefs.getInt('primary_group_id')) as int?;
    return PinnedGroups(
      groups,
      groups.any((group) => group.id == primary)
          ? primary
          : groups.firstOrNull?.id,
    );
  }

  Future<void> saveGroups(PinnedGroups data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _groupsKey,
      jsonEncode({
        'groups': data.groups.map((group) => group.toJson()).toList(),
        'primaryId': data.primaryId,
      }),
    );
  }

  Future<Credentials?> loadCredentials() async {
    final value = await _secure.read(key: _credentialsKey);
    if (value == null) return null;
    final decoded = jsonDecode(value) as Map<String, dynamic>;
    return (
      username: decoded['username'] as String,
      password: decoded['password'] as String,
    );
  }

  Future<Credentials?> restoreCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final legacyUser = prefs.getString(_legacyUsername);
    final legacyPassword = prefs.getString(_legacyPassword);
    final remember = prefs.getBool(_legacyRemember) ?? false;

    // Discard the old plaintext keys even when secure storage is unavailable.
    await _clearLegacyCredentials(prefs);
    final saved = await loadCredentials();
    if (saved != null ||
        !remember ||
        legacyUser == null ||
        legacyUser.isEmpty ||
        legacyPassword == null ||
        legacyPassword.isEmpty) {
      return saved;
    }
    await saveCredentials(
      username: legacyUser,
      password: legacyPassword,
      remember: true,
    );
    return (username: legacyUser, password: legacyPassword);
  }

  Future<void> saveCredentials({
    required String username,
    required String password,
    required bool remember,
  }) async {
    if (!remember) {
      await clearCredentials();
      return;
    }
    await _secure.write(
      key: _credentialsKey,
      value: jsonEncode({'username': username.trim(), 'password': password}),
    );
  }

  Future<void> clearCredentials() async {
    await _clearLegacyCredentials(await SharedPreferences.getInstance());
    await _secure.delete(key: _credentialsKey);
  }

  Future<void> _clearLegacyCredentials(SharedPreferences prefs) async {
    for (final key in [_legacyPassword, _legacyUsername, _legacyRemember]) {
      if (prefs.containsKey(key)) await prefs.remove(key);
    }
  }
}
