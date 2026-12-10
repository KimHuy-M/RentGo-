import 'package:rentgo/screens/home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rentgo/screens/auth.dart';
import 'package:rentgo/screens/search.dart';
import 'package:rentgo/screens/shell.dart';
import 'package:rentgo/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final role in ['customer', 'owner', 'admin']) {
    testWidgets('$role home renders the correct actions at 360 pixels', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            load: () async => {
              'unread': 2,
              'vehicles': [
                {
                  'id': '1',
                  'name': 'City bike',
                  'location': 'Phnom Penh',
                  'category': 'bicycle',
                  'rate': '8.00',
                  'rating': 4.5,
                },
              ],
              if (role == 'owner')
                'owner': {
                  'vehicles': 2,
                  'active': 1,
                  'pending': 0,
                  'cash': '12.50',
                },
              if (role == 'admin')
                'admin': {
                  'users': 4,
                  'vehicles': 2,
                  'bookings': 3,
                  'reviews': 1,
                  'reports': 0,
                },
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Owner dashboard'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Admin dashboard'),
        role == 'admin' ? findsOneWidget : findsNothing,
      );
      await tester.scrollUntilVisible(find.text('City bike'), 200);
      expect(find.text('City bike'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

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
