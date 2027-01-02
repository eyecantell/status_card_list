import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/multi_context_data_source.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/providers/view_mode_provider.dart';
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
      [Future<void> Function(String)? onContextChanged,
      Widget Function(Map<String, int> counts)? emptyState]) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return MaterialApp(
          home: HomeScreen(
            cardListConfig: CardListConfig(
              searchEnabled: true,
              onCreateList: () {},
              onContextChanged: onContextChanged,
              emptyStateBuilder: emptyState == null
                  ? null
                  : (_, __, ___, counts) => emptyState(counts),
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

  /// The spinner never settles.
  Future<void> pumpAWhile(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a person can switch context while the lists load',
      (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip('Switch company'));
    await tester.pumpAndSettle();
    final gate = source.holdNext('loadLists');
    await tester.tap(find.text('B').last);
    await pumpAWhile(tester);
    expectOn('b');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await pumpAWhile(tester);
    expect(find.text('New list'), findsNothing);
    await tester.tap(find.byType(DropdownButton<String>));
    await pumpAWhile(tester);
    await tester.tap(find.text('C').last);
    await tester.pumpAndSettle();
    expectOn('c');
    expect(drawer, findsNothing);
    expect(find.byTooltip('Switch company'), findsOneWidget);

    // The lists that were left arrive after all.
    gate.complete();
    await tester.pumpAndSettle();
    expectOn('c');
  });

  testWidgets('a drawer opened while the lists load closes when they have',
      (tester) async {
    await show(tester);
    final gate = source.holdNext('loadLists');
    unawaited(container.read(listConfigsProvider.notifier).refresh());
    await pumpAWhile(tester);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await pumpAWhile(tester);
    expect(drawer, findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byTooltip('Switch company'), findsOneWidget);
  });

  testWidgets('a context whose lists are all hidden says so, with a way out',
      (tester) async {
    final allHidden = find.text('All lists of this company are hidden.');
    source.hidden.add('b');
    await show(tester);
    await tester.tap(find.byTooltip('Switch company'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await pumpAWhile(tester);
    expectOn('b');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(allHidden, findsOneWidget);

    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.text('New list'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    expectOn('a');
    expect(allHidden, findsNothing);
  });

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

  // Each context has as many cards in every list: 41 in a, 52 in b.
  group('the counts of the old context are not shown', () {
    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.arrow_drop_down).first);
      await tester.pumpAndSettle();
    }

    final places = <String, Future<void> Function(WidgetTester)?>{
      'drawer': openDrawer,
      'list menu': openMenu,
      'board': null,
      'empty view': null,
    };
    for (final MapEntry(key: place, value: open) in places.entries) {
      for (final fails in [false, true]) {
        testWidgets('in the $place, where the new ones ${fails ? 'fail' : 'load'}',
            (tester) async {
          Future<void> expectCount(int? count) async {
            await open?.call(tester);
            for (final each in [41, 52]) {
              expect(find.textContaining('$each'),
                  each == count ? findsWidgets : findsNothing);
            }
            if (open != null) {
              tester.state<NavigatorState>(find.byType(Navigator).first).pop();
              await tester.pumpAndSettle();
            }
          }

          source.counts = {'a': 41, 'b': 52};
          if (place == 'board') {
            container.read(viewModeProvider.notifier).set('kanban');
          }
          if (place == 'empty view') source.pageSize = 0;
          await show(
            tester,
            null,
            place == 'empty view'
                ? (counts) => Text('Counts: ${counts.values.join(' ')}')
                : null,
          );
          await expectCount(41);

          final gate = source.holdNext('getStatus');
          await source.switchContext('b');
          resetContextState(ref, defaultListId: source.defaultListId);
          await tester.pumpAndSettle();
          await expectCount(null);

          fails ? gate.completeError(StateError('refused')) : gate.complete();
          await tester.pumpAndSettle();
          await expectCount(fails ? null : 52);

          // A refresh that fails keeps what is shown.
          final refresh = source.holdNext('getStatus');
          container.invalidate(listCountsProvider);
          await tester.pumpAndSettle();
          refresh.completeError(StateError('refused'));
          await tester.pumpAndSettle();
          expect(container.read(listCountsProvider).hasError, isTrue);
          await expectCount(fails ? null : 52);
        });
      }
    }
  });
}

class _Source extends GatedDataSource implements MultiContextDataSource {
  _Source(super.prefs);

  String context = 'a';
  bool hasB = true;

  /// The contexts whose lists are all hidden.
  final hidden = <String>{};

  /// How many cards each list of a context has, where that is set.
  Map<String, int> counts = {};

  /// Holds the next switch.
  Completer<void>? switching;

  @override
  Future<List<DataContext>> loadContexts() async => [
        const DataContext(id: 'a', name: 'A'),
        if (hasB) const DataContext(id: 'b', name: 'B'),
        const DataContext(id: 'c', name: 'C'),
      ];

  @override
  Future<List<ListConfig>> loadLists() async {
    final hide = hidden.contains(context);
    return [
      for (final list in await super.loadLists())
        list.copyWith(isHidden: hide || list.isHidden),
    ];
  }

  @override
  Future<Map<String, dynamic>> getStatus() async {
    final count = counts[context];
    final status = await super.getStatus();
    if (count == null) return status;
    final lists = (status['counts'] as Map<String, dynamic>).keys;
    return {
      'counts': <String, dynamic>{for (final id in lists) id: count},
    };
  }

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
