import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/in_memory_data_source.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/data_source/multi_context_data_source.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';
import 'package:status_card_list/widgets/related_items_section.dart';

/// The real screen when a load it needs fails. An error thrown while it builds
/// fails the test by itself.
void main() {
  late _FailingDataSource source;
  late ProviderContainer container;
  late WidgetRef ref;

  final failed = find.text('Failed to load lists');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    source = _FailingDataSource(await SharedPreferences.getInstance());
    await source.initialize();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> show(WidgetTester tester, [Widget home = const HomeScreen()]) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return MaterialApp(home: home);
      }),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openDrawer(WidgetTester tester) async {
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
  }

  testWidgets('offers to retry when the lists fail, and then loads everything',
      (tester) async {
    source.failing.addAll(['lists', 'items', 'counts', 'contexts']);
    await show(tester);
    expect(failed, findsOneWidget);

    // Still down
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(failed, findsOneWidget);

    source.failing.clear();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(failed, findsNothing);
    expect(find.byType(StatusCard), findsWidgets);
    expect(find.byTooltip('Switch company'), findsOneWidget);
    await openDrawer(tester);
    expect(find.text('Review (3)'), findsOneWidget);
  });

  testWidgets('a retry loads the cards in the order their list asks for',
      (tester) async {
    source.failing.add('lists');
    await show(tester);
    source.failing.clear();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(source.lastSortMode, 'title');
  });

  for (final part in ['counts', 'contexts']) {
    testWidgets('shows the cards and the drawer when the $part fail',
        (tester) async {
      source.failing.add(part);
      await show(tester);
      expect(find.byType(StatusCard), findsWidgets);
      await openDrawer(tester);
      expect(find.textContaining('Review ('), findsOneWidget);
    });
  }

  testWidgets('a later load that fails leaves a way back', (tester) async {
    source.failing.add('contexts');
    await show(tester);
    expect(find.byTooltip('Switch company'), findsNothing);
    source.failing
      ..clear()
      ..add('lists');
    await container
        .read(listConfigsProvider.notifier)
        .refresh();
    await tester.pumpAndSettle();
    expect(failed, findsOneWidget);
    source.failing.clear();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byType(StatusCard), findsWidgets);
    // What had failed before is loaded again too.
    expect(find.byTooltip('Switch company'), findsOneWidget);
  });

  for (final height in [600.0, 120.0]) {
    testWidgets('Retry can be reached under a long error, $height high',
        (tester) async {
      tester.view.physicalSize = Size(800, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      source
        ..message = List.filled(60, '<p>Bad gateway, said at length</p>').join('\n')
        ..failing.add('lists');
      await show(tester);
      source.failing.clear();
      await tester.ensureVisible(find.text('Retry'));
      await tester.pumpAndSettle();
      if (height == 600) {
        expect(tester.getSize(find.textContaining('Bad gateway')).height,
            lessThan(height / 4));
      }
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(failed, findsNothing);
    });
  }

  testWidgets('Retry while a next page loads brings the cards back',
      (tester) async {
    final nextPage = source.nextPage = Completer<void>();
    await show(tester);
    container.read(itemsProvider.notifier).loadMore();
    await tester.pump();
    expect(container.read(itemsLoadingMoreProvider), isTrue);
    source.failing.add('lists');
    await container
        .read(listConfigsProvider.notifier)
        .refresh();
    await tester.pumpAndSettle();
    expect(failed, findsOneWidget);

    source.nextPage = null;
    source.failing.clear();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byType(StatusCard), findsWidgets);
    nextPage.complete();
    await tester.pumpAndSettle();
    expect(container.read(itemsProvider).requireValue, hasLength(3));
  });

  Future<void> pickInDrawer(WidgetTester tester, String context) async {
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(context).last);
    await tester.pumpAndSettle();
  }

  testWidgets('a person can switch back from a context whose lists fail',
      (tester) async {
    source.failing.add('lists of b');
    await show(tester);
    await tester.tap(find.byTooltip('Switch company'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
    expect(source.context, 'b');
    expect(failed, findsOneWidget);

    await pickInDrawer(tester, 'A');
    expect(source.context, 'a');
    expect(failed, findsNothing);
    expect(find.byType(StatusCard), findsWidgets);
    expect(find.byType(Drawer), findsNothing);
  });

  testWidgets('a company picked while a next page loads shows its cards',
      (tester) async {
    final nextPage = source.nextPage = Completer<void>();
    await show(tester);
    container.read(itemsProvider.notifier).loadMore();
    await tester.pump();
    expect(container.read(itemsLoadingMoreProvider), isTrue);

    source.nextPage = null;
    await tester.tap(find.byTooltip('Switch company'));
    // The spinner of the next page never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
    expect(source.context, 'b');
    expect(find.byType(StatusCard), findsWidgets);

    nextPage.complete();
    await tester.pumpAndSettle();
    expect(container.read(itemsProvider).requireValue, hasLength(3));
  });

  testWidgets("the failed screen's drawer is the app's, without a new list",
      (tester) async {
    source.failing.add('lists');
    final asked = <String>[];
    await show(
      tester,
      HomeScreen(
        cardListConfig: CardListConfig(
          drawerItems: const [ListTile(title: Text('App entry'))],
          drawerHeader: const Text('App header'),
          onCreateList: () {},
          onContextChanged: (context) async => asked.add(context),
        ),
      ),
    );
    await openDrawer(tester);
    expect(find.text('App entry'), findsOneWidget);
    expect(find.text('App header'), findsOneWidget);
    expect(find.text('New list'), findsNothing);
    Navigator.pop(tester.element(find.byType(Drawer)));
    await tester.pumpAndSettle();

    await pickInDrawer(tester, 'B');
    expect(asked, ['b']);
  });

  testWidgets('a context with no lists still offers a new one',
      (tester) async {
    source.noLists = true;
    await show(
      tester,
      HomeScreen(cardListConfig: CardListConfig(onCreateList: () {})),
    );
    expect(find.text('No Lists'), findsOneWidget);
    expect(find.text('No lists available for this company.'), findsOneWidget);
    await openDrawer(tester);
    expect(find.text('New list'), findsOneWidget);
  });

  testWidgets('a context switch leads out of the failed screen',
      (tester) async {
    source.failing.add('lists');
    await show(tester);
    expect(failed, findsOneWidget);
    ScaffoldMessenger.of(tester.element(failed))
        .showSnackBar(const SnackBar(content: Text('old')));
    await tester.pumpAndSettle();

    source.failing.clear();
    resetContextState(ref, defaultListId: source.defaultListId);
    await tester.pumpAndSettle();
    expect(failed, findsNothing);
    expect(find.byType(StatusCard), findsWidgets);
    expect(find.text('old'), findsNothing);
  });

  testWidgets('related items are shown when the lists fail', (tester) async {
    source.failing.add('lists');
    await show(
      tester,
      const Scaffold(
        body: RelatedItemsSection(relatedNotices: [
          {'id': '2', 'title': 'Task 2'},
        ]),
      ),
    );
    expect(find.textContaining('Task 2'), findsOneWidget);
  });
}

/// Fails the loads named in [failing].
class _FailingDataSource extends InMemoryDataSource
    implements MultiContextDataSource {
  _FailingDataSource(super.prefs);

  final failing = <String>{};
  String context = 'a';
  bool noLists = false;
  String? lastSortMode;

  /// What a failure says.
  String? message;

  /// Holds the next pages back, of which there is one more when set.
  Completer<void>? nextPage;

  void _check(String what) {
    if (failing.contains(what)) throw StateError(message ?? 'no $what');
  }

  @override
  Future<List<ListConfig>> loadLists() async {
    _check('lists');
    _check('lists of $context');
    if (noLists) return [];
    return [
      for (final list in await super.loadLists())
        list.copyWith(sortMode: 'title'),
    ];
  }

  @override
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  }) async {
    lastSortMode = sortMode;
    _check('items');
    if (offset > 0) await nextPage?.future;
    final page = await super.loadItems(listId: listId, sortMode: sortMode);
    return ItemsPage(
      items: page.items,
      totalCount: page.totalCount,
      hasMore: nextPage != null && offset == 0,
    );
  }

  @override
  Future<Map<String, dynamic>> getStatus() async {
    _check('counts');
    return super.getStatus();
  }

  @override
  Future<List<DataContext>> loadContexts() async {
    _check('contexts');
    return const [
      DataContext(id: 'a', name: 'A'),
      DataContext(id: 'b', name: 'B'),
    ];
  }

  @override
  DataContext get currentContext => DataContext(id: context, name: context);

  @override
  Future<void> switchContext(String contextId) async => context = contextId;
}
