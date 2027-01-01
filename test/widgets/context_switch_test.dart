import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/multi_context_data_source.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';

import '../support/gated_data_source.dart';

void main() {
  late _Source source;
  late ProviderContainer container;
  late WidgetRef ref;
  final drawer = find.byType(Drawer);
  final notSwitched = find.text(
      "Couldn't switch to B — check your connection and try again.");

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    source = _Source(await SharedPreferences.getInstance());
    await source.initialize();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> show(WidgetTester tester,
      [Future<void> Function(String)? onContextChanged]) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return MaterialApp(
          home: HomeScreen(
            cardListConfig: CardListConfig(
              searchEnabled: true,
              onContextChanged: onContextChanged,
            ),
          ),
        );
      }),
    ));
    await tester.pumpAndSettle();
  }

  ScaffoldState scaffold(WidgetTester tester) =>
      tester.state<ScaffoldState>(find.byType(Scaffold).first);

  Future<void> openDrawer(WidgetTester tester) async {
    scaffold(tester).openDrawer();
    await tester.pumpAndSettle();
  }

  Future<void> chooseInDrawer(WidgetTester tester) async {
    await openDrawer(tester);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
  }

  Future<void> chooseInAppBar(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Switch company'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
  }

  void expectOn(String context) {
    expect(source.context, context);
    expect(container.read(currentContextProvider)?.id, context);
    expect(find.byType(HomeScreen), findsOneWidget);
  }

  testWidgets('the drawer closes at once, and the screen follows the switch',
      (tester) async {
    await show(tester);
    final loads = source.calls('loadLists');
    final gate = source.switching = Completer<void>();
    await chooseInDrawer(tester);
    expect(drawer, findsNothing);
    expectOn('a');

    gate.complete();
    await tester.pumpAndSettle();
    expectOn('b');
    expect(source.calls('loadLists'), loads + 1);
  });

  for (final byApp in [false, true]) {
    testWidgets(
        'a switch ${byApp ? 'by the app ' : ''}that ends while the drawer '
        'slides shut leaves the screen', (tester) async {
      await show(
        tester,
        byApp
            ? (id) async {
                await source.switchContext(id);
                resetContextState(ref, defaultListId: source.defaultListId);
              }
            : null,
      );
      final gate = source.switching = Completer<void>();
      await openDrawer(tester);
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B').last);
      // Long enough for the menu to answer, not for the drawer to close.
      for (var i = 0; i < 20 && source.switching != null; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      scaffold(tester).closeDrawer();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(drawer, findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expectOn('b');
      expect(drawer, findsNothing);
    });
  }

  testWidgets('a switch from the app bar is finished when its menu is gone',
      (tester) async {
    await show(tester);
    final gate = source.switching = Completer<void>();
    await chooseInAppBar(tester);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch company'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expectOn('b');
  });

  for (final (name, choose) in [
    ('drawer', chooseInDrawer),
    ('app bar', chooseInAppBar),
  ]) {
    testWidgets('a switch from the $name that fails says so', (tester) async {
      await show(tester);
      final gate = source.switching = Completer<void>();
      await choose(tester);
      gate.completeError(StateError('refused'));
      await tester.pumpAndSettle();
      expectOn('a');
      expect(drawer, findsNothing);
      expect(notSwitched, findsOneWidget);
    });

    testWidgets("an app's own switch from the $name that fails is left to it",
        (tester) async {
      await show(tester, (_) async => throw StateError('refused'));
      final errors = <Object>[];
      await runZonedGuarded(
          () => choose(tester), (error, _) => errors.add(error));
      expect(errors, [isStateError]);
      expect(drawer, findsNothing);
      expect(notSwitched, findsNothing);
    });
  }

  testWidgets("the drawer is closing when an app's own switch begins",
      (tester) async {
    final open = <bool>[];
    await show(
        tester, (_) async => open.add(scaffold(tester).isDrawerOpen));
    await chooseInDrawer(tester);
    expect(open, [false]);
  });

  testWidgets('a choice made while the drawer is closed keeps the screen',
      (tester) async {
    await show(tester);
    await openDrawer(tester);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    final entry = find.text('B').last;
    final at = tester.getCenter(entry);
    scaffold(tester).closeDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(drawer, findsNothing);
  });

  for (final fails in [false, true]) {
    testWidgets(
        'a context that has left the list ${fails ? 'and fails ' : ''}'
        'is still asked for', (tester) async {
      await show(tester);
      await tester.tap(find.byTooltip('Switch company'));
      await tester.pumpAndSettle();
      source.hasB = false;
      container.invalidate(dataContextsProvider);
      await tester.pumpAndSettle();
      final gate = source.switching = Completer<void>();
      await tester.tap(find.text('B').last);
      await tester.pumpAndSettle();
      fails ? gate.completeError(StateError('refused')) : gate.complete();
      await tester.pumpAndSettle();
      expectOn(fails ? 'a' : 'b');
      expect(find.textContaining("Couldn't switch to that company"),
          fails ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('a drawer that was open does not come back after a load',
      (tester) async {
    await show(tester);
    await openDrawer(tester);
    final gate = source.holdNext('loadLists');
    unawaited(container.read(listConfigsProvider.notifier).refresh());
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expectOn('a');
    expect(drawer, findsNothing);
  });
}

class _Source extends GatedDataSource implements MultiContextDataSource {
  _Source(super.prefs);

  String context = 'a';
  bool hasB = true;

  /// Holds the next switch.
  Completer<void>? switching;

  @override
  Future<List<DataContext>> loadContexts() async => [
        const DataContext(id: 'a', name: 'A'),
        if (hasB) const DataContext(id: 'b', name: 'B'),
        const DataContext(id: 'c', name: 'C'),
      ];

  @override
  DataContext get currentContext => DataContext(id: context, name: context);

  @override
  Future<void> switchContext(String contextId) async {
    final gate = switching;
    switching = null;
    await gate?.future;
    context = contextId;
  }
}
