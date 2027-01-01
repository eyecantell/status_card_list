import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/item.dart';
import '../models/list_config.dart';
import 'context_provider.dart';
import 'data_source_provider.dart';
import 'items_provider.dart';
import 'lists_provider.dart';

/// All lists as kanban columns. Lists with stageOrder sort first (ascending),
/// then remaining lists in their original order.
final kanbanColumnsProvider = Provider<List<ListConfig>>((ref) {
  final configs = ref.watch(visibleListConfigsProvider);
  final staged = configs.where((c) => c.stageOrder != null).toList()
    ..sort((a, b) => a.stageOrder!.compareTo(b.stageOrder!));
  final unstaged = configs.where((c) => c.stageOrder == null).toList();
  return [...staged, ...unstaged];
});

/// Per-column items provider, keyed by list ID. AutoDispose ensures cleanup.
///
/// A column that is still in use after a context switch drops its items, and
/// loads again once the new context's lists are there, if its list is one of
/// them. If it is not, the column is empty and nothing is asked for it.
final kanbanItemsProvider = AutoDisposeAsyncNotifierProvider.family<
    KanbanColumnNotifier, List<Item>, String>(
  KanbanColumnNotifier.new,
);

class KanbanColumnNotifier
    extends AutoDisposeFamilyAsyncNotifier<List<Item>, String> {
  /// The build this notifier is in, or null once that build is disposed. The
  /// notifier object itself outlives an invalidation.
  Object? _currentBuild;

  /// The [contextVersion] of the first build.
  int? _firstVersion;

  /// The [contextVersion] of the last build.
  int? _version;

  /// Returns a check for work that waits: whether its result is still wanted.
  /// It is not once this column was disposed or rebuilt, or the context was
  /// switched. The version covers the moment between a switch and the build
  /// that follows it.
  bool Function() _startWork() {
    final build = _currentBuild;
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    return () => build != null && _currentBuild == build && !switched();
  }

  @override
  Future<List<Item>> build(String arg) async {
    _currentBuild = Object();
    ref.onDispose(() => _currentBuild = null);
    final version = ref.watch(contextVersion);
    _firstVersion ??= version;
    final switched = _version != null && _version != version;
    _version = version;
    // A loading state keeps the value before it: first let go of the old
    // context's items.
    if (switched) {
      state = const AsyncValue.data([]);
      state = const AsyncValue.loading();
    }
    return _loadIfListed();
  }

  /// Loads the items. Since a switch the list may be one of the old context's,
  /// on a board about to go: then only if the new context has it.
  Future<List<Item>> _loadIfListed() async {
    if (_version != _firstVersion) {
      final build = _currentBuild;
      final lists = await _lists();
      if (build == null ||
          _currentBuild != build ||
          !lists.any((list) => list.uuid == arg)) {
        return const [];
      }
    }
    return _load();
  }

  /// The lists, once they have loaded; none if this build is disposed first.
  Future<List<ListConfig>> _lists() async {
    if (_currentBuild == null) return const [];
    final loaded = Completer<List<ListConfig>>();
    ref.listen(listConfigsProvider, fireImmediately: true, (_, lists) {
      if (lists.hasValue && !loaded.isCompleted) {
        loaded.complete(lists.requireValue);
      }
    });
    ref.onDispose(() {
      if (!loaded.isCompleted) loaded.complete(const []);
    });
    return loaded.future;
  }

  Future<List<Item>> _load() async {
    final listId = arg;
    final dataSource = ref.read(dataSourceProvider);
    final isWanted = _startWork();

    // Kanban always uses manual sort order, independent of list view's sort mode.
    // This ensures drag-to-reorder persists even when the list view sort changes.
    final page = await dataSource.loadItems(
      listId: listId,
      sortMode: 'manual',
      limit: 200,
    );

    // The old context's items must not return to the cleared shared caches.
    if (!isWanted()) return page.items;

    // Update shared caches
    final indexUpdate = <String, String>{};
    ref.read(itemCacheProvider.notifier).update((cache) {
      final updated = Map<String, Item>.from(cache);
      for (final item in page.items) {
        final existing = updated[item.id];
        if (existing != null && existing.html != null) {
          updated[item.id] = existing.copyWith(
            status: item.status,
            subtitle: item.subtitle,
            dueDate: item.dueDate,
            relatedItemIds: item.relatedItemIds,
            extra: item.extra,
          );
        } else {
          updated[item.id] = item;
        }
        indexUpdate[item.id] = listId;
      }
      return updated;
    });
    ref.read(itemToListIndexProvider.notifier).update((state) =>
        {...state, ...indexUpdate});

    return page.items;
  }

  void removeItem(String itemId) {
    final current = state.valueOrNull ?? [];
    state = AsyncValue.data(
        current.where((item) => item.id != itemId).toList());
  }

  /// Moves an item to another place in this column. Returns false when that was
  /// not saved; the item is then back where it was.
  Future<bool> reorderItem(int oldIndex, int newIndex) async {
    final items = state.valueOrNull ?? [];
    if (oldIndex >= items.length) return true;

    final adjustedNew = oldIndex < newIndex ? newIndex - 1 : newIndex;

    // Optimistic local reorder
    final reordered = List<Item>.from(items);
    final item = reordered.removeAt(oldIndex);
    reordered.insert(adjustedNew, item);
    state = AsyncValue.data(reordered);

    // Persist to server
    final listId = arg;
    final dataSource = ref.read(dataSourceProvider);
    final isWanted = _startWork();
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    try {
      await dataSource.updateItemPosition(
        listId: listId,
        itemId: item.id,
        newPosition: adjustedNew,
      );
    } catch (_) {
      if (isWanted()) _putBack(item, oldIndex);
      return false;
    }
    // Invalidate list view cache so it picks up new positions
    if (!switched()) ref.invalidate(itemsProvider);
    return true;
  }

  /// Puts [item] at [index] again, unless it has left the column since. Other
  /// changes made meanwhile stay.
  void _putBack(Item item, int index) {
    final items = state.valueOrNull ?? [];
    if (!items.any((other) => other.id == item.id)) return;
    final others = items.where((other) => other.id != item.id).toList();
    others.insert(index < others.length ? index : others.length, item);
    state = AsyncValue.data(others);
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    final isWanted = _startWork();
    final loaded = await AsyncValue.guard(_loadIfListed);
    if (!isWanted()) return;
    state = loaded;
  }
}
