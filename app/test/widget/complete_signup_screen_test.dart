import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:salonemarket/features/auth/presentation/controllers/auth_notifier.dart';
import 'package:salonemarket/features/auth/presentation/screens/complete_signup_screen.dart';

Future<AuthNotifier> pump(WidgetTester tester, {bool wantsShop = false}) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final auth = AuthNotifier()..googleWantsShop = wantsShop;
  await tester.pumpWidget(ChangeNotifierProvider<AuthNotifier>.value(
    value: auth,
    child: const MaterialApp(home: CompleteSignupScreen()),
  ));
  await tester.pumpAndSettle();
  return auth;
}

void main() {
  testWidgets('Asks buy or sell; customers only need a name', (tester) async {
    await pump(tester);
    expect(find.text('Finish setting up'), findsOneWidget);
    expect(find.text('Signed in with Google'), findsOneWidget);
    expect(find.text('Shop name'), findsNothing);
    expect(find.text('Phone number (optional)'), findsOneWidget);
    expect(find.text('Start shopping'), findsOneWidget);

    await tester.tap(find.text('Start shopping'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your full name'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shops must give a shop name and phone', (tester) async {
    await pump(tester, wantsShop: true); // came from "I want to sell"
    expect(find.text('Shop name'), findsOneWidget);
    expect(find.text('Create my shop'), findsOneWidget);

    await tester.tap(find.text('Create my shop'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your shop name'), findsOneWidget);
    expect(find.text('Please enter a phone number'), findsOneWidget);

    await tester.tap(find.text('I want to buy'));
    await tester.pumpAndSettle();
    expect(find.text('Shop name'), findsNothing);
  });
}
