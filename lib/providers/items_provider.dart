import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/item.dart';
import '../models/list_config.dart';
import '../models/sort_option.dart';
import '../data_source/card_list_data_source.dart';
import 'context_provider.dart';
import 'data_source_provider.dart';
import 'lists_provider.dart';

/// Provider for all items in the current list, managed by ItemsNotifier
final itemsProvider =
    StateNotifierProvider<ItemsNotifier, AsyncValue<List<Item>>>((ref) {
      final dataSource = ref.watch(dataSourceProvider);
      final notifier = ItemsNotifier(dataSource, ref);
      // The current list was deleted or hidden: each load starts by going to
      // the list that is shown.
      ref.listen<bool>(currentListIsNotShownProvider, (_, isNotShown) {
        if (isNotShown) notifier._followShownList();
      });
      // The last list went, or there is one to show again.
      ref.listen<bool>(
        noListIsShownProvider,
        (_, __) => notifier._followShownList(),
      );
      return notifier;
    });

/// Current search query. When non-null/non-empty, filters items server-side.
final searchQueryProvider = StateProvider<String?>((ref) => null);

/// Total count of items matching current filters/search (from last API response).
/// Used by bulk-move dialog to show how many notices will be moved.
final itemsTotalCountProvider = StateProvider<int>((ref) => 0);

/// Whether the server has more items beyond the loaded pages.
final itemsHasMoreProvider = StateProvider<bool>((ref) => false);

/// True while a loadMore() fetch is in flight (drives the footer spinner).
final itemsLoadingMoreProvider = StateProvider<bool>((ref) => false);

/// Accumulated cache of all items seen across lists.
/// Used for cross-list lookups (related items, detail).
final itemCacheProvider = StateProvider<Map<String, Item>>((ref) => {});

/// Item-to-list index. Maps item ID → list ID.
/// Used synchronously by StatusCard for related item list lookup.
final itemToListIndexProvider = StateProvider<Map<String, String>>((ref) => {});

/// Provider for item counts per list, fetched via getStatus().
/// Lightweight alternative to loading all items just for counts.
///
/// While it loads, and after a load that fails, it keeps the last counts, those
/// of another context included. To show counts, watch [shownListCountsProvider].
final listCountsProvider = FutureProvider<Map<String, int>>((ref) async {
  final dataSource = ref.watch(dataSourceProvider);
  final version = ref.read(contextVersion);
  final status = await dataSource.getStatus();
  final raw = status['counts'] as Map<String, dynamic>? ?? {};
  final counts = raw.map((key, value) => MapEntry(key, value as int));
  _countsVersion[counts] = version;
  return counts;
});

/// The [contextVersion] that each result of [listCountsProvider] was asked in.
/// One that an app's override returns has none.
final _countsVersion = Expando<int>();

/// The counts to show: the last that [listCountsProvider] loaded in the current
/// context, so a refresh that fails keeps them. Empty until there are any.
///
/// It names its dependency for an app that overrides that in a nested scope.
final shownListCountsProvider = Provider<Map<String, int>>((ref) {
  final current = ref.watch(contextVersion);
  final counts = ref.watch(listCountsProvider).valueOrNull;
  if (counts == null) return const {};
  return (_countsVersion[counts] ?? current) == current ? counts : const {};
}, dependencies: [listCountsProvider]);

/// StateNotifier for managing items state
class ItemsNotifier extends StateNotifier<AsyncValue<List<Item>>> {
  final CardListDataSource _dataSource;
  final Ref _ref;

  /// The last fresh load that was asked for. Each starts when the one before
  /// it is over, so that an older answer never comes after a newer one.
  Future<void> _lastLoad = Future.value();

  /// Whether [_lastLoad] has yet to start.
  bool _loadQueued = false;

  /// Whether a fresh load is under way.
  bool _loading = false;

  /// Whether a load has started and has yet to choose its list.
  bool _choosingList = false;

  /// Bumped on every fresh load (list switch, sort change, search, refresh).
  /// An in-flight loadMore() compares its captured value after the await and
  /// drops its result if a newer load has started — otherwise it could append
  /// old-query pages onto new-query results. Bumped too when there is no list
  /// to show any more, which drops a fresh load in the same way.
  int _loadGeneration = 0;

  /// The ids of the items that the pages held gave, in the list's order. What
  /// is on screen can differ: an item from injectItem() is not in here until a
  /// page gives it too, and stays where it was shown after that. So the next
  /// page's offset and a place in the list go by this.
  List<String> _listOrder = [];

  /// Items removed since the last fresh load was started. A page asked for
  /// before an item moved away may still hold it, and must not bring it back.
  final Set<String> _removedIds = {};

  /// The list whose items are held, the sort order they came in, and what was
  /// searched for, which is empty without a search. After a load that failed,
  /// what that load asked for: a next page then starts from there.
  (String, String, String)? _held;

  /// Whether the items held were loaded for [listId] in its manual order, and
  /// not as the results of a search. In any other case an item's index here
  /// says nothing of its place in that order. Nor does it while no page has
  /// given any, as after a load that failed.
  bool holdsManualOrderOf(String listId) =>
      _held == (listId, SortOption.manual.id, '') && _listOrder.isNotEmpty;

  /// The place in the list for the item with [itemId] when it is put at [index]
  /// among the other items held: just after the item above it there. An injected
  /// item that no page has given yet has no known place, so the one above that
  /// counts instead.
  int placeInList(String itemId, int index) {
    final order = [..._listOrder]..remove(itemId);
    final above = (state.valueOrNull ?? <Item>[])
        .where((item) => item.id != itemId)
        .take(index)
        .where((item) => order.contains(item.id))
        .lastOrNull;
    return above == null ? 0 : order.indexOf(above.id) + 1;
  }

  ItemsNotifier(this._dataSource, this._ref)
    : super(const AsyncValue.loading()) {
    _lastLoad = _doLoad();
  }

  /// Load items for the current list. The actual loading logic.
  Future<void> _doLoad() async {
    // A refresh() that waited for an earlier load can get here after a context
    // switch disposed this notifier; its replacement loads.
    if (!mounted) return;
    final generation = ++_loadGeneration;
    _loading = true;
    _choosingList = true;
    _removedIds.clear();
    (String, String, String)? asked;
    try {
      // A loadMore() whose notifier was replaced while it waited leaves this
      // true, and one still under way is out of date now.
      if (_ref.read(itemsLoadingMoreProvider)) {
        // The first load runs while this provider is created, when it may not
        // write to another.
        await Future<void>.value();
        if (!mounted) return;
        _ref.read(itemsLoadingMoreProvider.notifier).state = false;
      }

      if (_ref.read(currentListIdProvider).isEmpty &&
          !_ref.read(currentListIsNotShownProvider)) {
        _choosingList = false;
        _listOrder = [];
        state = const AsyncValue.data([]);
        return;
      }

      // If list configs aren't loaded yet, wait for them before fetching items
      // so we use the stored sort mode rather than falling back to 'manual'.
      // This fixes the race where items load before listConfigsProvider resolves
      // (e.g. on initial render or after a company switch), causing the sort
      // button to show "Best Match" while items are actually in manual order.
      if (!_ref.read(listConfigsProvider).hasValue) {
        final completer = Completer<void>();
        _ref.listen<AsyncValue<List<ListConfig>>>(listConfigsProvider, (_, __) {
          if (!completer.isCompleted) completer.complete();
        });
        // Ensure we don't hang if this notifier is disposed before configs load.
        _ref.onDispose(() {
          if (!completer.isCompleted) completer.complete();
        });
        await completer.future;
        // A context switch disposes this notifier; its replacement loads.
        if (!mounted) return;
      }

      if (_ref.read(currentListIsNotShownProvider) ||
          _ref.read(noListIsShownProvider)) {
        // Not while this provider is created, as above.
        await Future<void>.value();
        if (!mounted) return;
        if (_ref.read(currentListIsNotShownProvider)) {
          _ref.read(currentListIdProvider.notifier).state =
              _ref.read(currentListConfigProvider)!.uuid;
          // Worked out again now: a provider tells its listeners of a change
          // only, and the lists may hide this list too before the next frame.
          _ref.read(currentListIsNotShownProvider);
        }
      }

      _choosingList = false;
      final currentListId = _ref.read(currentListIdProvider);
      final currentConfig = _ref.read(currentListConfigProvider);
      if (_ref.read(noListIsShownProvider)) {
        _clear();
        return;
      }
      final sortMode = currentConfig?.sortMode ?? 'manual';

      final searchQuery = _ref.read(searchQueryProvider);
      asked = (currentListId, sortMode, searchQuery ?? '');

      final page = await _dataSource.loadItems(
        listId: currentListId,
        sortMode: sortMode,
        searchQuery: searchQuery,
      );

      // Disposed mid-load (a context switch invalidates itemsProvider): the
      // replacement notifier has its own load, and writing here would throw.
      if (!mounted || generation != _loadGeneration) return;
      final items = _withoutRemoved(page.items);
      _held = asked;
      _listOrder = [for (final item in items) item.id];
      state = AsyncValue.data(items);
      _ref.read(itemsTotalCountProvider.notifier).state = page.totalCount;
      _ref.read(itemsHasMoreProvider.notifier).state = page.hasMore;
      _updateCaches(items, currentListId);
    } catch (e, stack) {
      if (!mounted || generation != _loadGeneration) return;
      _held = asked;
      _listOrder = [];
      state = AsyncValue.error(e, stack);
    } finally {
      _loading = false;
    }
  }

  List<Item> _withoutRemoved(List<Item> items) =>
      items.where((item) => !_removedIds.contains(item.id)).toList();

  /// Update the item cache and list index for freshly fetched items.
  /// Preserve detail-enriched items (html loaded) — list items don't carry
  /// detail content, so blindly overwriting would discard loaded detail.
  void _updateCaches(List<Item> items, String listId) {
    final indexUpdate = <String, String>{};
    _ref.read(itemCacheProvider.notifier).update((cache) {
      final updated = Map<String, Item>.from(cache);
      for (final item in items) {
        final existing = updated[item.id];
        if (existing != null && existing.html != null) {
          // Keep the detail-enriched version but update list-level fields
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
    _ref
        .read(itemToListIndexProvider.notifier)
        .update((state) => {...state, ...indexUpdate});
  }

  /// Fetch the next page and append it to the current list.
  /// No-op while another load is in flight, when there is nothing more to
  /// load, or when the current state is not data (loading/error).
  Future<void> loadMore() async {
    // A fresh load puts its first page in the place of the pages held, which
    // this page would follow.
    if (_loading || _loadQueued) return;
    final current = state.valueOrNull;
    if (current == null) return;
    if (!_ref.read(itemsHasMoreProvider)) return;
    if (_ref.read(itemsLoadingMoreProvider)) return;

    // The page goes on from those held, so it is asked for as they were: the
    // lists can have come with another sort order since.
    final held = _held;
    final currentListId = _ref.read(currentListIdProvider);
    if (held == null || held.$1 != currentListId) return;
    final (_, sortMode, searchQuery) = held;

    _ref.read(itemsLoadingMoreProvider.notifier).state = true;
    final generation = _loadGeneration;
    try {
      final page = await _dataSource.loadItems(
        listId: currentListId,
        sortMode: sortMode,
        searchQuery: searchQuery.isEmpty ? null : searchQuery,
        // Injected items (deep-link navigation) aren't part of the server's
        // ordering — don't let them shift the page offset.
        offset: _listOrder.length,
      );

      // Context may have changed while the fetch was in flight: notifier
      // disposed (company switch), a newer load started (refresh, sort or
      // search change), or a different list selected. Drop stale results.
      if (!mounted) return;
      if (generation != _loadGeneration) return;
      if (_ref.read(currentListIdProvider) != currentListId) return;
      final latest = state.valueOrNull;
      if (latest == null) return;

      final listed = _listOrder.toSet();
      _listOrder = [
        ..._listOrder,
        for (final item in _withoutRemoved(page.items))
          if (!listed.contains(item.id)) item.id,
      ];
      final existingIds = latest.map((i) => i.id).toSet();
      final fresh =
          _withoutRemoved(page.items)
              .where((i) => !existingIds.contains(i.id))
              .toList();
      state = AsyncValue.data([...latest, ...fresh]);
      _ref.read(itemsTotalCountProvider.notifier).state = page.totalCount;
      _ref.read(itemsHasMoreProvider.notifier).state = page.hasMore;
      _updateCaches(fresh, currentListId);
    } catch (_) {
      // Keep what's loaded; the footer button remains for a manual retry.
    } finally {
      // After disposal _ref reads throw, and the replacement notifier clears
      // the flag. So does what made this page out of date, and the flag can be
      // that of a newer page by now.
      if (mounted && generation == _loadGeneration) {
        _ref.read(itemsLoadingMoreProvider.notifier).state = false;
      }
    }
  }

  /// Reload items from data source.
  /// If a load is already in flight, waits for it to finish then starts
  /// a fresh load — this ensures callers always get data for the current
  /// list context (which may have changed during the previous load). Callers
  /// that wait for the same load share the one that follows it.
  Future<void> refresh() {
    if (_loadQueued) return _lastLoad;
    _loadQueued = true;
    return _lastLoad = _lastLoad.then((_) {
      _loadQueued = false;
      return _doLoad();
    });
  }

  /// Holds no items: there is no list to show, and the next one that is shown
  /// must not start with the items of the last.
  void _clear() {
    _loadGeneration++;
    _listOrder = [];
    state = const AsyncValue.data([]);
    _ref.read(itemsTotalCountProvider.notifier).state = 0;
    _ref.read(itemsHasMoreProvider.notifier).state = false;
    _ref.read(itemsLoadingMoreProvider.notifier).state = false;
  }

  /// Loads the list that is shown, or holds no items where there is none. A
  /// load that has yet to choose its list does so itself.
  void _followShownList() {
    if (_choosingList) return;
    if (!_ref.read(noListIsShownProvider)) {
      unawaited(refresh());
      return;
    }
    // Not at once: this may be called while widgets build.
    scheduleMicrotask(() {
      if (mounted && _ref.read(noListIsShownProvider)) _clear();
    });
  }

  /// Whether an item with [itemId] is in the currently loaded items.
  bool containsItem(String itemId) {
    return state.valueOrNull?.any((item) => item.id == itemId) ?? false;
  }

  /// Inject an item into the current list (e.g. for deep-link navigation to
  /// an item beyond the loaded page). Appends to the end if not already present.
  void injectItem(Item item) {
    _removedIds.remove(item.id);
    final current = state.valueOrNull ?? [];
    if (current.any((i) => i.id == item.id)) return;
    state = AsyncValue.data([...current, item]);
  }

  /// Optimistically remove an item from the current list without re-fetching.
  /// Pages leave it out until the next fresh load is started.
  void removeItem(String itemId) {
    _listOrder.remove(itemId);
    _removedIds.add(itemId);
    final current = state.valueOrNull;
    // Nothing loaded yet, or the load failed: not the same as an empty list.
    if (current == null) return;
    state = AsyncValue.data(
      current.where((item) => item.id != itemId).toList(),
    );
  }

  /// Remove references to deleted items from all items' relatedItemIds
  Future<void> cleanupRelatedItemReferences(Set<String> validItemIds) async {
    final items = state.value;
    if (items == null) return;

    final updated =
        items.map((item) {
          final cleanedRelated =
              item.relatedItemIds
                  .where((id) => validItemIds.contains(id))
                  .toList();
          if (cleanedRelated.length != item.relatedItemIds.length) {
            return item.copyWith(relatedItemIds: cleanedRelated);
          }
          return item;
        }).toList();

    state = AsyncValue.data(updated);
  }
}
