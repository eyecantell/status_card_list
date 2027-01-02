import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/item.dart';
import 'context_provider.dart';
import 'data_source_provider.dart';
import 'items_provider.dart';
import 'kanban_providers.dart';
import 'lists_provider.dart';

final actionsProvider = Provider<CardListActions>((ref) {
  return CardListActions(ref);
});

class CardListActions {
  final Ref _ref;
  CardListActions(this._ref);

  Future<bool> moveItem(String itemId, String fromListId, String targetListId) async {
    final ds = _ref.read(dataSourceProvider);
    final switched = contextSwitchCheck(_ref.read(contextVersion.notifier));
    final success = await ds.moveItem(
      itemId: itemId,
      fromListId: fromListId,
      targetListId: targetListId,
    );
    if (success && !switched()) {
      _ref.read(itemToListIndexProvider.notifier).update((state) =>
        {...state, itemId: targetListId});
      // Stamp movedAt optimistically in the cache
      _ref.read(itemCacheProvider.notifier).update((state) {
        final existing = state[itemId];
        if (existing == null) return state;
        return {...state, itemId: existing.copyWith(movedAt: DateTime.now())};
      });
      _updateList(itemId, targetListId);
      _updateColumns(itemId, fromListId, targetListId);
      _ref.invalidate(listCountsProvider);
    }
    return success;
  }

  /// Brings the list view in line with a move, which may have been made on the
  /// board.
  void _updateList(String itemId, String targetListId) {
    final items = _ref.read(itemsProvider.notifier);
    items.removeItem(itemId);
    // Loaded again where the item went, for its place in the order.
    if (_ref.read(currentListIdProvider) == targetListId) {
      unawaited(items.refresh());
    }
  }

  /// Brings the board in line with a move, if it is on screen: the move may
  /// have been made in the list view, or have outlasted a change of view.
  void _updateColumns(String itemId, String fromListId, String targetListId) {
    final source = kanbanItemsProvider(fromListId);
    if (_ref.exists(source)) {
      final column = _ref.read(source);
      final notifier = _ref.read(source.notifier);
      // At once: the card must not show in both columns.
      if (column is AsyncData) notifier.removeItem(itemId);
      // A load under way may have been answered before the move.
      if (column is! AsyncData || column.isLoading || notifier.isLoadUnderWay) {
        _ref.invalidate(source);
      }
    }
    // Asked first, since a debug build creates, and so loads, what it is told
    // to invalidate.
    final target = kanbanItemsProvider(targetListId);
    if (_ref.exists(target)) _ref.invalidate(target);
  }

  /// Takes back a move of [itemId] from [fromListId] to [targetListId].
  Future<bool> undoMove(String itemId, String fromListId, String targetListId) =>
      moveItem(itemId, targetListId, fromListId);

  /// Moves an item to another place in the list view's list. Throws when that
  /// is not saved; the list is then as it was.
  Future<void> reorderItems(String listId, int oldIndex, int newIndex) async {
    final ds = _ref.read(dataSourceProvider);
    final items = _ref.read(itemsProvider).value ?? [];
    if (oldIndex < items.length) {
      final adjustedNew = oldIndex < newIndex ? newIndex - 1 : newIndex;
      final switched = contextSwitchCheck(_ref.read(contextVersion.notifier));
      final itemId = items[oldIndex].id;
      await ds.updateItemPosition(
        listId: listId,
        itemId: itemId,
        newPosition: _ref
            .read(itemsProvider.notifier)
            .placeInList(itemId, adjustedNew),
      );
      // The new context has nothing of this to show
      if (switched()) return;
      await _ref.read(itemsProvider.notifier).refresh();
      if (switched()) return;
      // Invalidate kanban cache so it picks up new positions
      _ref.invalidate(kanbanItemsProvider(listId));
    }
  }

  Future<int> bulkMoveItems(String sourceListId, String targetListId) async {
    final ds = _ref.read(dataSourceProvider);
    final searchQuery = _ref.read(searchQueryProvider);
    final count = await ds.bulkMoveItems(
      sourceListId: sourceListId,
      targetListId: targetListId,
      searchQuery: searchQuery,
    );
    if (count > 0) {
      await _ref.read(itemsProvider.notifier).refresh();
      _ref.invalidate(listCountsProvider);
    }
    return count;
  }

  Future<Item> loadItemDetail(String itemId) async {
    // Return cached item if detail (html) is already loaded
    final cached = _ref.read(itemCacheProvider)[itemId];
    if (cached != null && cached.html != null) return cached;

    final ds = _ref.read(dataSourceProvider);
    final switched = contextSwitchCheck(_ref.read(contextVersion.notifier));
    final detail = await ds.loadItemDetail(itemId);
    if (switched()) return detail;
    _ref.read(itemCacheProvider.notifier).update((state) {
      final updated = Map<String, Item>.from(state);
      updated[itemId] = detail;
      return updated;
    });
    return detail;
  }
}
