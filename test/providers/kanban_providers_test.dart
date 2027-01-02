import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/models/item.dart';
import 'package:status_card_list/providers/actions_provider.dart';
import 'package:status_card_list/providers/context_provider.dart';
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

  group('a place saved around a load', () {
    late ProviderSubscription<AsyncValue<List<Item>>> column;
    List<String> ids() => [
          for (final item in column.read().requireValue) item.id,
        ];
    KanbanColumnNotifier notifier() =>
        container.read(kanbanItemsProvider(source.defaultListId).notifier);

    /// Starts a load whose answer, read at once, has the order of now.
    Future<Completer<void>> startLoad({required bool refreshes}) async {
      final answer = source.holdNextAnswer();
      if (refreshes) {
        unawaited(notifier().refresh());
      } else {
        container.invalidate(kanbanItemsProvider(source.defaultListId));
      }
      await settle();
      return answer;
    }

    setUp(() async {
      column = container.listen(
          kanbanItemsProvider(source.defaultListId), (_, __) {});
      await settle();
      expect(ids(), ['1', '2', '3']);
    });

    for (final refreshes in [false, true]) {
      final load = refreshes ? 'refresh' : 'load';

      test('before a $load ends is there when both are over', () async {
        final answer = await startLoad(refreshes: refreshes);
        expect(await notifier().reorderItem(0, 3), isTrue);
        answer.complete();
        await settle();
        expect(ids(), ['2', '3', '1']);
      });

      test('after a $load ends is there when both are over', () async {
        final answer = await startLoad(refreshes: refreshes);
        final gate = source.holdNext('updateItemPosition');
        final drag = notifier().reorderItem(0, 3);
        answer.complete();
        await settle();
        gate.complete();
        expect(await drag, isTrue);
        await settle();
        expect(ids(), ['2', '3', '1']);
      });

      test('after a $load that started during the save is there too', () async {
        final gate = source.holdNext('updateItemPosition');
        final drag = notifier().reorderItem(0, 3);
        final answer = await startLoad(refreshes: refreshes);
        answer.complete();
        await settle();
        gate.complete();
        expect(await drag, isTrue);
        await settle();
        expect(ids(), ['2', '3', '1']);
      });
    }

    test('is there where a later one is refused', () async {
      final answer = await startLoad(refreshes: false);
      final gate = source.holdNext('updateItemPosition');
      final first = notifier().reorderItem(0, 3);
      final refusal = source.holdNext('updateItemPosition');
      final second = notifier().reorderItem(0, 2);
      gate.complete();
      expect(await first, isTrue);
      answer.complete();
      await settle();
      refusal.completeError(StateError('refused'));
      expect(await second, isFalse);
      await settle();
      expect(ids(), ['2', '3', '1']);
    });

    test('loads the column once more, and not at all without that load',
        () async {
      var loads = source.calls('loadItems');
      await notifier().reorderItem(0, 3);
      await settle();
      expect(source.calls('loadItems'), loads);

      final answer = await startLoad(refreshes: false);
      loads = source.calls('loadItems');
      await notifier().reorderItem(0, 3);
      answer.complete();
      await settle();
      expect(source.calls('loadItems'), loads + 1);

      await notifier().reorderItem(0, 3);
      await settle();
      expect(source.calls('loadItems'), loads + 1);
    });

    for (final refused in [false, true]) {
      test(
          'leaves a later one alone that is being saved, and then '
          '${refused ? 'refused' : 'saved'}', () async {
        final answer = await startLoad(refreshes: false);
        final gate = source.holdNext('updateItemPosition');
        final first = notifier().reorderItem(0, 3);
        answer.complete();
        await settle();
        expect(ids(), ['1', '2', '3']);
        final laterGate = source.holdNext('updateItemPosition');
        final later = notifier().reorderItem(2, 0);
        expect(ids(), ['3', '1', '2']);

        final loads = source.calls('loadItems');
        gate.complete();
        expect(await first, isTrue);
        await settle();
        expect(source.calls('loadItems'), loads);
        expect(ids(), ['3', '1', '2']);

        refused
            ? laterGate.completeError(StateError('refused'))
            : laterGate.complete();
        expect(await later, !refused);
        await settle();
        expect(source.calls('loadItems'), loads + 1);
        expect(ids(), refused ? ['2', '3', '1'] : ['3', '2', '1']);
      });
    }

    for (final endsFirst in [false, true]) {
      test(
          'loads nothing after a context switch, nor holds a load back there, '
          'ending ${endsFirst ? 'before' : 'after'} a drag there', () async {
        await startLoad(refreshes: false);
        final gate = source.holdNext('updateItemPosition');
        final old = notifier().reorderItem(0, 3);
        container.read(contextVersion.notifier).state++;
        await settle();

        Future<void> endOld() async {
          final loads = source.calls('loadItems');
          gate.complete();
          expect(await old, isTrue);
          await settle();
          expect(source.calls('loadItems'), loads);
        }

        if (endsFirst) await endOld();
        final answer = await startLoad(refreshes: false);
        final order = ids();
        expect(await notifier().reorderItem(0, 2), isTrue);
        answer.complete();
        await settle();
        expect(ids(), [order[1], order[0], order[2]]);
        if (!endsFirst) await endOld();
      });
    }

    test('loads nothing when it is refused', () async {
      await notifier().reorderItem(0, 1);
      final answer = await startLoad(refreshes: false);
      final loads = source.calls('loadItems');
      source
          .holdNext('updateItemPosition')
          .completeError(StateError('refused'));
      expect(await notifier().reorderItem(0, 3), isFalse);
      answer.complete();
      await settle();
      expect(source.calls('loadItems'), loads);
      expect(ids(), ['1', '2', '3']);
    });

    test('loads nothing when its column is gone', () async {
      await startLoad(refreshes: false);
      final gate = source.holdNext('updateItemPosition');
      final drag = notifier().reorderItem(0, 3);
      column.close();
      await settle();
      final loads = source.calls('loadItems');
      gate.complete();
      expect(await drag, isTrue);
      await settle();
      expect(source.calls('loadItems'), loads);
    });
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
