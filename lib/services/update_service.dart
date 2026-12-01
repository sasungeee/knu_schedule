import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

class UpdateProgress {
  const UpdateProgress(this.status, {this.progress, this.isError = false});
  static const idle = UpdateProgress('');

  final String status;
  final double? progress;
  final bool isError;
  bool get isActive => status.isNotEmpty && !isError;
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.url,
    required this.notes,
    required this.size,
    this.digest,
    this.checksumUrl,
  });

  final String version;
  final Uri url;
  final String notes;
  final int? size;
  final String? digest;
  final Uri? checksumUrl;
}

final updateService = UpdateService();

class UpdateService {
  static const _repo = 'sasungeee/knu_schedule';
  static const _channel = MethodChannel('ua.knu.knu_schedule/updates');
  static final _checksumPattern = RegExp(
    r'^[a-f0-9]{64}$',
    caseSensitive: false,
  );
  static const _abis = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];

  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
      headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'KNUSchedule-Updater',
      },
    ),
  );

  final _progress = StreamController<UpdateProgress>.broadcast();
  Stream<UpdateProgress> get progressStream => _progress.stream;
  UpdateProgress current = UpdateProgress.idle;

  void _emit(UpdateProgress value) {
    current = value;
    _progress.add(value);
  }

  void dismissError() => _emit(UpdateProgress.idle);

  static int compareVersions(String left, String right) =>
      _version(left).compareTo(_version(right));

  static Version _version(String text) {
    final value = text
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first;
    // Build metadata is not part of release precedence.
    return Version.parse(value);
  }

  Uri? _releaseUrl(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        !uri.path.startsWith('/$_repo/releases/download/')) {
      return null;
    }
    return uri;
  }

  Future<AppUpdate?> checkForUpdate() async {
    if (current.isActive) return null;
    _emit(const UpdateProgress('Перевірка оновлень…'));
    try {
      final installed = await PackageInfo.fromPlatform();
      final response = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$_repo/releases/latest',
      );
      final release = response.data;
      final tag = release?['tag_name'];
      if (tag is! String) {
        throw const UpdateException('У релізу GitHub немає версії');
      }
      if (compareVersions(tag, installed.version) <= 0) return null;

      final assets = (release?['assets'] as List<dynamic>? ?? const [])
          .whereType<Map>();
      final deviceAbis =
          await _channel.invokeListMethod<String>('supportedAbis') ?? const [];
      int priority(String name) {
        final abi = _abis.where(name.contains).firstOrNull;
        if (abi == null) return 0;
        final index = deviceAbis.indexOf(abi);
        return index < 0 ? _abis.length + 1 : index + 1;
      }

      final apks =
          assets.where((asset) {
            final name = asset['name']?.toString().toLowerCase() ?? '';
            return name.endsWith('.apk') &&
                priority(name) <= _abis.length &&
                _releaseUrl(asset['browser_download_url']) != null;
          }).toList()..sort(
            (left, right) => priority(left['name'].toString().toLowerCase())
                .compareTo(priority(right['name'].toString().toLowerCase())),
          );
      if (apks.isEmpty) {
        throw UpdateException('У релізі $tag немає сумісного APK');
      }

      final apk = apks.first;
      final name = apk['name'];
      final digest = (apk['digest'] as String?)?.replaceFirst('sha256:', '');
      final sidecar = assets
          .where((asset) => asset['name'] == '$name.sha256')
          .firstOrNull;
      return AppUpdate(
        version: _version(tag).toString(),
        url: _releaseUrl(apk['browser_download_url'])!,
        notes: release?['body'] as String? ?? '',
        size: apk['size'] as int?,
        digest: digest != null && _checksumPattern.hasMatch(digest)
            ? digest
            : null,
        checksumUrl: _releaseUrl(sidecar?['browser_download_url']),
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      throw UpdateException(switch (status) {
        403 || 429 => 'GitHub обмежив запити. Спробуйте пізніше',
        404 => 'GitHub не знайшов опублікованого релізу',
        null => 'Не вдалося з’єднатися з GitHub',
        _ => 'GitHub повернув HTTP $status',
      });
    } on FormatException {
      throw const UpdateException('Некоректна версія в GitHub Releases');
    } finally {
      _emit(UpdateProgress.idle);
    }
  }

  Future<void> downloadAndInstall(AppUpdate update) async {
    if (current.isActive) return;
    _emit(const UpdateProgress('Завантаження APK…'));
    File? file;
    var launched = false;
    try {
      final dir = await getTemporaryDirectory();
      file = File('${dir.path}/knu_schedule_${update.version}.apk');
      await _dio.download(
        update.url.toString(),
        file.path,
        onReceiveProgress: (received, total) {
          final size = total > 0 ? total : update.size;
          _emit(
            UpdateProgress(
              'Завантаження APK…',
              progress: size != null && size > 0
                  ? (received / size).clamp(0.0, 1.0)
                  : null,
            ),
          );
        },
      );
      final bytes = await file.length();
      if (bytes == 0 || (update.size != null && bytes != update.size)) {
        throw const UpdateException('APK завантажився не повністю');
      }

      _emit(const UpdateProgress('Перевірка APK…'));
      final expected = update.digest ?? await _readChecksum(update.checksumUrl);
      if (expected != null) {
        final actual = await sha256.bind(file.openRead()).single;
        if (actual.toString() != expected.toLowerCase()) {
          throw const UpdateException('Контрольна сума APK не збігається');
        }
      }
      final issue = await _channel.invokeMethod<String>('checkApk', file.path);
      if (issue != null) throw UpdateException(issue);

      _emit(const UpdateProgress('Відкриття інсталятора…'));
      if (await _channel.invokeMethod<bool>('allowInstall') != true) {
        throw const UpdateException(
          'Дозвольте встановлення APK і повторіть оновлення',
        );
      }
      final result = await OpenFilex.open(
        file.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw const UpdateException('Не вдалося відкрити інсталятор Android');
      }
      launched = true;
      _emit(UpdateProgress.idle);
    } on UpdateException catch (error) {
      _emit(UpdateProgress(error.message, isError: true));
    } on Exception {
      _emit(
        const UpdateProgress('Не вдалося завантажити оновлення', isError: true),
      );
    } finally {
      if (!launched && file != null) {
        try {
          if (await file.exists()) await file.delete();
        } on FileSystemException {
          // The temporary directory is managed by Android.
        }
      }
    }
  }

  Future<String?> _readChecksum(Uri? url) async {
    if (url == null) return null;
    final response = await _dio.get<String>(
      url.toString(),
      options: Options(responseType: ResponseType.plain),
    );
    final value = response.data?.trim().split(RegExp(r'\s+')).firstOrNull;
    if (value == null || !_checksumPattern.hasMatch(value)) {
      throw const UpdateException('Некоректна контрольна сума APK у релізі');
    }
    return value;
  }
}
