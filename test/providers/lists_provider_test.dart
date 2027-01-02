import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/models/item.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/data_source/in_memory_data_source.dart';
import 'package:status_card_list/providers/actions_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';

import '../support/gated_data_source.dart';

/// Helper to wait for provider to have data
Future<T> waitForData<T>(
  ProviderContainer container,
  ProviderListenable<AsyncValue<T>> provider, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final startTime = DateTime.now();
  while (DateTime.now().difference(startTime) < timeout) {
    final state = container.read(provider);
    if (state.hasValue) {
      return state.value as T;
    }
    await Future.delayed(const Duration(milliseconds: 50));
  }
  throw TimeoutException('Waiting for provider data timed out');
}

class TimeoutException implements Exception {
  final String message;
  TimeoutException(this.message);
  @override
  String toString() => message;
}

void main() {
  late ProviderContainer container;
  late InMemoryDataSource dataSource;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    dataSource = InMemoryDataSource(prefs);
    await dataSource.initialize();

    container = ProviderContainer(
      overrides: [
        dataSourceProvider.overrideWithValue(dataSource),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  group('listConfigsProvider', () {
    test('loads configs on initialization', () async {
      final configs = await waitForData(container, listConfigsProvider);
      expect(configs, isNotEmpty);
    });

    test('provides default configs', () async {
      final configs = await waitForData(container, listConfigsProvider);
      expect(configs.length, 3); // Review, Saved, Trash
    });
  });

  group('currentListIdProvider', () {
    test('defaults to DataSource defaultListId', () {
      final currentId = container.read(currentListIdProvider);
      expect(currentId, dataSource.defaultListId);
    });

    test('can be changed', () {
      container.read(currentListIdProvider.notifier).state = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11';
      final currentId = container.read(currentListIdProvider);
      expect(currentId, 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11');
    });
  });

  group('currentListConfigProvider', () {
    test('returns config for current list', () async {
      await waitForData(container, listConfigsProvider);

      final config = container.read(currentListConfigProvider);
      expect(config, isNotNull);
      expect(config?.uuid, dataSource.defaultListId);
      expect(config?.name, 'Review');
    });

    test('updates when currentListIdProvider changes', () async {
      await waitForData(container, listConfigsProvider);

      container.read(currentListIdProvider.notifier).state = 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11';
      final config = container.read(currentListConfigProvider);
      expect(config?.name, 'Saved');
    });
  });

  group('itemsForCurrentListProvider', () {
    test('returns items for current list', () async {
      await waitForData(container, itemsProvider);

      final items = container.read(itemsForCurrentListProvider);
      expect(items, isNotEmpty);
      // Review list should have items 1, 2, 3
      expect(items.map((i) => i.id), containsAll(['1', '2', '3']));
    });

    test('merges cached HTML into items without HTML', () async {
      await waitForData(container, itemsProvider);

      // Items from list don't have HTML initially (simulating API list response)
      final itemsBefore = container.read(itemsForCurrentListProvider);
      final item1Before = itemsBefore.firstWhere((i) => i.id == '1');

      // Load detail which adds HTML to cache
      final actions = container.read(actionsProvider);
      await actions.loadItemDetail('1');

      // Now itemsForCurrentListProvider should merge the cached HTML
      final itemsAfter = container.read(itemsForCurrentListProvider);
      final item1After = itemsAfter.firstWhere((i) => i.id == '1');

      expect(item1After.html, isNotNull);
      expect(item1After.id, item1Before.id);
      expect(item1After.title, item1Before.title);
    });

    test('keeps item HTML when it already has HTML (does not overwrite with cache)', () async {
      await waitForData(container, itemsProvider);

      // The items from InMemoryDataSource already have HTML
      final itemsBefore = container.read(itemsForCurrentListProvider);
      final item1Before = itemsBefore.firstWhere((i) => i.id == '1');
      expect(item1Before.html, isNotNull);

      // Put different HTML in cache
      const differentHtml = '<p>Different cached HTML</p>';
      final cachedItem = Item(
        id: '1',
        title: 'Task 1',
        subtitle: 'Test',
        status: 'active',
        html: differentHtml,
      );
      container.read(itemCacheProvider.notifier).update((state) {
        final updated = Map<String, Item>.from(state);
        updated['1'] = cachedItem;
        return updated;
      });

      final itemsAfter = container.read(itemsForCurrentListProvider);
      final item1After = itemsAfter.firstWhere((i) => i.id == '1');

      // Item should keep its own HTML (from itemsProvider), not use cached HTML
      // because we only merge cache when item.html == null
      expect(item1After.html, item1Before.html);
      expect(item1After.html, isNot(differentHtml));
    });
  });

  group('ListConfigsNotifier', () {
    group('setSortMode', () {
      test('updates sort mode for list', () async {
        await waitForData(container, listConfigsProvider);

        final notifier = container.read(listConfigsProvider.notifier);
        await notifier.setSortMode(dataSource.defaultListId, 'manual');

        await Future.delayed(const Duration(milliseconds: 100));

        final configs = container.read(listConfigsProvider).value;
        final reviewConfig = configs?.firstWhere(
          (c) => c.uuid == dataSource.defaultListId,
        );
        expect(reviewConfig?.sortMode, 'manual');
      });
    });

    group('updateConfig', () {
      test('updates config properties', () async {
        await waitForData(container, listConfigsProvider);

        final configs = container.read(listConfigsProvider).value;
        final original = configs?.firstWhere(
          (c) => c.uuid == dataSource.defaultListId,
        );
        final updated = original?.copyWith(name: 'Updated Review');

        if (updated != null) {
          final notifier = container.read(listConfigsProvider.notifier);
          await notifier.updateConfig(updated);

          await Future.delayed(const Duration(milliseconds: 100));

          final newConfigs = container.read(listConfigsProvider).value;
          final updatedConfig = newConfigs?.firstWhere(
            (c) => c.uuid == dataSource.defaultListId,
          );
          expect(updatedConfig?.name, 'Updated Review');
        }
      });
    });
  });

  group('ListConfigsNotifier with no switch between', () {
    late GatedDataSource source;
    late ProviderContainer container;

    setUp(() async {
      source = await GatedDataSource.create();
      container = ProviderContainer(
        overrides: [dataSourceProvider.overrideWithValue(source)],
      );
      addTearDown(container.dispose);
      container.listen(listConfigsProvider, (_, __) {});
      await waitForData(container, listConfigsProvider);
    });

    ListConfigsNotifier notifier() =>
        container.read(listConfigsProvider.notifier);

    List<ListConfig> shown() =>
        container.read(listConfigsProvider).requireValue;

    Iterable<String> targets([List<ListConfig>? lists]) =>
        (lists ?? shown()).expand((c) => [
              ...c.swipeActions.values,
              ...c.buttons.values,
              ...c.cardIcons.map((e) => e.targetListId),
            ]);

    test('a load that fails shows its error', () async {
      source.holdNext('loadLists').completeError(StateError('refused'));
      await notifier().refresh();
      expect(container.read(listConfigsProvider).hasError, isTrue);
    });

    test('an update that fails says so and leaves the lists as they were',
        () async {
      final lists = container.read(listConfigsProvider).requireValue;
      source.holdNext('updateList').completeError(StateError('refused'));
      expect(await notifier().updateConfig(lists.first.copyWith(name: 'new')),
          isFalse);
      expect(container.read(listConfigsProvider), AsyncValue.data(lists));
      expect(await notifier().updateConfig(lists.first.copyWith(name: 'new')),
          isTrue);
      expect(container.read(listConfigsProvider).requireValue.first.name,
          'new');
    });

    test('a sort mode that fails to save leaves the lists as they were',
        () async {
      final lists = container.read(listConfigsProvider).requireValue;
      source.holdNext('updateListFields').completeError(StateError('refused'));
      expect(await notifier().setSortMode(source.defaultListId, 'title'),
          isFalse);
      expect(container.read(listConfigsProvider), AsyncValue.data(lists));
      expect(
          await notifier().setSortMode(source.defaultListId, 'title'), isTrue);
    });

    test('a save that ends while the lists load does not show them as empty',
        () async {
      final lists = container.read(listConfigsProvider).requireValue;
      final save = source.holdNext('updateList');
      final saved = notifier().updateConfig(lists.first);
      final load = source.holdNext('loadLists');
      final loaded = notifier().refresh();
      save.complete();
      expect(await saved, isTrue);
      expect(container.read(listConfigsProvider).hasValue, isFalse);
      load.complete();
      await loaded;
      expect(container.read(listConfigsProvider).requireValue,
          hasLength(lists.length));
    });

    test('saves of different lists that overlap keep what each changed', () async {
      final lists = container.read(listConfigsProvider).requireValue;
      final sort = source.holdNext('updateListFields');
      final sorted = notifier().setSortMode(lists.first.uuid, 'title');
      await notifier().updateConfig(lists.first.copyWith(name: 'new'));
      await notifier().deleteConfig(lists.last.uuid);
      sort.complete();
      expect(await sorted, isTrue);

      final update = source.holdNext('updateList');
      final second = lists[1].copyWith(name: 'second');
      final updated = notifier().updateConfig(second);
      await notifier().setSortMode(lists.first.uuid, 'dateAscending');
      update.complete();
      expect(await updated, isTrue);

      final after = container.read(listConfigsProvider).requireValue;
      expect(after.map((c) => c.uuid), isNot(contains(lists.last.uuid)));
      expect(after.first.name, 'new');
      expect(after.first.sortMode, 'dateAscending');
      expect(after[1].name, 'second');
    });

    test('a save that ends after the notifier is gone was still made',
        () async {
      final lists = container.read(listConfigsProvider).requireValue;
      final update = source.holdNext('updateList');
      final sort = source.holdNext('updateListFields');
      final updated = notifier().updateConfig(lists.first);
      final sorted = notifier().setSortMode(lists.first.uuid, 'title');
      container.invalidate(listConfigsProvider);
      update.complete();
      sort.complete();
      expect(await updated, isTrue);
      expect(await sorted, isTrue);
    });

    test('a list that is not there is not saved', () async {
      final gone = container
          .read(listConfigsProvider)
          .requireValue
          .first
          .copyWith(uuid: 'gone');
      expect(await notifier().updateConfig(gone), isFalse);
      expect(await notifier().setSortMode('gone', 'title'), isFalse);
      expect(source.calls('updateList'), 0);
      expect(source.calls('updateListFields'), 0);
    });

    test('with the lists failed, every call ends and the failure stays',
        () async {
      final lists = container.read(listConfigsProvider).requireValue;
      source.holdNext('loadLists').completeError(StateError('refused'));
      await notifier().refresh();

      expect(await notifier().updateConfig(lists.first), isFalse);
      expect(await notifier().setSortMode(lists.first.uuid, 'title'), isFalse);
      await notifier().sanitizeConfigs({});
      final made = await notifier().createConfig(name: 'made');
      expect(container.read(listConfigsProvider).hasError, isTrue);
      await notifier().deleteConfig(lists.last.uuid);
      expect(container.read(listConfigsProvider).hasError, isTrue);

      await notifier().refresh();
      final ids =
          container.read(listConfigsProvider).requireValue.map((c) => c.uuid);
      expect(ids, contains(made.uuid));
      expect(ids, isNot(contains(lists.last.uuid)));
      expect(targets(), isNot(contains(lists.last.uuid)));
    });

    test('sanitizeConfigs drops what points at a deleted list', () async {
      final first = shown().first;
      await notifier().sanitizeConfigs({first.uuid});
      expect(targets(), everyElement(first.uuid));
      expect(targets(), isNotEmpty);
      expect(await source.loadLists(), shown());
    });

    for (final settingsFirst in [true, false]) {
      test('a sort order and settings saved at once both stay, '
          '${settingsFirst ? 'settings' : 'sort order'} first', () async {
        final list = shown().first;
        final gates = <Completer<void>>[];
        final settings = source.holdNext('updateListFields');
        final saved = notifier()
            .updateConfig(list.copyWith(iconName: 'star'), from: list);
        final sort = source.holdNext('updateListFields');
        final sorted = notifier().setSortMode(list.uuid, 'title');
        gates.addAll(settingsFirst ? [settings, sort] : [sort, settings]);
        for (final gate in gates) {
          gate.complete();
          await Future<void>.delayed(Duration.zero);
        }
        expect(await saved, isTrue);
        expect(await sorted, isTrue);
        final both = list.copyWith(iconName: 'star', sortMode: 'title');
        expect(shown().first, both);
        expect((await source.loadLists()).first, both);
      });
    }

    test('two saves of different settings of one list both stay', () async {
      final list = shown().first;
      final gate = source.holdNext('updateListFields');
      final icon = notifier()
          .updateConfig(list.copyWith(iconName: 'star'), from: list);
      await notifier().updateConfig(list.copyWith(colorValue: 1), from: list);
      gate.complete();
      await icon;
      final both = list.copyWith(iconName: 'star', colorValue: 1);
      expect(shown().first, both);
      expect((await source.loadLists()).first, both);
    });

    test('what is saved or made while a delete cleans up stays', () async {
      final [first, ..., last] = shown();
      final gate = source.holdNext('updateListFields');
      final deleted = notifier().deleteConfig(last.uuid);
      await Future<void>.delayed(Duration.zero);
      expect(source.calls('updateListFields'), 1);
      await notifier().setSortMode(first.uuid, 'title');
      final made = await notifier().createConfig(name: 'made');
      gate.complete();
      await deleted;

      expect(shown().first.sortMode, 'title');
      expect(shown().map((c) => c.uuid), contains(made.uuid));
      expect(targets(), isNot(contains(last.uuid)));
      expect(await source.loadLists(), shown());
    });

    test('settings saved while a delete cleans up the same list stay',
        () async {
      final [_, second, last] = shown();
      final gate = source.holdNext('updateListFields');
      final deleted = notifier().deleteConfig(last.uuid);
      await Future<void>.delayed(Duration.zero);
      final before = shown().first;
      final after = before.copyWith(
          swipeActions: {'left': second.uuid, 'right': second.uuid});
      expect(await notifier().updateConfig(after, from: before), isTrue);
      gate.complete();
      await deleted;
      expect(shown().first, after);
      expect(await source.loadLists(), shown());
    });

    test('settings saved during a clean-up stay when the lists load again',
        () async {
      final [first, _, last] = shown();
      final gate = source.holdNext('updateListFields');
      final deleted = notifier().deleteConfig(last.uuid);
      await Future<void>.delayed(Duration.zero);
      final before = shown()[1];
      final after = before.copyWith(
          swipeActions: {'left': first.uuid, 'right': first.uuid});
      expect(await notifier().updateConfig(after, from: before), isTrue);
      final load = source.holdNext('loadLists');
      final loaded = notifier().refresh();
      gate.complete();
      await deleted;
      load.complete();
      await loaded;
      expect(shown()[1].swipeActions, after.swipeActions);
      expect(targets(), isNot(contains(last.uuid)));
    });

    test('only the lists that point at a deleted one are saved', () async {
      await notifier().createConfig(name: 'points nowhere');
      final last = shown()[2];
      final pointing = shown().where(
          (c) => c.uuid != last.uuid && targets([c]).contains(last.uuid));
      final count = pointing.length;
      expect(count, shown().length - 2);
      await notifier().deleteConfig(last.uuid);
      expect(source.calls('updateListFields'), count);
    });

    test('a clean-up that is refused for one list goes on with the rest',
        () async {
      final last = shown().last;
      final gate = source.holdNext('updateListFields');
      final deleted = notifier().deleteConfig(last.uuid);
      await Future<void>.delayed(Duration.zero);
      gate.completeError(StateError('refused'));
      await deleted;
      expect(targets(), isNot(contains(last.uuid)));
      expect(source.calls('updateListFields'), greaterThan(1));
      expect(targets(await source.loadLists()), contains(last.uuid));

      await notifier().refresh();
      expect(targets(), isNot(contains(last.uuid)));
    });
  });
}
