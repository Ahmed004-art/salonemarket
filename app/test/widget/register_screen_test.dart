import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:salonemarket/features/auth/presentation/controllers/auth_notifier.dart';
import 'package:salonemarket/features/auth/presentation/screens/register_screen.dart';

Future<void> pump(WidgetTester tester, {bool asShop = false}) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ChangeNotifierProvider<AuthNotifier>(
    create: (_) => AuthNotifier(),
    child: MaterialApp(home: RegisterScreen(initialAsShop: asShop)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Customer sign-up has no shop fields; phone is optional', (tester) async {
    await pump(tester);
    expect(find.text('I want to buy'), findsOneWidget);
    expect(find.text('I want to sell'), findsOneWidget);
    expect(find.text('Shop name'), findsNothing);
    expect(find.text('Phone number (optional)'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Choosing "I want to sell" asks for the shop and a phone number', (tester) async {
    await pump(tester);
    await tester.tap(find.text('I want to sell'));
    await tester.pumpAndSettle();

    expect(find.text('Open your shop'), findsOneWidget);
    expect(find.text('Shop name'), findsOneWidget);
    expect(find.text('Phone number'), findsOneWidget);
    expect(find.text('Create Shop Account'), findsOneWidget);

    await tester.tap(find.text('Create Shop Account'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your shop name'), findsOneWidget);
    expect(find.text('Please enter a phone number'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A shop link opens on "I want to sell", and you can switch back', (tester) async {
    await pump(tester, asShop: true);
    expect(find.text('Shop name'), findsOneWidget);
    await tester.tap(find.text('I want to buy'));
    await tester.pumpAndSettle();
    expect(find.text('Shop name'), findsNothing);
    expect(find.text('Create your account'), findsOneWidget);
  });
}
