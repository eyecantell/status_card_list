import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/actions_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';

import '../support/gated_data_source.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

/// What a column does when no context switch comes between.
/// context_switch_test.dart has the rest.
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

  group('KanbanColumnNotifier', () {
    List<String> ids() => container
        .read(kanbanItemsProvider(source.defaultListId))
        .requireValue
        .map((i) => i.id)
        .toList();

    KanbanColumnNotifier notifier() =>
        container.read(kanbanItemsProvider(source.defaultListId).notifier);

    setUp(() async {
      container.listen(kanbanItemsProvider(source.defaultListId), (_, __) {});
      await settle();
    });

    test('a load fills the column and the shared caches', () {
      expect(ids(), ['1', '2', '3']);
      expect(container.read(itemCacheProvider).keys, ids());
      expect(container.read(itemToListIndexProvider),
          {for (final id in ids()) id: source.defaultListId});
    });

    test('a refresh shows what the source has now', () async {
      await source.updateItemPosition(
          listId: source.defaultListId, itemId: '3', newPosition: 0);
      await notifier().refresh();
      expect(ids(), ['3', '1', '2']);
    });

    test('a refresh that fails shows its error', () async {
      source.holdNext('loadItems').completeError(StateError('refused'));
      await notifier().refresh();
      expect(container.read(kanbanItemsProvider(source.defaultListId)).hasError,
          isTrue);
    });

    test('a reorder is kept, and the list view loads again', () async {
      container.listen(itemsProvider, (_, __) {});
      await settle();
      final before = source.calls('loadItems');
      expect(await notifier().reorderItem(0, 3), isTrue);
      await settle();
      expect(ids(), ['2', '3', '1']);
      expect(source.calls('loadItems'), before + 1);
    });

    test('a reorder that is refused is put back', () async {
      source.holdNext('updateItemPosition').completeError(StateError('no'));
      expect(await notifier().reorderItem(0, 3), isFalse);
      expect(ids(), ['1', '2', '3']);
    });

    // Each: the places asked for, in order, as (from, to, whether it is saved),
    // then the card that leaves the column, and what is left.
    for (final (drags, leaves, left) in [
      ([(0, 3, false)], '1', ['2', '3']),
      ([(0, 3, false)], '3', ['1', '2']),
      ([(1, 3, false)], '1', ['2', '3']),
      // 1 to the end, then 2 to the end
      ([(0, 3, false), (0, 3, false)], null, ['1', '2', '3']),
      ([(0, 3, true), (0, 3, false)], null, ['2', '3', '1']),
      ([(0, 3, false), (0, 3, true)], null, ['1', '3', '2']),
      // 1 to the end, then to the middle
      ([(0, 3, false), (2, 1, false)], null, ['1', '2', '3']),
      ([(0, 3, false), (2, 1, true)], null, ['2', '1', '3']),
      // 1 to the end, 3 to the end, and 1 to the end again
      ([(0, 3, true), (1, 3, true), (1, 3, false)], null, ['2', '1', '3']),
    ]) {
      for (final reversed in [false, if (drags.length > 1) true]) {
        test(
            'places $drags${leaves == null ? '' : ', while $leaves leaves,'} '
            'answered ${reversed ? 'last first' : 'in order'} leave $left',
            () async {
          final answers = <Future<void> Function()>[];
          for (final (from, to, saved) in drags) {
            final gate = source.holdNext('updateItemPosition');
            final call = notifier().reorderItem(from, to);
            answers.add(() async {
              saved ? gate.complete() : gate.completeError(StateError('no'));
              expect(await call, saved);
            });
          }
          if (leaves != null) notifier().removeItem(leaves);
          for (final answer in reversed ? answers.reversed : answers) {
            await answer();
          }
          expect(ids(), left);

          // Nothing of it is left for the next one.
          source.holdNext('updateItemPosition').completeError(StateError('no'));
          expect(await notifier().reorderItem(0, 2), isFalse);
          expect(ids(), left);
        });
      }
    }

    test('a place after a card has left is kept when one before it is refused',
        () async {
      final gate = source.holdNext('updateItemPosition');
      final refused = notifier().reorderItem(2, 0);
      expect(ids(), ['3', '1', '2']);
      notifier().removeItem('1');
      expect(await notifier().reorderItem(0, 2), isTrue);
      gate.completeError(StateError('no'));
      expect(await refused, isFalse);
      expect(ids(), ['2', '3']);
    });

    test('a place asked for during a load, and refused after, leaves the load '
        'alone', () async {
      final provider = kanbanItemsProvider(source.defaultListId);
      notifier().removeItem('3');
      final load = source.holdNext('loadItems');
      container.invalidate(provider);
      await settle();
      expect(ids(), ['1', '2']);
      final gate = source.holdNext('updateItemPosition');
      final call = notifier().reorderItem(0, 2);
      load.complete();
      await settle();
      expect(ids(), ['1', '2', '3']);
      gate.completeError(StateError('no'));
      expect(await call, isFalse);
      expect(ids(), ['1', '2', '3']);
    });

    for (final loaded in [false, true]) {
      test(
          'a place refused ${loaded ? 'after' : 'during'} a refresh leaves it '
          'alone', () async {
        final gate = source.holdNext('updateItemPosition');
        final call = notifier().reorderItem(0, 3);
        // Another session's change
        await source.moveItem(
          itemId: '2',
          fromListId: source.defaultListId,
          targetListId: 'elsewhere',
        );
        final load = source.holdNext('loadItems');
        final refresh = notifier().refresh();
        if (loaded) {
          load.complete();
          await refresh;
        }
        gate.completeError(StateError('no'));
        expect(await call, isFalse);
        final provider = kanbanItemsProvider(source.defaultListId);
        expect(container.read(provider).isLoading, !loaded);
        if (!loaded) {
          load.complete();
          await refresh;
        }
        expect(ids(), ['1', '3']);
      });
    }
  });

  test('a move that finishes while its column loads loads the column again',
      () async {
    final lists = (await source.loadLists()).map((c) => c.uuid).toList();
    final gate = source.holdNext('loadItems');
    container.listen(kanbanItemsProvider(lists[0]), (_, __) {});
    container.listen(kanbanItemsProvider(lists[1]), (_, __) {});
    container.listen(itemsProvider, (_, __) {});
    await settle();
    final before = source.calls('loadItems');
    await container.read(actionsProvider).moveItem('1', lists[0], lists[1]);
    await settle();
    // The column it left, whose answer may be older than the move, and the
    // one it went to.
    expect(source.calls('loadItems'), before + 2);
    gate.complete();
    await settle();
    expect(
        container
            .read(kanbanItemsProvider(lists[0]))
            .requireValue
            .map((i) => i.id),
        ['2', '3']);
  });

  for (final refreshes in [false, true]) {
    test(
        'a card moved after a drag made during a '
        '${refreshes ? 'refresh' : 'load'} does not come back', () async {
      final lists = (await source.loadLists()).map((c) => c.uuid).toList();
      final provider = kanbanItemsProvider(lists[0]);
      List<String> ids() => [
            for (final item in container.read(provider).requireValue) item.id,
          ];
      // Every order the column shows once the card is gone
      final shown = <List<String>>[];
      container.listen(itemsProvider, (_, __) {});
      container.listen(provider, (_, __) => shown.add(ids()));
      await settle();

      // Read at once, so it still has the card
      final answer = source.holdNextAnswer();
      if (refreshes) {
        unawaited(container.read(provider.notifier).refresh());
      } else {
        container.invalidate(provider);
      }
      await settle();
      expect(container.read(provider).isLoading, isTrue);
      final drag = container.read(provider.notifier).reorderItem(0, 3);
      expect(container.read(provider).isLoading, isFalse);
      expect(await drag, isTrue);
      await container.read(actionsProvider).moveItem('2', lists[0], lists[1]);
      shown.clear();
      answer.complete();
      await settle();
      expect(shown, everyElement(['3', '1']));
      expect(ids(), ['3', '1']);
      expect(container.read(provider).isLoading, isFalse);
    });
  }

  test('a card moved after the later of two refreshes does not come back',
      () async {
    final lists = (await source.loadLists()).map((c) => c.uuid).toList();
    final provider = kanbanItemsProvider(lists[0]);
    container.listen(itemsProvider, (_, __) {});
    container.listen(provider, (_, __) {});
    await settle();
    final answer = source.holdNextAnswer();
    final notifier = container.read(provider.notifier);
    final first = notifier.refresh();
    await settle();
    await notifier.refresh();
    expect(container.read(provider).isLoading, isFalse);
    expect(notifier.isLoadUnderWay, isTrue);
    await container.read(actionsProvider).moveItem('2', lists[0], lists[1]);
    answer.complete();
    await first;
    await settle();
    expect(container.read(provider).requireValue.map((i) => i.id), ['1', '3']);
    expect(notifier.isLoadUnderWay, isFalse);
  });

  test('a move after a drag with no load under way loads no column again',
      () async {
    final lists = (await source.loadLists()).map((c) => c.uuid).toList();
    final provider = kanbanItemsProvider(lists[0]);
    container.listen(itemsProvider, (_, __) {});
    container.listen(provider, (_, __) {});
    await settle();
    await container.read(provider.notifier).reorderItem(0, 3);
    await settle();
    final before = source.calls('loadItems');
    await container.read(actionsProvider).moveItem('2', lists[0], lists[1]);
    await settle();
    expect(container.read(provider).requireValue.map((i) => i.id), ['3', '1']);
    expect(source.calls('loadItems'), before);
  });

  test('a move with no board on screen loads no column', () async {
    final lists = (await source.loadLists()).map((c) => c.uuid).toList();
    container.listen(itemsProvider, (_, __) {});
    await settle();
    final before = source.calls('loadItems');
    await container.read(actionsProvider).moveItem('1', lists[0], lists[1]);
    await settle();
    expect(source.calls('loadItems'), before);
  });
}
