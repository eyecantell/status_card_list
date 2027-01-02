import '../models/item.dart';
import '../models/list_config.dart';
import 'items_page.dart';

abstract class CardListDataSource {
  /// Initialize the data source (called once at startup).
  Future<void> initialize();

  /// Load a page of items for a list. Items may have null html (load via loadItemDetail).
  /// Sorting is handled by the DataSource (server-side for HTTP, local for in-memory).
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  });

  /// Load full detail for a single item (html populated). Used on card expand.
  Future<Item> loadItemDetail(String itemId);

  /// Move an item between lists. Returns true on success.
  Future<bool> moveItem({
    required String itemId,
    required String fromListId,
    required String targetListId,
  });

  /// Update item position within a list (for drag-to-reorder).
  /// [newPosition] is the index the item gets among the items that [loadItems]
  /// gives for the list in manual order with no search. A data source that
  /// leaves items out of those, such as by a filter of its own, has to work out
  /// the place among all items itself.
  Future<void> updateItemPosition({
    required String listId,
    required String itemId,
    required int newPosition,
  });

  /// Load all list configurations, hidden ones included. A swipe action, button
  /// or card icon that points at a list that is not among them is not shown.
  Future<List<ListConfig>> loadLists();

  /// Update a list's configuration (sort mode, name, icon, color, etc.).
  Future<void> updateList(String listId, ListConfig config);

  /// Update only specific fields of a list's configuration. [fields] are
  /// JSON keys as produced by [ListConfig.toJson]. Sending a partial payload
  /// avoids clobbering fields another session may have changed (e.g. a
  /// rename) with this client's cached copy. Default implementation falls
  /// back to a full [updateList] for data sources without partial support;
  /// two saves of one list at the same time can then undo each other.
  Future<void> updateListFields(
    String listId,
    ListConfig config,
    Set<String> fields,
  ) =>
      updateList(listId, config);

  /// Find which list contains a given item. Returns list ID or null.
  /// Used for related item navigation.
  Future<String?> findListContainingItem(String itemId);

  /// Get status info (counts per list, last sync, connection health, etc.).
  Future<Map<String, dynamic>> getStatus();

  /// The default list ID to select on startup (e.g. the "inbox" list).
  String get defaultListId;

  /// Create a new list. Returns the created list config.
  Future<ListConfig> createList({required String name, String? iconName, String? color});

  /// Delete a list by ID.
  Future<void> deleteList(String listId);

  /// Bulk-move all items matching the current view from one list to another.
  /// Returns the number of items moved.
  Future<int> bulkMoveItems({
    required String sourceListId,
    required String targetListId,
    String? searchQuery,
  });

  /// Dispose resources.
  Future<void> dispose();
}
