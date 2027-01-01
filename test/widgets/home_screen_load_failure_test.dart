import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/in_memory_data_source.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/data_source/multi_context_data_source.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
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

  testWidgets('a save that fails leaves a way back', (tester) async {
    source.failing.add('contexts');
    await show(tester);
    expect(find.byTooltip('Switch company'), findsNothing);
    source.failing
      ..clear()
      ..add('save');
    await container
        .read(listConfigsProvider.notifier)
        .setSortMode(source.defaultListId, 'manual');
    await tester.pumpAndSettle();
    expect(failed, findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byType(StatusCard), findsWidgets);
    // What had failed before is loaded again too.
    expect(find.byTooltip('Switch company'), findsOneWidget);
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
  String? lastSortMode;

  void _check(String what) {
    if (failing.contains(what)) throw StateError('no $what');
  }

  @override
  Future<List<ListConfig>> loadLists() async {
    _check('lists');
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
    return super.loadItems(listId: listId, sortMode: sortMode);
  }

  @override
  Future<Map<String, dynamic>> getStatus() async {
    _check('counts');
    return super.getStatus();
  }

  @override
  Future<void> updateListFields(
    String listId,
    ListConfig config,
    Set<String> fields,
  ) async {
    _check('save');
    await super.updateListFields(listId, config, fields);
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
  DataContext get currentContext => const DataContext(id: 'a', name: 'A');

  @override
  Future<void> switchContext(String contextId) async {}
}
