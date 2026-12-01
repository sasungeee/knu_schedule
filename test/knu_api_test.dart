import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:knu_schedule/models/cabinet.dart';
import 'package:knu_schedule/services/knu_api.dart';

const _loginForm =
    '<form id="login-form"><input name="_csrf-frontend" value="csrf"></form>';
const _home = '<a href="/logout">Вийти</a>';
const _registration = '''
<form id="register-form">
  <input type="hidden" name="_csrf-frontend" value="registration-token">
  <input type="hidden" name="StudentRegistrationLessonForm[code]" id="code-input">
</form>
''';

http.Response _html(String body) => http.Response(
  body,
  200,
  headers: {'content-type': 'text/html; charset=utf-8'},
);

Future<KnuApi> _signIn(http.Response Function(http.Request) onRequest) async {
  final api = KnuApi(
    client: MockClient((request) async {
      switch ((request.method, request.url.path)) {
        case ('GET', '/login'):
          return http.Response(
            _loginForm,
            200,
            headers: {'set-cookie': '_csrf-frontend=example; Path=/; HttpOnly'},
          );
        case ('POST', '/login'):
          expect(request.bodyFields['_csrf-frontend'], 'csrf');
          expect(request.bodyFields['LoginForm[rememberMe]'], '0');
          return http.Response(
            '',
            302,
            headers: {
              'set-cookie': 'session=active; Path=/; HttpOnly; Secure',
              'location': '/',
            },
          );
        case ('GET', '/'):
          expect(request.headers['Cookie'], contains('session=active'));
          return _html(_home);
        default:
          expect(request.headers['Cookie'], contains('session=active'));
          return onRequest(request);
      }
    }),
  );
  addTearDown(api.dispose);
  await api.login('test-user', 'test-password');
  return api;
}

void main() {
  test('Reads the current plan and posts the selected semester', () async {
    final api = await _signIn((request) {
      expect(request.url.path, '/self/individual-plan');
      final selected = request.method == 'POST' ? '42' : '43';
      if (request.method == 'POST') {
        expect(request.bodyFields, {
          '_csrf-frontend': 'term-token',
          'IndividualPlanForm[semester]': '42',
        });
      }
      return _html('''
        <form>
          <input type="hidden" name="_csrf-frontend" value="term-token">
          <select name="IndividualPlanForm[semester]">
            <option value="43" ${selected == '43' ? 'selected' : ''}>2026/2027 Весняний</option>
            <option value="42" ${selected == '42' ? 'selected' : ''}>2026/2027 Осінній</option>
          </select>
        </form>
        <div class="grid-view"><table>
          <thead><tr><th>#</th><th>Дисципліна</th><th>Кредити</th><th>Анотація</th></tr></thead>
          <tbody><tr class="table-info"><td>1</td><td>Математика</td><td>5</td>
          <td><button data-content="&lt;b&gt;Вступ до аналізу&lt;/b&gt;">Перегляд</button></td></tr></tbody>
        </table></div>
      ''');
    });
    final initial = await api.getCabinetTerm(CabinetPage.individualPlan);
    expect(initial.selectedSemester, '43');
    expect(initial.currentSemester(DateTime(2026, 12, 1)), '42');
    final term = await api.getCabinetTerm(
      CabinetPage.individualPlan,
      semester: '42',
    );
    expect(term.selectedSemester, '42');
    final entry = term.sections.single.entries.single;
    expect(entry.title, 'Математика');
    expect(entry.note, 'Дисципліна за вибором');
    expect(entry.fields, [
      (label: 'Кредити', value: '5'),
      (label: 'Анотація', value: 'Вступ до аналізу'),
    ]);
  });

  test('Keeps session and outstanding exams in separate sections', () async {
    final api = await _signIn((request) {
      expect(request.url.path, '/self/exam-session');
      expect(request.bodyFields['ExamSessionForm[semester]'], '1');
      return _html('''
        <select name="ExamSessionForm[semester]"><option value="1" selected>Осінній</option></select>
        <div class="card"><div class="card-header">Сесія</div>
          <div class="grid-view"><table>
            <thead><tr><th>Дисципліна</th><th>Оцінка</th></tr></thead>
            <tbody><tr class="table-danger"><td>Фізика</td><td>2</td></tr></tbody>
          </table></div>
        </div>
        <div class="card"><div class="card-header">Заборгованість</div>
          <div class="grid-view"><table>
            <thead><tr><th>Дисципліна</th><th>Оцінка</th></tr></thead>
            <tbody><tr><td colspan="2">Нічого не знайдено.</td></tr></tbody>
          </table></div>
        </div>
      ''');
    });
    final term = await api.getCabinetTerm(
      CabinetPage.examSession,
      semester: '1',
    );
    expect(term.sections.map((s) => s.title), ['Сесія', 'Заборгованість']);
    expect(term.sections.first.entries.single.status, CabinetStatus.error);
    expect(term.sections.last.emptyMessage, 'Нічого не знайдено.');
  });

  test(
    'Submits one digit with fresh CSRF and reports the server result',
    () async {
      var submissions = 0;
      final api = await _signIn((request) {
        expect(request.url.path, '/journal/registration');
        if (request.method == 'GET') return _html(_registration);
        submissions++;
        expect(request.bodyFields, {
          '_csrf-frontend': 'registration-token',
          'StudentRegistrationLessonForm[code]': '6',
        });
        return _html(
          '<div class="alert alert-success"><button>×</button>Успішна реєстрація</div>',
        );
      });
      await expectLater(
        api.registerForLesson(0),
        throwsA(isA<KnuApiException>()),
      );
      final result = await api.registerForLesson(6);
      expect(result, (
        status: CabinetStatus.success,
        message: 'Успішна реєстрація',
      ));
      expect(submissions, 1);
    },
  );

  test(
    'Reports an unconfirmed registration without reporting success',
    () async {
      final api = await _signIn((request) => _html(_registration));
      final result = await api.registerForLesson(1);
      expect(result.status, CabinetStatus.warning);
    },
  );

  test('Does not forward credentials or cookies to another origin', () async {
    final calls = <String>[];
    final api = KnuApi(
      client: MockClient((request) async {
        calls.add(request.url.host);
        if (request.method == 'GET') return _html(_loginForm);
        return http.Response(
          '',
          307,
          headers: {'location': 'https://another.example/login'},
        );
      }),
    );
    addTearDown(api.dispose);
    await expectLater(
      api.login('test-user', 'test-password'),
      throwsA(isA<KnuApiException>()),
    );
    expect(calls, ['asu.knu.edu.ua', 'asu.knu.edu.ua']);
  });
}
