import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:knu_schedule/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Starts at the KNU sign-in screen without credentials', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    await tester.pumpWidget(const KnuScheduleApp());
    await tester.pumpAndSettle();

    expect(find.text('Увійти'), findsOneWidget);
    expect(find.text('Реєстрація на заняття'), findsNothing);
  });
}
