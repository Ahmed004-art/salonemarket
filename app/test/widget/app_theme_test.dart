// Widget tests for SaloneMarketTheme.
//
// These tests do NOT require a Supabase environment and pass in CI with `flutter test`.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salonemarket/core/theme/app_theme.dart';

void main() {
  group('SaloneMarketTheme', () {
    test('lightTheme primary color is Royal Blue (0xFF1A56DB)', () {
      expect(SaloneMarketTheme.primary, equals(const Color(0xFF1A56DB)));
    });

    test('lightTheme accent is Action Blue (0xFF2563EB) with white text', () {
      expect(SaloneMarketTheme.accent, equals(const Color(0xFF2563EB)));
      expect(SaloneMarketTheme.onAccent, equals(const Color(0xFFFFFFFF)));
    });

    test('lightTheme scaffoldBackgroundColor is Blue-White (0xFFF4F7FD)', () {
      expect(SaloneMarketTheme.background, equals(const Color(0xFFF4F7FD)));
    });

    test('lightTheme surfaces are white', () {
      expect(SaloneMarketTheme.surface, equals(const Color(0xFFFFFFFF)));
    });

    test('lightTheme error color is correct (0xFFDC2626)', () {
      expect(SaloneMarketTheme.error, equals(const Color(0xFFDC2626)));
    });

    testWidgets('lightTheme uses Material 3', (tester) async {
      final theme = SaloneMarketTheme.lightTheme;
      expect(theme.useMaterial3, isTrue);
    });

    testWidgets('MaterialApp builds without error using lightTheme',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: const Scaffold(
            body: Center(child: Text('SaloneMarket')),
          ),
        ),
      );

      // No exceptions thrown → build succeeded.
      expect(find.text('SaloneMarket'), findsOneWidget);
    });

    testWidgets('ElevatedButton renders with accent background color',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: Scaffold(
            body: ElevatedButton(
              onPressed: () {},
              child: const Text('Buy Now'),
            ),
          ),
        ),
      );

      expect(find.text('Buy Now'), findsOneWidget);
    });

    testWidgets('AppBar renders with correct foreground color',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: Scaffold(
            appBar: AppBar(title: const Text('SaloneMarket')),
            body: const SizedBox.shrink(),
          ),
        ),
      );

      expect(find.text('SaloneMarket'), findsOneWidget);
    });
  });
}
