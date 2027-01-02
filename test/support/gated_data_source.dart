import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/in_memory_data_source.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/models/item.dart';
import 'package:status_card_list/models/list_config.dart';

/// An in-memory data source whose calls can be held open, so that a test can
/// act (switch context, dispose a provider) while one is in flight.
class GatedDataSource extends InMemoryDataSource {
  GatedDataSource(super.prefs);

  static Future<GatedDataSource> create() async {
    SharedPreferences.setMockInitialValues({});
    final source = GatedDataSource(await SharedPreferences.getInstance());
    await source.initialize();
    return source;
  }

  final _calls = <String, int>{};
  final _gates = <String, Completer<void>>{};
  final _answerGates = <Completer<void>>[];

  /// When set, how many items a page holds; without it one holds them all.
  int? pageSize;

  /// What the last [loadItems] searched for, which finds every item here.
  String? lastSearch;

  /// How many times [method] was called.
  int calls(String method) => _calls[method] ?? 0;

  /// Holds the next call of [method] until the returned completer completes;
  /// completing it with an error fails that call.
  Completer<void> holdNext(String method) =>
      _gates[method] = Completer<void>();

  /// Holds the answer of the next [loadItems], which is read at once, so that
  /// it is out of date if the data changes before the completer completes.
  /// Called again before that load, it holds the one after.
  Completer<void> holdNextAnswer() {
    final gate = Completer<void>();
    _answerGates.add(gate);
    return gate;
  }

  Future<void> _enter(String method) async {
    _calls[method] = calls(method) + 1;
    await _gates.remove(method)?.future;
  }

  @override
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  }) async {
    lastSearch = searchQuery;
    await _enter('loadItems');
    final answerGate = _answerGates.isEmpty ? null : _answerGates.removeAt(0);
    final page = await super.loadItems(
      listId: listId,
      sortMode: sortMode,
      limit: limit,
      offset: offset,
      searchQuery: searchQuery,
    );
    await answerGate?.future;
    final size = pageSize;
    if (size == null) return page;
    return ItemsPage(
      items: page.items.skip(offset).take(size).toList(),
      totalCount: page.items.length,
      hasMore: page.items.length > offset + size,
      offset: offset,
    );
  }

  @override
  Future<List<ListConfig>> loadLists() async {
    await _enter('loadLists');
    return super.loadLists();
  }

  @override
  Future<Map<String, dynamic>> getStatus() async {
    await _enter('getStatus');
    return super.getStatus();
  }

  @override
  Future<void> updateList(String listId, ListConfig config) async {
    await _enter('updateList');
    await super.updateList(listId, config);
  }

  @override
  Future<void> updateListFields(
    String listId,
    ListConfig config,
    Set<String> fields,
  ) async {
    await _enter('updateListFields');
    await super.updateListFields(listId, config, fields);
  }

  @override
  Future<ListConfig> createList({
    required String name,
    String? iconName,
    String? color,
  }) async {
    await _enter('createList');
    return super.createList(name: name, iconName: iconName, color: color);
  }

  @override
  Future<void> deleteList(String listId) async {
    await _enter('deleteList');
    await super.deleteList(listId);
  }

  @override
  Future<void> updateItemPosition({
    required String listId,
    required String itemId,
    required int newPosition,
  }) async {
    await _enter('updateItemPosition');
    await super.updateItemPosition(
      listId: listId,
      itemId: itemId,
      newPosition: newPosition,
    );
  }

  @override
  Future<Item> loadItemDetail(String itemId) async {
    await _enter('loadItemDetail');
    return super.loadItemDetail(itemId);
  }

  @override
  Future<bool> moveItem({
    required String itemId,
    required String fromListId,
    required String targetListId,
  }) async {
    await _enter('moveItem');
    return super.moveItem(
      itemId: itemId,
      fromListId: fromListId,
      targetListId: targetListId,
    );
  }

  @override
  Future<String?> findListContainingItem(String itemId) async {
    await _enter('findListContainingItem');
    return super.findListContainingItem(itemId);
  }
}
