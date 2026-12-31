import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';
import 'package:status_card_list/providers/lists_provider.dart';

import '../support/gated_data_source.dart';

/// Lets every pending microtask and zero-length timer run.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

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
      expect(source.calls('updateList'), 0);
    });

    test('sanitizeConfigs sends the new context no list of the old', () async {
      final configs = await loaded();
      expect(configs.length, greaterThan(1));
      final gate = source.holdNext('updateList');
      final call = container
          .read(listConfigsProvider.notifier)
          .sanitizeConfigs({configs.first.uuid});
      container.invalidate(listConfigsProvider);
      container.read(listConfigsProvider);
      gate.complete();
      await call;
      expect(source.calls('updateList'), 1);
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

    testWidgets('resetContextState drops the load of a column still on screen',
        (tester) async {
      late WidgetRef widgetRef;
      final provider = kanbanItemsProvider(source.defaultListId);
      final gate = source.holdNext('loadItems');
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: Consumer(builder: (_, ref, __) {
          widgetRef = ref;
          ref.watch(provider);
          return const SizedBox();
        }),
      ));
      expect(source.calls('loadItems'), 1);

      // The switch, and the old load returning before the next frame.
      resetContextState(widgetRef, defaultListId: '');
      gate.complete();
      await tester.idle();
      expect(container.read(itemCacheProvider), isEmpty);
      expect(container.read(itemToListIndexProvider), isEmpty);

      // The column, still on screen, loads again for the new context.
      await tester.pumpAndSettle();
      expect(source.calls('loadItems'), 2);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
