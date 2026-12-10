import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rentgo/screens/auth.dart';
import 'package:rentgo/screens/search.dart';
import 'package:rentgo/screens/shell.dart';
import 'package:rentgo/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Home category is selected in search', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SearchScreen(category: 'car')),
    );
    expect(
      tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .where((c) => c.selected)
          .single
          .label,
      isA<Text>().having((t) => t.data, 'category', 'Car'),
    );
  });
  testWidgets('Recovery validates the phone before sending SMS', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: RecoveryPage()));
    await tester.tap(find.text('Send code'));
    await tester.pump();
    expect(find.text('Enter a valid phone number'), findsOneWidget);
  });
  testWidgets('Profile can edit contact details without changing login phone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    api.me.value = {
      'id': 'fixture',
      'display_name': 'Test user',
      'phone': '+85512345678',
      'roles': ['customer'],
      'uses_telegram': true,
    };
    addTearDown(() => api.me.value = null);
    await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
    await tester.tap(find.text('Edit personal information'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Display name'), findsOneWidget);
    expect(find.text('Telegram phone'), findsOneWidget);
  });
}
