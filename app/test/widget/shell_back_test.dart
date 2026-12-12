import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:salonemarket/core/widgets/main_shell.dart';

GoRouter _router() => GoRouter(
      initialLocation: '/a',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => ShellBackHandler(
            navigationShell: shell,
            child: Scaffold(body: shell),
          ),
          branches: [
            for (final p in ['a', 'b', 'c'])
              StatefulShellBranch(routes: [
                GoRoute(
                  path: '/$p',
                  builder: (_, __) => Text('tab $p'),
                  routes: [GoRoute(path: 'detail', builder: (_, __) => Text('detail $p'))],
                ),
              ]),
          ],
        ),
      ],
    );

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Back closes pages, then returns to previous tabs, then asks before exiting',
      (tester) async {
    final router = _router();
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    router.go('/b');
    await tester.pumpAndSettle();
    router.go('/c');
    await tester.pumpAndSettle();
    router.push('/c/detail');
    await tester.pumpAndSettle();
    expect(find.text('detail c'), findsOneWidget);

    await _back(tester); // closes the page inside the tab
    expect(find.text('tab c'), findsOneWidget);

    await _back(tester); // previous tab
    expect(find.text('tab b'), findsOneWidget);

    await _back(tester); // first tab
    expect(find.text('tab a'), findsOneWidget);

    await _back(tester); // stays, shows hint instead of closing
    expect(find.text('tab a'), findsOneWidget);
    expect(find.text('Press back again to exit'), findsOneWidget);
  });
}
