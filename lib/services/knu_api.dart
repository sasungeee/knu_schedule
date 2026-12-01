import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/cabinet.dart';
import '../models/models.dart';

part 'cabinet_parser.dart';

part 'schedule_parser.dart';

/// Клієнт до asu.knu.edu.ua (система МКР v3).
///
/// Реальний інтерфейс (форма POST, без окремих JSON get-*):
///   GET  /time-table/group — CSRF + selects факультетів
///   POST /time-table/group?type=0 — TimeTableForm[facultyId/course/groupId] + дати
///   Відповідь — HTML (форма + таблиця #timeTable)
///   GET  /time-table/show-ads?r1=&r2= — оголошення
///
class KnuApi {
  static const baseUrl = 'https://asu.knu.edu.ua';
  static const userAgent =
      'KNUSchedule/2.0 (Android; Flutter; +https://github.com/sasungeee/knu_schedule)';

  static const _timeout = Duration(seconds: 20);

  final http.Client _client;
  final _cookies = <String, Cookie>{};
  String? _csrf;
  bool _loggedIn = false;
  String? _username;
  String? _password;
  Future<bool>? _loginRequest;

  KnuApi({http.Client? client}) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
    'User-Agent': userAgent,
    'Accept': 'text/html,application/xhtml+xml,application/json',
    'Accept-Language': 'uk-UA,uk;q=0.9',
    if (_cookies.isNotEmpty)
      'Cookie': _cookies.values.map((c) => '${c.name}=${c.value}').join('; '),
    'X-CSRF-Token': ?_csrf,
  };

  void _storeCookies(http.Response response) {
    final raw = response.headers['set-cookie'];
    if (raw == null) return;
    for (final value in raw.split(RegExp(r',(?=\s*[^=; ,]+=)'))) {
      try {
        final cookie = Cookie.fromSetCookieValue(value.trim());
        if (cookie.maxAge != null
            ? cookie.maxAge! <= 0
            : cookie.expires?.isBefore(DateTime.now()) ?? false) {
          _cookies.remove(cookie.name);
        } else {
          _cookies[cookie.name] = cookie;
        }
      } on FormatException {
        continue;
      }
    }
  }

  Future<http.Response> _request(
    String path, {
    Map<String, String>? fields,
    Map<String, String> headers = const {},
  }) async {
    var uri = Uri.parse(baseUrl).resolve(path);
    for (var hop = 0; hop < 6; hop++) {
      if (uri.scheme != 'https' ||
          uri.host != 'asu.knu.edu.ua' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty) {
        throw const KnuApiException('Сайт повернув сторонню адресу');
      }
      final request = http.Request(fields == null ? 'GET' : 'POST', uri)
        ..followRedirects = false
        ..headers.addAll({..._headers, ...headers});
      if (fields != null) request.bodyFields = fields;
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
      _storeCookies(response);

      final location = response.headers['location'];
      final status = response.statusCode;
      if (location == null ||
          !const [301, 302, 303, 307, 308].contains(status)) {
        return response;
      }
      uri = uri.resolve(location);
      if (status == 303 || status == 301 || status == 302) fields = null;
    }
    throw const KnuApiException('Забагато перенаправлень на сайті КНУ');
  }

  void _extractCsrf(Document page) {
    _csrf =
        page.querySelector('meta[name="csrf-token"]')?.attributes['content'] ??
        page
            .querySelector('input[name="_csrf-frontend"]')
            ?.attributes['value'] ??
        _csrf;
  }

  bool _isLoginPage(Document page) =>
      page.querySelector('#login-form, #loginform-username') != null;

  void clearCredentials() {
    _username = null;
    _password = null;
    _loggedIn = false;
    _cookies.clear();
    _csrf = null;
  }

  Future<bool> login(String username, String password) async {
    if (_loginRequest case final pending?) return pending;
    final request = _login(username.trim(), password);
    _loginRequest = request;
    try {
      return await request;
    } finally {
      _loginRequest = null;
    }
  }

  Future<bool> _login(String username, String password) async {
    if (username.isEmpty || password.isEmpty) {
      throw const KnuApiException('Введіть логін і пароль');
    }
    _loggedIn = false;
    _cookies.clear();
    _csrf = null;

    final loginPage = await _request('/login');
    _checkResponse(loginPage);
    _extractCsrf(html_parser.parse(loginPage.body));
    final csrf = _csrf;
    if (csrf == null) {
      throw const KnuApiException('Не вдалося відкрити форму входу');
    }

    final response = await _request(
      '/login',
      headers: {'Referer': '$baseUrl/login', 'Origin': baseUrl},
      fields: {
        '_csrf-frontend': csrf,
        'LoginForm[username]': username,
        'LoginForm[password]': password,
        'LoginForm[rememberMe]': '0',
        'login-button': '',
      },
    );
    _checkResponse(response);
    final page = html_parser.parse(response.body);
    if (_isLoginPage(page)) {
      throw const KnuAuthException('Перевірте логін і пароль');
    }

    // The timetable alone does not prove that a login succeeded.
    final home = await _request('/');
    _checkResponse(home);
    final homePage = html_parser.parse(home.body);
    if (homePage.querySelector(
          'a[href="/logout"], a[href="$baseUrl/logout"]',
        ) ==
        null) {
      throw const KnuAuthException('Не вдалося підтвердити вхід на сайті КНУ');
    }
    _extractCsrf(homePage);
    _username = username;
    _password = password;
    _loggedIn = true;
    return true;
  }

  Future<void> logout() async {
    try {
      final csrf = _csrf;
      if (_loggedIn && csrf != null) {
        await _request(
          '/logout',
          headers: {'Origin': baseUrl, 'Referer': baseUrl},
          fields: {'_csrf-frontend': csrf},
        );
      }
    } finally {
      clearCredentials();
    }
  }

  Future<void> _ensureSession() async {
    if (_loggedIn && _csrf != null && _cookies.isNotEmpty) return;
    final username = _username;
    final password = _password;
    if (username != null && password != null) {
      await login(username, password);
      return;
    }
    throw const KnuAuthException('Потрібен вхід до asu.knu.edu.ua');
  }

  Future<CabinetTermData> getCabinetTerm(
    CabinetPage page, {
    String? semester,
  }) async {
    final response = await _sessionPage(
      page.path,
      fields: semester == null ? null : {page.semesterField: semester},
      headers: semester == null ? const {} : _formHeaders(page.path),
    );
    return _parseCabinetTerm(page, html_parser.parse(response.body), semester);
  }

  Future<RegistrationResult> registerForLesson(int code) async {
    const path = '/journal/registration';
    const codeField = 'StudentRegistrationLessonForm[code]';
    if (code < 1 || code > 9) {
      throw const KnuApiException('Код заняття має бути від 1 до 9');
    }
    final form = html_parser.parse((await _sessionPage(path)).body);
    if (form.querySelector('form#register-form input[name="$codeField"]') ==
        null) {
      throw const KnuApiException('Сайт КНУ не повернув форму реєстрації');
    }

    final response = await _request(
      path,
      headers: _formHeaders(path),
      fields: {'_csrf-frontend': _csrf!, codeField: '$code'},
    );
    final document = html_parser.parse(response.body);
    if (_isLoginPage(document) ||
        response.statusCode == 401 ||
        response.statusCode == 403) {
      _loggedIn = false;
      throw const KnuAuthException('Сесія завершилась. Спробуйте ще раз.');
    }
    _checkResponse(response);
    _extractCsrf(document);
    return _parseRegistrationResult(document);
  }

  Map<String, String> _formHeaders(String path) => {
    'Origin': baseUrl,
    'Referer': '$baseUrl$path',
  };

  Future<http.Response> _sessionPage(
    String path, {
    Map<String, String>? fields,
    Map<String, String> headers = const {},
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      await _ensureSession();
      final response = await _request(
        path,
        fields: fields == null ? null : {'_csrf-frontend': _csrf!, ...fields},
        headers: headers,
      );
      final page = html_parser.parse(response.body);
      if (_isLoginPage(page) ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        _loggedIn = false;
        continue;
      }
      _checkResponse(response);
      _extractCsrf(page);
      return response;
    }
    throw const KnuAuthException('Сесія закінчилась. Увійдіть знову.');
  }

  void _checkResponse(http.Response response) {
    if (response.statusCode != 200) {
      throw KnuApiException('Сайт КНУ повернув HTTP ${response.statusCode}');
    }
  }

  Future<String> _postGroupForm(Map<String, String> fields) async {
    final response = await _sessionPage(
      '/time-table/group?type=0',
      headers: {
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': 'text/html, */*; q=0.01',
        'Referer': '$baseUrl/time-table/group',
        'Origin': baseUrl,
      },
      fields: fields,
    );
    return response.body;
  }

  List<MapEntry<int, String>> _parseSelectOptions(
    String html,
    String selectId,
  ) {
    final doc = html_parser.parse(html);
    final select =
        doc.querySelector('#$selectId') ??
        doc.querySelector(
          'select[name*="${selectId.replaceAll('timetableform-', '')}"]',
        );
    if (select == null) return [];

    final result = <MapEntry<int, String>>[];
    for (final opt in select.querySelectorAll('option')) {
      final val = (opt.attributes['value'] ?? '').trim();
      final text = opt.text.trim();
      if (val.isEmpty || text.isEmpty || text.startsWith('--')) continue;
      final id = int.tryParse(val);
      if (id == null) continue;
      result.add(MapEntry(id, text));
    }
    return result;
  }

  /// Список факультетів — з GET /time-table/group (після логіну).
  Future<List<Faculty>> getFaculties() async {
    final res = await _sessionPage('/time-table/group');
    final opts = _parseSelectOptions(res.body, 'timetableform-facultyid');
    if (opts.isEmpty) {
      // fallback: POST порожньої форми
      final html = await _postGroupForm({});
      return _parseSelectOptions(
        html,
        'timetableform-facultyid',
      ).map((e) => Faculty(id: e.key, name: e.value)).toList();
    }
    return opts.map((e) => Faculty(id: e.key, name: e.value)).toList();
  }

  /// Список курсів для факультету (POST форми з facultyId → оновлений select курсу).
  Future<List<int>> getCourses(int facultyId) async {
    final html = await _postGroupForm({
      'TimeTableForm[facultyId]': '$facultyId',
      'TimeTableForm[course]': '',
      'TimeTableForm[groupId]': '',
    });
    final opts = _parseSelectOptions(html, 'timetableform-course');
    return opts.map((e) => e.key).toList();
  }

  /// Список груп для факультету + курсу.
  Future<List<Group>> getGroups({
    required int facultyId,
    required String facultyName,
    required int course,
  }) async {
    final html = await _postGroupForm({
      'TimeTableForm[facultyId]': '$facultyId',
      'TimeTableForm[course]': '$course',
      'TimeTableForm[groupId]': '',
    });
    final opts = _parseSelectOptions(html, 'timetableform-groupid');
    return opts
        .map(
          (e) => Group(
            id: e.key,
            name: e.value,
            facultyId: facultyId,
            facultyName: facultyName,
            course: course,
          ),
        )
        .toList();
  }

  /// Діапазон дат за замовчуванням: ~4 тижні від сьогодні.
  Map<String, String> _dateRange(DateTime start, DateTime end) {
    String fmt(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
    return {
      'TimeTableForm[dateStart]': fmt(start),
      'TimeTableForm[dateEnd]': fmt(end),
      'TimeTableForm[indicationDays]': '5',
    };
  }

  Future<ScheduleResult> getSchedule(
    Group group, {
    DateTime? from,
    DateTime? through,
  }) async {
    final now = DateTime.now();
    final start =
        from ?? DateTime(now.year, now.month, now.day - now.weekday + 1);
    final end = through ?? DateTime(start.year, start.month, start.day + 27);
    final fields = <String, String>{
      'TimeTableForm[facultyId]': '${group.facultyId}',
      'TimeTableForm[course]': '${group.course}',
      'TimeTableForm[groupId]': '${group.id}',
      ..._dateRange(start, end),
    };

    final html = await _postGroupForm(fields);
    final parser = _ScheduleParser();
    final days = parser._parseScheduleHtml(html);

    return ScheduleResult(group: group, days: days, loadedAt: DateTime.now());
  }

  /// Оголошення до пари.
  Future<String> getAds({required int r1, required String r2}) async {
    final path = Uri(
      path: '/time-table/show-ads',
      queryParameters: {'r1': '$r1', 'r2': r2},
    );
    final res = await _sessionPage(
      path.toString(),
      headers: {
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': 'application/json',
      },
    );
    try {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final html = data['html'] as String? ?? '';
      return _stripHtml(html);
    } catch (_) {
      return _stripHtml(res.body);
    }
  }

  void dispose() => _client.close();
}

class KnuApiException implements Exception {
  final String message;
  const KnuApiException(this.message);
  @override
  String toString() => message;
}

class KnuAuthException extends KnuApiException {
  const KnuAuthException(super.message);
}
