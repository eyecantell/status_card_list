import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/card_list_data_source.dart';
import 'package:status_card_list/data_source/in_memory_data_source.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/models/item.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';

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

  group('itemsProvider', () {
    test('loads items on initialization', () async {
      final items = await waitForData(container, itemsProvider);
      expect(items, isNotEmpty);
    });

    test('provides default items when data source is fresh', () async {
      final items = await waitForData(container, itemsProvider);
      // Default Review list has 3 items
      expect(items.length, 3);
    });
  });

  group('itemCacheProvider (item map)', () {
    test('provides map of items by ID from cache', () async {
      await waitForData(container, itemsProvider);

      final itemMap = container.read(itemCacheProvider);
      expect(itemMap, isNotEmpty);
      expect(itemMap['1'], isNotNull);
      expect(itemMap['1']?.title, 'Task 1');
    });
  });

  group('itemCacheProvider', () {
    test('accumulates items from loaded lists', () async {
      await waitForData(container, itemsProvider);

      final cache = container.read(itemCacheProvider);
      // After loading the default Review list, cache should have its items
      expect(cache, isNotEmpty);
      expect(cache.containsKey('1'), isTrue);
    });
  });

  group('itemToListIndexProvider', () {
    test('maps items to their list IDs', () async {
      await waitForData(container, itemsProvider);

      final index = container.read(itemToListIndexProvider);
      expect(index, isNotEmpty);
      expect(index['1'], dataSource.defaultListId);
    });
  });

  group('concurrent refresh guard', () {
    test('serialises parallel refresh calls so each gets fresh data', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final inner = InMemoryDataSource(prefs);
      await inner.initialize();
      final spy = _SpyDataSource(inner);

      final c = ProviderContainer(
        overrides: [
          dataSourceProvider.overrideWithValue(spy),
        ],
      );
      addTearDown(c.dispose);

      // Wait for the initial load to complete
      await waitForData(c, itemsProvider);
      final initialCount = spy.loadItemsCallCount;

      // Fire two refreshes without awaiting the first.
      // Each refresh waits for the prior load, then does its own fresh load,
      // so both callers are guaranteed up-to-date data (important for
      // navigateToItem after a list switch).
      final f1 = c.read(itemsProvider.notifier).refresh();
      final f2 = c.read(itemsProvider.notifier).refresh();
      await Future.wait([f1, f2]);

      // Both refreshes load fresh data (serialised, not coalesced)
      expect(spy.loadItemsCallCount, initialCount + 2);
    });
  });

  group('disposed mid-load', () {
    // A context switch invalidates itemsProvider while a load is in flight;
    // when the old load returns, its notifier is disposed and must not write
    // state (that threw "Tried to use ItemsNotifier after dispose").
    Future<void> runSwitchMidLoad({required bool failLoad}) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final inner = InMemoryDataSource(prefs);
      await inner.initialize();
      final spy = _SpyDataSource(inner);
      final gate = Completer<void>();
      spy.firstLoadGate = gate;
      spy.failFirstLoad = failLoad;

      final c = ProviderContainer(
        overrides: [
          dataSourceProvider.overrideWithValue(spy),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(itemsProvider, (_, __) {});
      addTearDown(sub.close);

      // Wait until the first load is parked in loadItems.
      final start = DateTime.now();
      while (spy.loadItemsCallCount == 0) {
        if (DateTime.now().difference(start) > const Duration(seconds: 5)) {
          fail('first load never reached loadItems');
        }
        await Future.delayed(const Duration(milliseconds: 10));
      }

      // The switch: the old notifier is disposed, a new one loads.
      c.invalidate(itemsProvider);
      final items = await waitForData(c, itemsProvider);
      expect(items, isNotEmpty);

      // The old load returns to a disposed notifier: no error may escape.
      gate.complete();
      await Future.delayed(const Duration(milliseconds: 50));
      expect(c.read(itemsProvider).value, items);
    }

    test('a load that returns after dispose writes nothing', () async {
      await runSwitchMidLoad(failLoad: false);
    });

    test('a load that fails after dispose writes nothing', () async {
      await runSwitchMidLoad(failLoad: true);
    });
  });
}

/// Wraps a real data source and counts [loadItems] calls.
class _SpyDataSource implements CardListDataSource {
  final CardListDataSource _inner;
  int loadItemsCallCount = 0;

  /// When set, the first [loadItems] call waits on it before returning.
  Completer<void>? firstLoadGate;

  /// When set, the first [loadItems] call throws once its gate opens.
  bool failFirstLoad = false;

  _SpyDataSource(this._inner);

  @override
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  }) async {
    loadItemsCallCount++;
    final gate = firstLoadGate;
    if (gate != null) {
      firstLoadGate = null;
      await gate.future;
      if (failFirstLoad) throw StateError('load failed');
    }
    return _inner.loadItems(
        listId: listId, sortMode: sortMode, limit: limit, offset: offset, searchQuery: searchQuery);
  }

  @override
  Future<void> initialize() => _inner.initialize();
  @override
  Future<Item> loadItemDetail(String itemId) => _inner.loadItemDetail(itemId);
  @override
  Future<bool> moveItem(
          {required String itemId,
          required String fromListId,
          required String targetListId}) =>
      _inner.moveItem(
          itemId: itemId, fromListId: fromListId, targetListId: targetListId);
  @override
  Future<void> updateItemPosition(
          {required String listId,
          required String itemId,
          required int newPosition}) =>
      _inner.updateItemPosition(
          listId: listId, itemId: itemId, newPosition: newPosition);
  @override
  Future<List<ListConfig>> loadLists() => _inner.loadLists();
  @override
  Future<void> updateList(String listId, ListConfig config) =>
      _inner.updateList(listId, config);
  @override
  Future<void> updateListFields(
    String listId,
    ListConfig config,
    Set<String> fields,
  ) =>
      _inner.updateListFields(listId, config, fields);
  @override
  Future<String?> findListContainingItem(String itemId) =>
      _inner.findListContainingItem(itemId);
  @override
  Future<Map<String, dynamic>> getStatus() => _inner.getStatus();
  @override
  String get defaultListId => _inner.defaultListId;
  @override
  Future<ListConfig> createList({required String name, String? iconName, String? color}) =>
      _inner.createList(name: name, iconName: iconName, color: color);
  @override
  Future<void> deleteList(String listId) => _inner.deleteList(listId);
  @override
  Future<int> bulkMoveItems({
    required String sourceListId,
    required String targetListId,
    String? searchQuery,
  }) =>
      _inner.bulkMoveItems(
          sourceListId: sourceListId,
          targetListId: targetListId,
          searchQuery: searchQuery);
  @override
  Future<void> dispose() => _inner.dispose();
}
