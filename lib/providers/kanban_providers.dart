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

  /// Set while places in this column are being saved.
  _ColumnOrder? _order;

  /// The places being saved in this context, whatever loads come between.
  _Saves _saves = _Saves();

  /// The loads of this build that are under way: a refresh can overlap another.
  Set<Object> _loads = {};

  /// Whether a load is under way. The state does not always say so: a change
  /// made here meanwhile, such as a drag, ends its loading state.
  bool get isLoadUnderWay => _loads.isNotEmpty;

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
    _order = null;
    _loads = {};
    ref.onDispose(() => _currentBuild = null);
    final version = ref.watch(contextVersion);
    _firstVersion ??= version;
    final switched = _version != null && _version != version;
    _version = version;
    if (switched) _saves = _Saves();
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
    final loads = _loads;
    final load = Object();
    loads.add(load);
    try {
      return await _loadListed();
    } finally {
      loads.remove(load);
    }
  }

  Future<List<Item>> _loadListed() async {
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
    // What was done before these came is settled by them.
    _order = null;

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
    _order?.steps.add(_Step(itemId, null));
    final current = state.valueOrNull ?? [];
    state = AsyncValue.data(
        current.where((item) => item.id != itemId).toList());
  }

  /// Moves an item to another place in this column. Returns false when that was
  /// not saved; the order is then as if the item had not been moved. Where the
  /// column was being loaded meanwhile, it is loaded again once no place in it
  /// is being saved.
  Future<bool> reorderItem(int oldIndex, int newIndex) async {
    final items = state.valueOrNull ?? [];
    if (oldIndex >= items.length) return true;

    final adjustedNew = oldIndex < newIndex ? newIndex - 1 : newIndex;
    final item = items[oldIndex];
    final order = _order ??= _ColumnOrder([for (final item in items) item.id]);
    final step = _Step(item.id, adjustedNew);
    final isWanted = _startWork();
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    final dataSource = ref.read(dataSourceProvider);

    // Optimistic local reorder
    final reordered = List<Item>.from(items)..removeAt(oldIndex);
    reordered.insert(adjustedNew, item);
    state = AsyncValue.data(reordered);

    // Persist to server
    order.steps.add(step);
    order.saving++;
    final saves = _saves;
    saves.pending++;
    var saved = true;
    try {
      await dataSource.updateItemPosition(
        listId: arg,
        itemId: item.id,
        newPosition: adjustedNew,
      );
    } catch (_) {
      saved = false;
      order.steps.remove(step);
      // Another order if the column was loaded again, which settles it
      if (isWanted() && identical(_order, order)) {
        final now = {for (final item in state.valueOrNull ?? <Item>[]) item.id: item};
        state = AsyncValue.data([
          for (final id in order.now())
            if (now[id] case final item?) item,
        ]);
      }
    }
    // A load that ran meanwhile, over by now or not, may have been answered
    // before the save, and so bring the old order.
    if (saved && (isLoadUnderWay || !identical(_order, order))) {
      saves.needLoad = true;
    }
    order.saving--;
    if (order.saving == 0 && identical(_order, order)) _order = null;
    saves.pending--;
    // Not while another is being saved: the load would put that one back.
    if (saves.pending == 0 && saves.needLoad) {
      saves.needLoad = false;
      // With no build, the next one is yet to load.
      if (_currentBuild != null && !switched()) ref.invalidateSelf();
    }
    // Invalidate list view cache so it picks up new positions
    if (saved && !switched()) ref.invalidate(itemsProvider);
    return saved;
  }

  Future<void> refresh() async {
    _order = null;
    state = const AsyncValue.loading();
    final isWanted = _startWork();
    final loaded = await AsyncValue.guard(_loadIfListed);
    if (!isWanted()) return;
    state = loaded;
  }
}

/// An item went to a place in its column, or, with no index, left it. Each is
/// its own: the same item may go to the same place twice.
class _Step {
  _Step(this.itemId, this.index);

  final String itemId;
  final int? index;
}

/// The places of a column that are being saved.
class _Saves {
  int pending = 0;

  /// Whether the column has to be loaded again when none is pending.
  bool needLoad = false;
}

/// The order of a column while places in it are being saved. One that is
/// refused is taken out, and the order is what the rest come to.
class _ColumnOrder {
  _ColumnOrder(this._before);

  /// The item ids before the first step.
  final List<String> _before;

  /// What was done since, oldest first.
  final steps = <_Step>[];

  /// How many places are being saved.
  int saving = 0;

  List<String> now() {
    final ids = [..._before];
    for (final _Step(:itemId, :index) in steps) {
      if (!ids.remove(itemId) || index == null) continue;
      ids.insert(index < ids.length ? index : ids.length, itemId);
    }
    return ids;
  }
}
