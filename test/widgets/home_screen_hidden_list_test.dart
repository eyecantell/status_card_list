import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/providers/navigation_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';
import 'package:status_card_list/status_card_list.dart';

import '../support/gated_data_source.dart';

const _review = '550e8400-e29b-41d4-a716-446655440000';
const _saved = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11';
const _trash = 'c9e2e8b7-1c4d-4f2a-8b5e-7d9f3c6a2b4e';
const _inSaved = 'Client Meeting Notes';

/// The real screen where the current list is hidden or not there.
void main() {
  late _Source source;
  late ProviderContainer container;
  late WidgetRef ref;
  final unavailable = find.text('This item is no longer available.');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    source = _Source(await SharedPreferences.getInstance());
    await source.initialize();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> show(WidgetTester tester, {bool settle = true}) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Consumer(builder: (_, widgetRef, __) {
          ref = widgetRef;
          return HomeScreen(
            cardListConfig: CardListConfig(
              // An app that leaves the choice of the new list to the engine
              onCreateList: () => container
                  .read(listConfigsProvider.notifier)
                  .createConfig(name: 'Made now'),
            ),
          );
        }),
      ),
    ));
    if (settle) await tester.pumpAndSettle();
  }

  String current() => container.read(currentListIdProvider);

  List<String> cards(WidgetTester tester) => [
        for (final card in tester.widgetList<StatusCard>(
          find.byType(StatusCard),
        ))
          card.item.title,
      ];

  void expectSaved(WidgetTester tester) {
    expect(container.read(currentListConfigProvider)?.uuid, _saved);
    expect(current(), _saved);
    expect(find.text('Saved'), findsOneWidget);
    expect(cards(tester), [_inSaved]);
  }

  testWidgets('the first visible list is shown with its own cards',
      (tester) async {
    source.hidden.add(_review);
    await show(tester);
    expectSaved(tester);
    expect(source.loaded, [_saved]);
  });

  testWidgets('a move, a drag and a sort order act on the list shown',
      (tester) async {
    source.hidden.add(_review);
    await show(tester);
    // A drag needs the manual order
    await tester.tap(find.byTooltip('Sort order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual').last);
    await tester.pumpAndSettle();
    source.changed.clear();
    final list = tester.widget<StatusCardList>(find.byType(StatusCardList));
    list.onReorder(0, 1);
    await tester.pumpAndSettle();
    expect(source.changed, ['position $_saved']);

    source.changed.clear();
    await tester.tap(find.byTooltip('Sort order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title').last);
    await tester.pumpAndSettle();
    expect(source.changed, ['fields $_saved']);

    source.changed.clear();
    final item = tester.widget<StatusCard>(find.byType(StatusCard)).item;
    await list.onStatusChanged(item, _trash);
    await tester.pumpAndSettle();
    expect(source.changed, ['move $_saved']);
  });

  for (final (name, act) in <(String, Future<void> Function())>[
    (
      'is deleted',
      () => container.read(listConfigsProvider.notifier).deleteConfig(_review),
    ),
    (
      'is hidden at the next load of the lists',
      () {
        source.hidden.add(_review);
        return container.read(listConfigsProvider.notifier).refresh();
      },
    ),
    (
      'is set to a hidden one',
      () async {
        source.hidden.add(_trash);
        await container.read(listConfigsProvider.notifier).refresh();
        container.read(currentListIdProvider.notifier).state = _saved;
        await container.read(itemsProvider.notifier).refresh();
        source.hidden.add(_review);
        await container.read(listConfigsProvider.notifier).refresh();
        container.read(currentListIdProvider.notifier).state = _trash;
      },
    ),
  ]) {
    testWidgets('where the current list $name, the first visible one is shown',
        (tester) async {
      await show(tester);
      expect(current(), _review);
      await act();
      await tester.pumpAndSettle();
      expectSaved(tester);
    });
  }

  test('a first load after the lists goes to the list that is shown', () async {
    source.hidden.add(_review);
    container.read(listConfigsProvider);
    await pumpEventQueue();
    expect(current(), _review);
    container.read(itemsProvider);
    await pumpEventQueue();
    expect(current(), _saved);
    expect(container.read(itemsProvider).valueOrNull?.single.title, _inSaved);
  });

  for (final gone in [false, true]) {
    testWidgets(
        'a list made where ${gone ? 'there are none' : 'all are hidden'} is '
        'shown with its own cards', (tester) async {
      if (gone) {
        for (final id in [_review, _saved, _trash]) {
          await source.deleteList(id);
        }
      } else {
        source.hidden.addAll([_review, _saved, _trash]);
      }
      await show(tester);
      expect(
        find.text(gone
            ? 'No lists available for this company.'
            : 'All lists of this company are hidden.'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New list'));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(cards(tester), isEmpty);
      }
      await tester.pumpAndSettle();
      expect(container.read(currentListConfigProvider)?.name, 'Made now');
      expect(current(), container.read(currentListConfigProvider)?.uuid);
      expect(source.loaded.last, current());
      expect(cards(tester), isEmpty);
    });
  }

  for (final gone in [false, true]) {
    for (final loading in [false, true]) {
      testWidgets(
          'cards ${loading ? 'on their way' : 'on screen'} when the last list '
          'is ${gone ? 'deleted' : 'hidden'} are not shown under a new one',
          (tester) async {
        final lists = container.read(listConfigsProvider.notifier);
        await show(tester);
        expect(cards(tester), hasLength(3));
        // Another page to come, as after a longer list
        container.read(itemsHasMoreProvider.notifier).state = true;
        final answer = loading ? source.holdNextAnswer() : null;
        if (loading) {
          unawaited(container.read(itemsProvider.notifier).refresh());
          await tester.pump();
        }
        if (gone) {
          for (final id in [_saved, _trash, _review]) {
            await lists.deleteConfig(id);
          }
        } else {
          source.hidden.addAll([_review, _saved, _trash]);
          await lists.refresh();
        }
        await tester.pumpAndSettle();
        expect(container.read(itemsProvider).valueOrNull, isEmpty);
        expect(container.read(itemsTotalCountProvider), 0);
        expect(container.read(itemsHasMoreProvider), isFalse);

        final made = source.holdNext('loadItems');
        await lists.createConfig(name: 'Made now');
        await tester.pumpAndSettle();
        expect(find.text('Made now'), findsOneWidget);
        expect(cards(tester), isEmpty);
        answer?.complete();
        await tester.pumpAndSettle();
        expect(cards(tester), isEmpty);
        made.complete();
        await tester.pumpAndSettle();
        expect(current(), container.read(currentListConfigProvider)?.uuid);
        expect(source.loaded.last, current());
        expect(cards(tester), isEmpty);
      });
    }
  }

  for (final shownBefore in [false, true]) {
    testWidgets(
        'the current list has its cards when it is no longer hidden'
        '${shownBefore ? ', as before' : ''}', (tester) async {
      final all = [_review, _saved, _trash];
      if (!shownBefore) source.hidden.addAll(all);
      await show(tester);
      if (shownBefore) {
        source.hidden.addAll(all);
        await container.read(listConfigsProvider.notifier).refresh();
        await tester.pumpAndSettle();
      }
      expect(cards(tester), isEmpty);
      source.hidden.clear();
      await container.read(listConfigsProvider.notifier).refresh();
      await tester.pumpAndSettle();
      expect(current(), _review);
      expect(cards(tester), hasLength(3));
    });
  }

  testWidgets('a current list hidden twice within a frame is not shown',
      (tester) async {
    final lists = container.read(listConfigsProvider.notifier);
    await show(tester);
    source.hidden.add(_review);
    await lists.refresh();
    await tester.pump();
    expect(current(), _saved);
    source.hidden
      ..clear()
      ..add(_saved);
    await lists.refresh();
    await tester.pumpAndSettle();
    expect(container.read(currentListConfigProvider)?.uuid, _review);
    expect(current(), _review);
    expect(cards(tester), hasLength(3));
  });

  test('a load that fails once all lists are hidden is not an error', () async {
    container.listen(itemsProvider, (_, __) {});
    await container.read(itemsProvider.notifier).refresh();
    final answer = source.holdNextAnswer();
    final load = container.read(itemsProvider.notifier).refresh();
    await pumpEventQueue();
    source.hidden.addAll([_review, _saved, _trash]);
    await container.read(listConfigsProvider.notifier).refresh();
    await pumpEventQueue();
    answer.completeError(StateError('refused'));
    await load;
    expect(container.read(itemsProvider).hasError, isFalse);
    expect(container.read(itemsProvider).valueOrNull, isEmpty);
  });

  test('a new load where all lists are hidden is not an error', () async {
    await container.read(itemsProvider.notifier).refresh();
    expect(container.read(itemsTotalCountProvider), 3);
    source.hidden.addAll([_review, _saved, _trash]);
    await container.read(listConfigsProvider.notifier).refresh();
    container.invalidate(itemsProvider);
    container.read(itemsProvider);
    await pumpEventQueue();
    expect(container.read(itemsProvider).valueOrNull, isEmpty);
    expect(container.read(itemsTotalCountProvider), 0);
  });

  test('a list set just as the first load starts is kept', () async {
    source.hidden.add(_review);
    container.read(listConfigsProvider);
    await pumpEventQueue();
    container.read(itemsProvider);
    container.read(currentListIdProvider.notifier).state = _trash;
    await pumpEventQueue();
    expect(current(), _trash);
    expect(source.loaded, [_trash]);
  });

  for (final target in [_trash, 'gone']) {
    testWidgets(
        'a link to an item whose list is ${target == _trash ? 'hidden' : target} '
        'leaves the screen as it is', (tester) async {
      source.hidden.add(_trash);
      await show(tester);
      final before = cards(tester);
      final loads = source.loaded.length;
      final list = tester.widget<StatusCardList>(find.byType(StatusCardList));
      list.onNavigateToItem(target, '4');
      await tester.pump();
      expect(find.textContaining('Navigated'), findsNothing);
      await tester.pumpAndSettle();
      expect(unavailable, findsOneWidget);
      expect(current(), _review);
      expect(cards(tester), before);
      expect(source.loaded.length, loads);
      expect(source.calls('loadItemDetail'), 0);
      expect(container.read(expandedItemIdProvider), isNull);
      expect(container.read(navigatedItemIdProvider), isNull);
    });
  }

  testWidgets('a link to an item in a visible list still opens it',
      (tester) async {
    source.hidden.add(_trash);
    await show(tester);
    final list = tester.widget<StatusCardList>(find.byType(StatusCardList));
    final id = (await source.loadItems(listId: _saved)).items.single.id;
    list.onNavigateToItem(_saved, id);
    await tester.pump();
    expect(find.text('Navigated to Saved'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(unavailable, findsNothing);
    expect(container.read(expandedItemIdProvider), id);
    expectSaved(tester);
  });

  testWidgets('a link followed before the lists are there is not put elsewhere',
      (tester) async {
    source.hidden.add(_trash);
    final gate = source.holdNext('loadLists');
    await show(tester, settle: false);
    final id = (await source.loadItems(listId: _saved)).items.single.id;
    unawaited(navigateToItem(ref, _trash, id));
    await tester.pump();
    expect(unavailable, findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(unavailable, findsOneWidget);
    expect(current(), _review);
    expect(cards(tester), isNot(contains(_inSaved)));
    expect(container.read(expandedItemIdProvider), isNull);
    expect(container.read(navigatedItemIdProvider), isNull);
  });

  testWidgets('a list chosen while a linked item loads does not get that item',
      (tester) async {
    await show(tester);
    final id = (await source.loadItems(listId: _saved)).items.single.id;
    final gate = source.holdNext('loadItemDetail');
    unawaited(navigateToItem(ref, _saved, id));
    await tester.pump();
    await tester.pump();
    expect(source.calls('loadItemDetail'), 1);
    container.read(currentListIdProvider.notifier).state = _review;
    unawaited(container.read(itemsProvider.notifier).refresh());
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(cards(tester), isNot(contains(_inSaved)));
    expect(unavailable, findsNothing);
  });
}

class _Source extends GatedDataSource {
  _Source(super.prefs);

  final hidden = <String>{};

  /// The lists whose items were asked for.
  final loaded = <String>[];

  /// What was changed, and of which list.
  final changed = <String>[];

  @override
  Future<List<ListConfig>> loadLists() async => [
        for (final list in await super.loadLists())
          list.copyWith(isHidden: hidden.contains(list.uuid)),
      ];

  @override
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  }) async {
    loaded.add(listId);
    final page = await super.loadItems(listId: listId, sortMode: sortMode);
    return ItemsPage(
      // As from a server: the detail is asked for when a card is opened.
      items: [for (final item in page.items) item.copyWith(html: null)],
      totalCount: page.totalCount,
      hasMore: page.hasMore,
      offset: page.offset,
    );
  }

  @override
  Future<void> updateItemPosition({
    required String listId,
    required String itemId,
    required int newPosition,
  }) {
    changed.add('position $listId');
    return super.updateItemPosition(
      listId: listId,
      itemId: itemId,
      newPosition: newPosition,
    );
  }

  @override
  Future<void> updateListFields(
    String listId,
    ListConfig config,
    Set<String> fields,
  ) {
    changed.add('fields $listId');
    return super.updateListFields(listId, config, fields);
  }

  @override
  Future<bool> moveItem({
    required String itemId,
    required String fromListId,
    required String targetListId,
  }) {
    changed.add('move $fromListId');
    return super.moveItem(
      itemId: itemId,
      fromListId: fromListId,
      targetListId: targetListId,
    );
  }
}
