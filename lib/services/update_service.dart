import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Стан завантаження оновлення для смужки прогресу.
class UpdateProgress {
  final double progress; // 0.0–1.0, або -1 якщо розмір невідомий
  final String status;
  final bool isActive;
  final bool isError;
  final String? errorMessage;

  const UpdateProgress({
    this.progress = 0,
    this.status = '',
    this.isActive = false,
    this.isError = false,
    this.errorMessage,
  });

  static const idle = UpdateProgress();
}

class UpdateCheckException implements Exception {
  final String message;
  const UpdateCheckException(this.message);

  @override
  String toString() => message;
}

final updateService = UpdateService();

class UpdateService {
  static const _repo = 'sasungeee/knu_schedule';
  static const _releasesApi =
      'https://api.github.com/repos/$_repo/releases/latest';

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

  final _progressController = StreamController<UpdateProgress>.broadcast();
  Stream<UpdateProgress> get progressStream => _progressController.stream;

  UpdateProgress _current = UpdateProgress.idle;
  UpdateProgress get current => _current;

  void _emit(UpdateProgress progress) {
    _current = progress;
    if (!_progressController.isClosed) _progressController.add(progress);
  }

  /// SemVer-порівняння з підтримкою v-префікса та prerelease-тегів.
  static int compareVersions(String a, String b) {
    final left = _parseVersion(a);
    final right = _parseVersion(b);

    final length = left.parts.length > right.parts.length
        ? left.parts.length
        : right.parts.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.parts.length ? left.parts[i] : 0;
      final r = i < right.parts.length ? right.parts[i] : 0;
      if (l != r) return l.compareTo(r);
    }

    // Стабільна версія новіша за prerelease тієї ж версії.
    if (left.prerelease.isEmpty && right.prerelease.isNotEmpty) return 1;
    if (left.prerelease.isNotEmpty && right.prerelease.isEmpty) return -1;
    if (left.prerelease.isEmpty) return 0;

    final preLength = left.prerelease.length > right.prerelease.length
        ? left.prerelease.length
        : right.prerelease.length;
    for (var i = 0; i < preLength; i++) {
      if (i >= left.prerelease.length) return -1;
      if (i >= right.prerelease.length) return 1;

      final l = left.prerelease[i];
      final r = right.prerelease[i];
      if (l == r) continue;
      final li = int.tryParse(l);
      final ri = int.tryParse(r);
      if (li != null && ri != null) return li.compareTo(ri);
      if (li != null) return -1;
      if (ri != null) return 1;
      return l.compareTo(r);
    }
    return 0;
  }

  static _ParsedVersion _parseVersion(String value) {
    final normalized = value.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final withoutBuild = normalized.split('+').first;
    final split = withoutBuild.split('-');
    final numeric = split.first
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    return _ParsedVersion(
      numeric,
      split.length > 1 ? split.skip(1).join('-').split('.') : const [],
    );
  }

  /// Перевіряє GitHub Releases. null означає, що новішої версії немає.
  /// Помилки мережі/формату повертаються окремо, а не маскуються як «актуальна версія».
  Future<({String version, String tag, String apkUrl, String? sha256Url, String body})?>
      checkForUpdate() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final currentVersion = info.version;

      final response = await _dio.get<dynamic>(_releasesApi);
      if (response.statusCode != 200) {
        throw UpdateCheckException(
          'GitHub повернув HTTP ${response.statusCode ?? 'невідому помилку'}',
        );
      }

      final data = response.data;
      if (data is! Map) {
        throw const UpdateCheckException('GitHub повернув некоректні дані релізу');
      }

      final tag = data['tag_name']?.toString().trim() ?? '';
      if (tag.isEmpty) {
        throw const UpdateCheckException('У останнього релізу немає тегу версії');
      }

      final remoteVersion = tag.replaceFirst(RegExp(r'^[vV]'), '');
      if (compareVersions(remoteVersion, currentVersion) <= 0) return null;

      final rawAssets = data['assets'];
      final assets = rawAssets is List ? rawAssets : const [];
      final apkAssets = assets.where((asset) {
        if (asset is! Map) return false;
        final name = asset['name']?.toString().toLowerCase() ?? '';
        return name.endsWith('.apk');
      }).toList();

      if (apkAssets.isEmpty) {
        throw UpdateCheckException(
          'У релізі $tag немає APK-файлу для встановлення',
        );
      }

      // Якщо реліз містить кілька APK, надаємо перевагу універсальному.
      apkAssets.sort((a, b) {
        final an = a['name']?.toString().toLowerCase() ?? '';
        final bn = b['name']?.toString().toLowerCase() ?? '';
        final aUniversal = an.contains('universal') ? 0 : 1;
        final bUniversal = bn.contains('universal') ? 0 : 1;
        return aUniversal.compareTo(bUniversal);
      });

      final selectedAsset = apkAssets.first;
      final apkName = selectedAsset['name']?.toString() ?? '';
      final apkUrl = selectedAsset['browser_download_url']?.toString() ?? '';
      if (apkUrl.isEmpty || !apkUrl.startsWith('https://')) {
        throw UpdateCheckException('У релізі $tag немає коректного посилання на APK');
      }

      String? sha256Url;
      for (final asset in assets) {
        if (asset is! Map) continue;
        final name = asset['name']?.toString().toLowerCase() ?? '';
        if (name == '${apkName.toLowerCase()}.sha256') {
          final candidate = asset['browser_download_url']?.toString() ?? '';
          if (candidate.startsWith('https://')) sha256Url = candidate;
          break;
        }
      }

      return (
        version: remoteVersion,
        tag: tag,
        apkUrl: apkUrl,
        sha256Url: sha256Url,
        body: data['body']?.toString() ?? '',
      );
    } on UpdateCheckException {
      rethrow;
    } on DioException catch (e) {
      debugPrint('Update check failed: $e');
      throw UpdateCheckException(_networkError(e));
    } catch (e) {
      debugPrint('Update check failed: $e');
      throw UpdateCheckException('Не вдалося перевірити оновлення: $e');
    }
  }

  /// Завантажує APK і відкриває системний інсталятор Android.
  /// Саме встановлення користувач має підтвердити у вікні Android.
  Future<bool> downloadAndInstall(
    String apkUrl,
    String version, {
    String? sha256Url,
  }) async {
    try {
      if (!Platform.isAndroid) {
        throw Exception('Автоматичне встановлення APK доступне лише на Android');
      }

      final status = await Permission.requestInstallPackages.request();
      if (!status.isGranted) {
        _emit(const UpdateProgress(
          isActive: false,
          isError: true,
          errorMessage: 'Дозвольте встановлення невідомих програм у налаштуваннях Android',
        ));
        return false;
      }

      final dir = await getTemporaryDirectory();
      final safeVersion = version.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final file = File('${dir.path}/knu_schedule_$safeVersion.apk');
      if (await file.exists()) await file.delete();

      _emit(const UpdateProgress(
        progress: 0,
        status: 'Завантаження…',
        isActive: true,
      ));

      await _dio.download(
        apkUrl,
        file.path,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            final value = received / total;
            _emit(UpdateProgress(
              progress: value,
              status: 'Завантаження ${(value * 100).toStringAsFixed(0)}%',
              isActive: true,
            ));
          } else {
            _emit(const UpdateProgress(
              progress: -1,
              status: 'Завантаження…',
              isActive: true,
            ));
          }
        },
      );

      if (!await file.exists() || await file.length() < 1024 * 1024) {
        throw Exception('Завантажений APK неповний або пошкоджений');
      }

      if (sha256Url != null) {
        _emit(const UpdateProgress(
          progress: 1,
          status: 'Перевірка файлу…',
          isActive: true,
        ));
        final checksumResponse = await _dio.get<String>(
          sha256Url,
          options: Options(responseType: ResponseType.plain),
        );
        final expected = RegExp(r'[a-fA-F0-9]{64}')
            .firstMatch(checksumResponse.data ?? '')
            ?.group(0)
            ?.toLowerCase();
        if (expected == null) {
          throw Exception('GitHub не надав коректну контрольну суму APK');
        }

        final sink = _SingleDigestSink();
        final converter = sha256.startChunkedConversion(sink);
        await for (final chunk in file.openRead()) {
          converter.add(chunk);
        }
        converter.close();
        final actual = sink.digest?.toString();
        if (actual == null) {
          throw Exception('Не вдалося обчислити контрольну суму APK');
        }
        if (actual != expected) {
          await file.delete();
          throw Exception('Контрольна сума APK не збігається. Файл видалено.');
        }
      }

      _emit(const UpdateProgress(
        progress: 1,
        status: 'Відкриття інсталятора…',
        isActive: true,
      ));

      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) {
        _emit(UpdateProgress(
          isActive: false,
          isError: true,
          errorMessage: 'Не вдалося відкрити APK: ${result.message}',
        ));
        return false;
      }

      await Future.delayed(const Duration(seconds: 2));
      _emit(UpdateProgress.idle);
      return true;
    } catch (e) {
      _emit(UpdateProgress(
        isActive: false,
        isError: true,
        errorMessage: 'Помилка оновлення: $e',
      ));
      return false;
    }
  }

  static String _networkError(DioException error) {
    final status = error.response?.statusCode;
    if (status == 403 || status == 429) {
      return 'GitHub тимчасово обмежив запити. Спробуйте пізніше.';
    }
    if (status != null) return 'Помилка GitHub: HTTP $status';
    return 'Немає з’єднання з GitHub. Перевірте інтернет.';
  }

  void dismissError() => _emit(UpdateProgress.idle);

  void dispose() => _progressController.close();
}

class _ParsedVersion {
  final List<int> parts;
  final List<String> prerelease;

  const _ParsedVersion(this.parts, this.prerelease);
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest value) {
    digest = value;
  }

  @override
  void close() {}
}
