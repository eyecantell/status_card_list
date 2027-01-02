import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/data_source/multi_context_data_source.dart';
import 'package:status_card_list/models/item.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/widgets/kanban_board.dart';
import 'package:status_card_list/widgets/kanban_card.dart';

import '../support/gated_data_source.dart';

/// Lets every pending microtask and zero-length timer run.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

/// The ids of the lists that [lists] point at.
List<String> targetsOf(List<ListConfig> lists) => [
      for (final list in lists) ...[
        ...list.swipeActions.values,
        ...list.buttons.values,
        for (final icon in list.cardIcons) icon.targetListId,
      ],
    ];

/// A context switch replaces the notifiers while their calls are in flight.
/// What a replaced one gets back must raise nothing and write nothing. An
/// uncaught error fails the test by itself.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
  });

  tearDown(() => container.dispose());

  group('ListConfigsNotifier', () {
    Future<List<ListConfig>> loaded() async {
      container.listen(listConfigsProvider, (_, __) {});
      await settle();
      return container.read(listConfigsProvider).requireValue;
    }

    for (final fails in [false, true]) {
      final how = fails ? 'fails' : 'returns';

      void release(Completer<void> gate) =>
          fails ? gate.completeError(StateError('refused')) : gate.complete();

      test('a load that $how after the switch writes nothing', () async {
        final gate = source.holdNext('loadLists');
        container.listen(listConfigsProvider, (_, __) {});
        container.invalidate(listConfigsProvider);
        await settle();
        final after = container.read(listConfigsProvider);
        expect(after.hasValue, isTrue);

        release(gate);
        await settle();
        expect(container.read(listConfigsProvider), same(after));
      });

      test('updateConfig that $how after the switch raises nothing', () async {
        final config = (await loaded()).first;
        final gate = source.holdNext('updateList');
        final call = container
            .read(listConfigsProvider.notifier)
            .updateConfig(config.copyWith(name: 'Renamed'));
        container.invalidate(listConfigsProvider);
        container.read(listConfigsProvider);
        release(gate);
        await call;
      });

      test('setSortMode that $how after the switch raises nothing', () async {
        final config = (await loaded()).first;
        final gate = source.holdNext('updateListFields');
        final call = container
            .read(listConfigsProvider.notifier)
            .setSortMode(config.uuid, 'title');
        container.invalidate(listConfigsProvider);
        container.read(listConfigsProvider);
        release(gate);
        await call;
      });
    }

    test('createConfig still returns the list it created', () async {
      await loaded();
      final gate = source.holdNext('createList');
      final call = container
          .read(listConfigsProvider.notifier)
          .createConfig(name: 'New');
      container.invalidate(listConfigsProvider);
      container.read(listConfigsProvider);
      gate.complete();
      expect((await call).name, 'New');
    });

    test('deleteConfig stops at the delete', () async {
      final config = (await loaded()).last;
      final gate = source.holdNext('deleteList');
      final call = container
          .read(listConfigsProvider.notifier)
          .deleteConfig(config.uuid);
      container.invalidate(listConfigsProvider);
      container.read(listConfigsProvider);
      gate.complete();
      await call;
      expect(source.calls('updateListFields'), 0);
      expect(source.calls('updateList'), 0);

      // Back in that context
      container.invalidate(listConfigsProvider);
      final lists = await loaded();
      expect(targetsOf(lists), isNotEmpty);
      expect(targetsOf(lists), isNot(contains(config.uuid)));
    });

    test('sanitizeConfigs sends the new context no list of the old', () async {
      final configs = await loaded();
      expect(configs.length, greaterThan(1));
      final gate = source.holdNext('updateListFields');
      final call = container
          .read(listConfigsProvider.notifier)
          .sanitizeConfigs({configs.first.uuid});
      container.invalidate(listConfigsProvider);
      container.read(listConfigsProvider);
      gate.complete();
      await call;
      expect(source.calls('updateListFields'), 1);

      container.invalidate(listConfigsProvider);
      expect(targetsOf(await loaded()), isNotEmpty);
    });
  });

  group('ItemsNotifier', () {
    test('one replaced while it waits for the configs loads no items', () async {
      final gate = source.holdNext('loadLists');
      container.listen(itemsProvider, (_, __) {});
      await settle();
      expect(source.calls('loadItems'), 0);

      container.invalidate(itemsProvider);
      container.read(itemsProvider);
      gate.complete();
      await settle();
      expect(container.read(itemsProvider).hasValue, isTrue);
      expect(source.calls('loadItems'), 1);
    });

    test('a refresh waiting on a replaced one starts no load', () async {
      container.listen(itemsProvider, (_, __) {});
      await settle();
      final gate = source.holdNext('loadItems');
      final notifier = container.read(itemsProvider.notifier);
      final first = notifier.refresh();
      await settle();
      final second = notifier.refresh();

      container.invalidate(itemsProvider);
      container.read(itemsProvider);
      await settle();
      final before = source.calls('loadItems');
      container.read(itemsLoadingMoreProvider.notifier).state = true;

      gate.complete();
      await Future.wait([first, second]);
      expect(source.calls('loadItems'), before);
      expect(container.read(itemsLoadingMoreProvider), isTrue);
    });

    for (final fails in [false, true]) {
      test('a next page that ${fails ? 'fails' : 'returns'} after the switch '
          'leaves the new context loaded', () async {
        source.pageSize = 1;
        container.listen(itemsProvider, (_, __) {});
        await settle();
        final gate = source.holdNext('loadItems');
        final call = container.read(itemsProvider.notifier).loadMore();
        expect(container.read(itemsLoadingMoreProvider), isTrue);

        source.pageSize = 2;
        resetContextStateIn(container, defaultListId: source.defaultListId);
        await settle();
        final after = container.read(itemsProvider);
        expect(after.requireValue, hasLength(2));
        expect(container.read(itemsLoadingMoreProvider), isFalse);

        fails ? gate.completeError(StateError('refused')) : gate.complete();
        await call;
        expect(container.read(itemsProvider), same(after));

        await container.read(itemsProvider.notifier).loadMore();
        expect(container.read(itemsProvider).requireValue.length,
            greaterThan(2));
        await container.read(itemsProvider.notifier).refresh();
        expect(container.read(itemsProvider).requireValue, hasLength(2));
      });
    }

    test('an error as the first load starts does not fail the next', () async {
      var broken = true;
      final container = ProviderContainer(
        overrides: [
          dataSourceProvider.overrideWithValue(source),
          itemsLoadingMoreProvider.overrideWith(
            (ref) => broken ? throw StateError('broken') : false,
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(itemsProvider, (_, __) {});
      await settle();
      expect(container.read(itemsProvider).hasError, isTrue);

      broken = false;
      container.invalidate(itemsLoadingMoreProvider);
      await container.read(itemsProvider.notifier).refresh();
      expect(container.read(itemsProvider).requireValue, isNotEmpty);
    });
  });

  group('KanbanColumnNotifier', () {
    test('a load that returns after its column is gone caches nothing',
        () async {
      final gate = source.holdNext('loadItems');
      final column = container.listen(
          kanbanItemsProvider(source.defaultListId), (_, __) {});
      await settle();
      column.close();
      await settle();

      gate.complete();
      await settle();
      expect(container.read(itemCacheProvider), isEmpty);
      expect(container.read(itemToListIndexProvider), isEmpty);
    });

    for (final fails in [false, true]) {
      test('a refresh that ${fails ? 'fails' : 'returns'} after the switch '
          'leaves the new column alone', () async {
        final provider = kanbanItemsProvider(source.defaultListId);
        container.listen(provider, (_, __) {});
        await settle();
        final gate = source.holdNext('loadItems');
        final call = container.read(provider.notifier).refresh();
        container.invalidate(provider);
        await settle();
        final after = container.read(provider);
        expect(after.hasValue, isTrue);

        fails ? gate.completeError(StateError('refused')) : gate.complete();
        await call;
        expect(container.read(provider), same(after));
      });
    }

    test('a reorder refused after the switch leaves the new column alone',
        () async {
      final provider = kanbanItemsProvider(source.defaultListId);
      container.listen(provider, (_, __) {});
      await settle();
      final gate = source.holdNext('updateItemPosition');
      final call = container.read(provider.notifier).reorderItem(0, 2);
      container.invalidate(provider);
      await settle();
      final after = container.read(provider);

      gate.completeError(StateError('refused'));
      await call;
      expect(container.read(provider), same(after));
    });

    test('a refresh under way at a switch leaves no spinner', () async {
      final provider = kanbanItemsProvider(source.defaultListId);
      container.listen(provider, (_, __) {});
      await settle();
      final gate = source.holdNext('loadItems');
      final call = container.read(provider.notifier).refresh();
      container.read(contextVersion.notifier).state++;
      await settle();
      expect(container.read(provider).isLoading, isFalse);
      expect(container.read(provider).requireValue, isNotEmpty);
      gate.complete();
      await call;
      expect(container.read(provider).isLoading, isFalse);
    });

    for (final how in ['refreshed', 'invalidated']) {
      test('a column $how before the new lists are there waits for them',
          () async {
        final provider = kanbanItemsProvider('gone');
        container.listen(provider, (_, __) {});
        await settle();
        final gate = source.holdNext('loadLists');
        final before = source.calls('loadItems');
        container.read(contextVersion.notifier).state++;
        container.invalidate(listConfigsProvider);
        await settle();
        Future<void>? call;
        how == 'refreshed'
            ? call = container.read(provider.notifier).refresh()
            : container.invalidate(provider);
        await settle();
        expect(container.read(provider).isLoading, isTrue);
        gate.complete();
        await call;
        await settle();
        expect(container.read(provider).requireValue, isEmpty);
        expect(container.read(provider).isLoading, isFalse);
        expect(source.calls('loadItems'), before);
      });
    }

    test('a column waits for lists that fail, and loads when they come',
        () async {
      final provider = kanbanItemsProvider(source.defaultListId);
      container.listen(provider, (_, __) {});
      await settle();
      final before = source.calls('loadItems');
      final gate = source.holdNext('loadLists');
      container.read(contextVersion.notifier).state++;
      await settle();
      gate.completeError(StateError('refused'));
      await settle();
      expect(container.read(provider).isLoading, isTrue);
      expect(container.read(provider).value, isEmpty);
      expect(source.calls('loadItems'), before);
      await container.read(listConfigsProvider.notifier).refresh();
      await settle();
      expect(container.read(provider).requireValue, isNotEmpty);
    });

    test('a refresh called on a column that is gone caches nothing', () async {
      final provider = kanbanItemsProvider(source.defaultListId);
      final column = container.listen(provider, (_, __) {});
      await settle();
      final notifier = container.read(provider.notifier);
      column.close();
      await settle();
      container.read(itemCacheProvider.notifier).state = {};

      await notifier.refresh();
      expect(container.read(itemCacheProvider), isEmpty);
    });
  });

  group('shownListCountsProvider', () {
    test('has none of the old context when first read after the switch',
        () async {
      container.listen(listCountsProvider, (_, __) {});
      await settle();
      final old = container.read(listCountsProvider).requireValue;
      expect(old, isNotEmpty);

      final gate = source.holdNext('getStatus');
      container.read(contextVersion.notifier).state++;
      container.invalidate(listCountsProvider);
      await settle();
      expect(container.read(listCountsProvider).value, same(old));
      expect(container.read(shownListCountsProvider), isEmpty);

      gate.complete();
      await settle();
      expect(container.read(shownListCountsProvider), old);
    });

    test("shows what an app's own listCountsProvider returns", () async {
      final app = ProviderContainer(overrides: [
        listCountsProvider.overrideWith((ref) async => {'list': 7}),
      ]);
      addTearDown(app.dispose);
      app.listen(shownListCountsProvider, (_, __) {});
      await settle();
      expect(app.read(shownListCountsProvider), {'list': 7});
      app.read(contextVersion.notifier).state++;
      expect(app.read(shownListCountsProvider), {'list': 7});
    });

    testWidgets("the screen shows an app's own counts from a nested scope",
        (tester) async {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ProviderScope(
          overrides: [
            listCountsProvider.overrideWith(
              (ref) async => {source.defaultListId: 77},
            ),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      ));
      await tester.pumpAndSettle();
      tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
      await tester.pumpAndSettle();
      expect(find.textContaining('(77)'), findsOneWidget);
    });
  });

  // The real screen, showing the board, in each of the two ways contexts can
  // name their lists.
  group('HomeScreen on the board', () {
    for (final sharedIds in [false, true]) {
      final ids = sharedIds ? 'the same list ids' : 'list ids of their own';

      Future<(_TwoContexts, ProviderContainer, WidgetRef)> showBoard(
          WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({'view_mode': 'kanban'});
        final contexts = _TwoContexts(
          await SharedPreferences.getInstance(),
          sharedIds: sharedIds,
        );
        final container = ProviderContainer(
          overrides: [dataSourceProvider.overrideWithValue(contexts)],
        );
        addTearDown(container.dispose);
        late WidgetRef widgetRef;
        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: Consumer(builder: (_, ref, __) {
            widgetRef = ref;
            return const MaterialApp(home: HomeScreen());
          }),
        ));
        await tester.pumpAndSettle();
        expect(find.byType(KanbanBoard), findsOneWidget);
        expect(find.text('Item of a'), findsWidgets);
        return (contexts, container, widgetRef);
      }

      testWidgets('a switch between contexts with $ids', (tester) async {
        final (contexts, container, widgetRef) = await showBoard(tester);

        // A load of the board is in flight when the context is switched, and
        // returns before the next frame.
        final listId = contexts.defaultListId;
        final gate = contexts.holdNext('loadItems');
        final refresh =
            container.read(kanbanItemsProvider(listId).notifier).refresh();
        await contexts.switchContext('b');
        contexts.requests.clear();
        resetContextState(widgetRef, defaultListId: contexts.defaultListId);
        gate.complete();
        await refresh;
        expect(container.read(itemCacheProvider), isEmpty);
        expect(container.read(itemToListIndexProvider), isEmpty);

        await tester.pumpAndSettle();
        expect(find.text('Item of b'), findsWidgets);
        expect(find.text('Item of a'), findsNothing);
        expect(container.read(itemCacheProvider).keys, everyElement('item-b'));
        // Only the new context's lists were asked for.
        expect(contexts.requests, isNotEmpty);
        expect(contexts.requests, everyElement(isIn(contexts.listIds)));
      });

      for (final readAtOnce in [false, true]) {
        testWidgets(
            'a switch that the board stays through, with $ids'
            '${readAtOnce ? ', and its lists read at once' : ''}',
            (tester) async {
          final (contexts, container, widgetRef) = await showBoard(tester);
          final oldId = contexts.defaultListId;
          final old =
              container.listen(kanbanItemsProvider(oldId), (_, __) {});
          final shown = <String>{};
          await contexts.switchContext('b');
          contexts.requests.clear();
          resetContextState(widgetRef, defaultListId: contexts.defaultListId);
          // The lists are there before the next frame, so the board never goes.
          if (readAtOnce) {
            container.read(listConfigsProvider);
            await tester.idle();
          }
          for (var i = 0; i < 10; i++) {
            await tester.pump();
            if (readAtOnce) expect(find.byType(KanbanBoard), findsOneWidget);
            for (final text in tester.widgetList<Text>(find.byType(Text))) {
              shown.add(text.data ?? '');
            }
          }
          await tester.pumpAndSettle();
          expect(shown, isNot(contains('Item of a')));
          expect(find.text('Item of b'), findsNWidgets(2));
          expect(contexts.requests, isNotEmpty);
          expect(contexts.requests, everyElement(isIn(contexts.listIds)));
          expect(container.read(itemCacheProvider).keys, ['item-b']);
          // One that something else keeps
          expect(old.read().requireValue, hasLength(sharedIds ? 1 : 0));

          // Nor does a later load of it ask for a list that is not there.
          contexts.requests.clear();
          final provider = kanbanItemsProvider(oldId);
          container.invalidate(provider);
          await tester.pumpAndSettle();
          await container.read(provider.notifier).refresh();
          await tester.pumpAndSettle();
          expect(old.read().requireValue, hasLength(sharedIds ? 1 : 0));
          expect(contexts.requests, hasLength(sharedIds ? 2 : 0));
        });
      }

      testWidgets('a move that finishes after a switch, with $ids',
          (tester) async {
        final (contexts, container, widgetRef) = await showBoard(tester);
        final [from, to] = contexts.listIds;
        final gate = contexts.holdNext('moveItem');
        tester
            .widget<KanbanCard>(find.byType(KanbanCard).first)
            .onMove!('item-a', from, to);
        await contexts.switchContext('b');
        contexts.requests.clear();
        resetContextState(widgetRef, defaultListId: contexts.defaultListId);

        // It returns before the board has left the screen.
        gate.complete();
        await tester.idle();
        final column = container.read(kanbanItemsProvider(from));
        expect(column.isLoading, isTrue);
        expect(column.value, isEmpty);
        await tester.pumpAndSettle();
        expect(find.text('Item of b'), findsNWidgets(2));
        expect(contexts.requests, everyElement(isIn(contexts.listIds)));
        expect(find.text('Undo'), findsNothing);
      });

      testWidgets('a move with no switch, with $ids', (tester) async {
        final (contexts, container, _) = await showBoard(tester);
        final [from, to] = contexts.listIds;
        tester
            .widget<KanbanCard>(find.byType(KanbanCard).first)
            .onMove!('item-a', from, to);
        await tester.pump();
        await tester.pump();
        expect(container.read(kanbanItemsProvider(from)).requireValue, isEmpty);
        expect(find.text('Undo'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 6));
      });
    }
  });
}

/// A source with two contexts, each with two lists of one item, that records
/// the lists it was asked for.
class _TwoContexts extends GatedDataSource implements MultiContextDataSource {
  _TwoContexts(super.prefs, {required this.sharedIds});

  final bool sharedIds;
  final requests = <String>[];
  String _context = 'a';

  List<String> get listIds =>
      [for (final n in [1, 2]) sharedIds ? 'list-$n' : '$_context-list-$n'];

  @override
  String get defaultListId => listIds.first;

  @override
  DataContext get currentContext => DataContext(id: _context, name: _context);

  @override
  Future<List<DataContext>> loadContexts() async => [currentContext];

  @override
  Future<void> switchContext(String contextId) async => _context = contextId;

  @override
  Future<List<ListConfig>> loadLists() async => [
        for (final id in listIds)
          ListConfig(uuid: id, name: id, swipeActions: {}, buttons: {}),
      ];

  @override
  Future<Map<String, dynamic>> getStatus() async => {};

  @override
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  }) async {
    requests.add(listId);
    final item = Item(
      id: 'item-$_context',
      title: 'Item of $_context',
      subtitle: '',
      status: 'Open',
    );
    await super.loadItems(listId: listId);
    return ItemsPage(items: [item], totalCount: 1);
  }
}
