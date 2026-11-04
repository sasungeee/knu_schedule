# Розклад КНУ (Flutter)

Нативне, не офіційне Android-застосування для перегляду розкладу занять
[Криворізького національного університету](https://asu.knu.edu.ua/time-table/group).

<table align="center">
  <tr>
    <th align="center">
      <sup>:warning: WARNING :warning:</sup>
    </th>
  </tr>
  <tr>
    <td align="center">
      Програма була повністю написана за допомогою <a href="https://grok.com">Grok</a>
  </tr>
</table>

## Що вміє

- **Авторизація** на asu.knu.edu.ua (логін / email + пароль)
- Збереження облікових даних («Запам'ятати мене»)
- Автоматичний повторний вхід при закінченні сесії
- Можна закріпити кілька груп (факультет / курс / група) — без повторного вибору
- Основна група + швидке перемикання
- Розклад **по днях** і **списком**
- Завантаження розкладу у PDF
- Перегляд анонсів до пар
- Темна / світла тема (системна)
- Працює з Android 8+ (у т.ч. сучасні версії, де офіційний APK МКР «застарілий»)
- **Віджети** (малий і великий) — розклад на сьогодні на робочому столі
  - Вибір групи для віджета в меню «⋯»
  - Оновлення о 00:00 та при запуску додатку
  - Якщо оновити не вдалося — на віджеті видно повідомлення про помилку
- **Автооновлення** з GitHub Releases
  - Діалог «Доступна нова версія»
  - Тонка смужка прогресу (≈3 px) знизу екрану під час завантаження APK

## Як зібрати

Потрібні: **Flutter 3.22+**, Android SDK / Android Studio.

```bash
git clone https://github.com/sasungeee/knu_schedule

cd knu_schedule
flutter create . --project-name knu_schedule --org ua.knu
flutter pub get
flutter build apk --release
```

APK: `build/app/outputs/flutter-apk/app-release.apk`.

## Технічні деталі

Сайт на системі **МКР (ПС-Розклад)**. Публічного JSON API немає, тому клієнт:

1. `GET /login` — CSRF + cookies
2. `POST /login` з полями `LoginForm[username]`, `LoginForm[password]`, `LoginForm[rememberMe]`
3. `GET /time-table/group` — CSRF + cookies (після входу)
4. `POST /time-table/group?type=0` з полями `TimeTableForm[...]` — факультети → курси → групи → HTML-таблиця
5. `GET /time-table/show-ads?r1=&r2=` + заголовок `X-Requested-With: XMLHttpRequest` — оголошення

Парсинг HTML таблиці `#timeTable`.

Якщо сесія закінчилась (сайт знову показує форму логіну) — клієнт автоматично повторює вхід зі збереженими обліковими даними.

## Структура

```
lib/
  main.dart
  models/
    models.dart
  services/
    knu_api.dart
    storage.dart
  screens/
    home_screen.dart
    login_screen.dart
    picker_screen.dart
    schedule_screen.dart
```

## Облікові дані

Логін і пароль (якщо увімкнено «Запам'ятати мене») зберігаються локально в
`SharedPreferences`. Це зручно, але не найвищий рівень захисту — для продакшену
можна замінити на `flutter_secure_storage`.

Реєстрація акаунта: https://asu.knu.edu.ua/registration

## Обмеження

- Залежить від HTML-розмітки сайту МКР (при великих змінах парсер може потребувати оновлення)
- Потрібен інтернет для першого завантаження; локальний офлайн-кеш розкладу можна додати пізніше
- Розклад доступний лише після авторизації на asu.knu.edu.ua
