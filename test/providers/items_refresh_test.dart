import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/providers/navigation_provider.dart';

import '../support/gated_data_source.dart';

/// Refreshes of the list view that are asked for while it loads.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;
  late ItemsNotifier items;
  late String first;
  late String second;

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 20));

  Iterable<String> shown() =>
      container.read(itemsProvider).requireValue.map((i) => i.id);

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
    final lists = (await source.loadLists()).map((c) => c.uuid).toList();
    [first, second] = lists.sublist(0, 2);
  });

  Future<void> open(String listId) async {
    container.read(currentListIdProvider.notifier).state = listId;
    container.listen(itemsProvider, (_, __) {});
    await settle();
    items = container.read(itemsProvider.notifier);
  }

  /// Moves item 1 on the server alone, as another device would.
  Future<void> moveElsewhere() => source.moveItem(
      itemId: '1', fromListId: first, targetListId: second);

  test('an older answer never takes the place of a newer one', () async {
    await open(second);
    final underWay = source.holdNextAnswer();
    items.refresh();
    await settle();
    final next = source.holdNextAnswer();
    final last = source.holdNextAnswer();
    items.refresh();
    items.refresh();
    underWay.complete();
    await settle();

    await moveElsewhere();
    items.refresh();
    // The later one first.
    last.complete();
    await settle();
    next.complete();
    await settle();
    expect(shown(), contains('1'));
  });

  group('a next page', () {
    Future<void> openPaged() async {
      source.pageSize = 1;
      await open(first);
      await items.loadMore();
      expect(shown(), ['1', '2']);
    }

    Future<void> hideAll(bool isHidden) async {
      for (final list in await source.loadLists()) {
        await source.updateList(list.uuid, list.copyWith(isHidden: isHidden));
      }
      await container.read(listConfigsProvider.notifier).refresh();
      await settle();
    }

    for (final pageFirst in [true, false]) {
      test('asked for during a reload that ends '
          '${pageFirst ? 'after' : 'before'} it leaves no gap', () async {
        await openPaged();
        final reload = source.holdNextAnswer();
        items.refresh();
        await settle();
        final page = source.holdNextAnswer();
        items.loadMore();
        await settle();
        for (final gate in pageFirst ? [page, reload] : [reload, page]) {
          gate.complete();
          await settle();
        }
        expect(shown(), ['1']);
        expect(container.read(itemsLoadingMoreProvider), isFalse);

        await items.loadMore();
        await items.loadMore();
        expect(shown(), ['1', '2', '3']);
      });
    }

    test('asked for as a refresh is, is not asked for', () async {
      await openPaged();
      final loads = source.calls('loadItems');
      items.refresh();
      items.loadMore();
      await settle();
      expect(source.calls('loadItems'), loads + 1);
      expect(shown(), ['1']);
    });

    test('can be asked for after a reload that failed', () async {
      await openPaged();
      final gate = source.holdNext('loadItems');
      final reload = items.refresh();
      await settle();
      gate.completeError(StateError('refused'));
      await reload;
      expect(container.read(itemsProvider).hasError, isTrue);
      await items.refresh();
      await items.loadMore();
      expect(shown(), ['1', '2']);
    });

    for (final what in ['list', 'search']) {
      test('goes on from a linked card after another $what failed to load',
          () async {
        source.pageSize = 1;
        for (final list in await source.loadLists()) {
          await source.updateList(list.uuid, list.copyWith(sortMode: 'manual'));
        }
        if (what == 'search') {
          container.read(searchQueryProvider.notifier).state = 'Task';
        }
        await open(first);
        expect(container.read(itemsHasMoreProvider), isTrue);
        final listId = what == 'list' ? second : first;
        container.read(currentListIdProvider.notifier).state = listId;
        container.read(searchQueryProvider.notifier).state = null;
        final all = (await source.loadItems(listId: listId)).totalCount;
        final gate = source.holdNext('loadItems');
        final reload = items.refresh();
        await settle();
        gate.completeError(StateError('refused'));
        await reload;
        final linked = await source.loadItemDetail('5');
        items.injectItem(linked);
        // No page has given the place of any card yet, so none can be dragged.
        expect(items.holdsManualOrderOf(listId), isFalse);

        for (var i = 0; i < all; i++) {
          await items.loadMore();
          expect(source.lastSearch, isNull);
        }
        source.pageSize = null;
        final inList =
            (await source.loadItems(listId: listId)).items.map((i) => i.id);
        expect(inList, hasLength(all));
        expect(shown(), unorderedEquals({'5', ...inList}));
        expect(items.holdsManualOrderOf(listId), isTrue);
      });
    }

    test('from before a reload leaves the spinner of a newer one', () async {
      await openPaged();
      final old = source.holdNextAnswer();
      items.loadMore();
      await settle();
      await items.refresh();
      final newer = source.holdNextAnswer();
      items.loadMore();
      await settle();
      expect(container.read(itemsLoadingMoreProvider), isTrue);

      old.complete();
      await settle();
      expect(container.read(itemsLoadingMoreProvider), isTrue);
      final loads = source.calls('loadItems');
      items.loadMore();
      expect(source.calls('loadItems'), loads);

      newer.complete();
      await settle();
      expect(container.read(itemsLoadingMoreProvider), isFalse);
      expect(shown(), ['1', '2']);
    });

    test('goes on in the order of the cards held', () async {
      await openPaged();
      final config = (await source.loadLists()).first;
      await source.updateList(first, config.copyWith(sortMode: 'dateDescending'));
      await container.read(listConfigsProvider.notifier).refresh();
      await settle();
      expect(container.read(currentListConfigProvider)!.sortMode,
          'dateDescending');
      await items.loadMore();
      expect(shown(), ['1', '2', '3']);
    });

    test('under way when the last list is hidden leaves no spinner', () async {
      await openPaged();
      final gate = source.holdNextAnswer();
      items.loadMore();
      await settle();
      await hideAll(true);
      expect(shown(), isEmpty);
      expect(container.read(itemsLoadingMoreProvider), isFalse);

      gate.complete();
      await settle();
      expect(shown(), isEmpty);
      await hideAll(false);
      expect(shown(), ['1']);
      await items.loadMore();
      expect(shown(), ['1', '2']);
    });
  });

  test('refreshes that wait on one load share the next', () async {
    await open(second);
    final underWay = source.holdNextAnswer();
    items.refresh();
    await settle();
    final loads = source.calls('loadItems');
    final next = source.holdNextAnswer();
    final seen = <Iterable<String>>[];
    items.refresh().then((_) => seen.add(shown()));
    await moveElsewhere();
    items.refresh().then((_) => seen.add(shown()));

    underWay.complete();
    await settle();
    expect(seen, isEmpty);
    next.complete();
    await settle();
    expect(seen, [contains('1'), contains('1')]);
    expect(source.calls('loadItems'), loads + 1);
  });

  test('a refresh asked for once a load has started gets one of its own',
      () async {
    await open(second);
    final started = source.holdNextAnswer();
    items.refresh();
    await settle();
    await moveElsewhere();
    Iterable<String>? seen;
    items.refresh().then((_) => seen = shown());
    started.complete();
    await settle();
    expect(seen, contains('1'));
  });

  test('a refresh from a listener of a load that starts waits for it',
      () async {
    await open(second);
    container.read(itemsLoadingMoreProvider.notifier).state = true;
    var asked = false;
    container.listen(itemsLoadingMoreProvider, (_, more) {
      if (more || asked) return;
      asked = true;
      items.refresh();
    });
    final loads = source.calls('loadItems');
    final gate = source.holdNextAnswer();
    items.refresh();
    await settle();
    expect(asked, isTrue);
    expect(source.calls('loadItems'), loads + 1);
    gate.complete();
    await settle();
    expect(source.calls('loadItems'), loads + 2);
  });

  test('a refresh during the very first load waits for it', () async {
    container.read(currentListIdProvider.notifier).state = second;
    final gate = source.holdNextAnswer();
    container.listen(itemsProvider, (_, __) {});
    await settle();
    final loads = source.calls('loadItems');
    container.read(itemsProvider.notifier).refresh();
    await settle();
    expect(source.calls('loadItems'), loads);
    gate.complete();
    await settle();
    expect(source.calls('loadItems'), loads + 1);
  });

  test('a load that fails does not stop the next', () async {
    await open(second);
    final gate = source.holdNextAnswer();
    items.refresh();
    await settle();
    final next = items.refresh();
    gate.completeError(StateError('refused'));
    await next;
    expect(container.read(itemsProvider).hasError, isFalse);
    expect(shown(), isNotEmpty);
  });

  for (final reloading in [true, false]) {
    testWidgets(
        'a link to a card ${reloading ? 'while the list reloads ' : ''}'
        'waits for the list it is in', (tester) async {
      late WidgetRef ref;
      container.read(currentListIdProvider.notifier).state = first;
      container.listen(itemsProvider, (_, __) {});
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: Consumer(builder: (_, widgetRef, __) {
          ref = widgetRef;
          return const SizedBox();
        }),
      ));
      await tester.pumpAndSettle();
      items = container.read(itemsProvider.notifier);
      final target = (await source.loadItems(listId: second)).items.first.id;
      expect(shown(), isNot(contains(target)));

      final underWay = source.holdNextAnswer();
      if (reloading) {
        items.refresh();
        await tester.pump();
        items.refresh();
      }
      final ofSecond = source.holdNextAnswer();
      Iterable<String>? atScroll;
      container.listen(pendingScrollItemIdProvider, (_, id) {
        if (id != null) atScroll = shown().toList();
      });
      navigateToItem(ref, second, target);
      items.refresh();
      await tester.pump();
      underWay.complete();
      if (reloading) {
        await tester.pump();
        expect(atScroll, isNull);
      }
      ofSecond.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      final inSecond =
          (await source.loadItems(listId: second)).items.map((i) => i.id);
      expect(atScroll, inSecond);
      expect(shown(), inSecond);
    });
  }
}
