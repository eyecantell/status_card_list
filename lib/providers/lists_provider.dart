import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/list_config.dart';
import '../models/item.dart';
import '../data_source/card_list_data_source.dart';
import 'data_source_provider.dart';
import 'items_provider.dart';

/// Provider for all list configs, managed by ListConfigsNotifier
final listConfigsProvider =
    StateNotifierProvider<ListConfigsNotifier, AsyncValue<List<ListConfig>>>(
        (ref) {
  final dataSource = ref.watch(dataSourceProvider);
  return ListConfigsNotifier(dataSource);
});

/// Provider for current list ID selection.
///
/// A list that is hidden or not there is never shown: once the lists have
/// loaded, `itemsProvider` sets this to the first visible list, the one that
/// [currentListConfigProvider] names, and loads its items. Where every list is
/// hidden, or there is none, it stays as it was set.
final currentListIdProvider = StateProvider<String>((ref) {
  final ds = ref.read(dataSourceProvider);
  return ds.defaultListId;
});

/// Provider for visible (non-hidden) list configs
final visibleListConfigsProvider = Provider<List<ListConfig>>((ref) {
  final configs = ref.watch(listConfigsProvider).valueOrNull ?? [];
  return configs.where((c) => !c.isHidden).toList();
});

/// Provider for current list config (derived from currentListIdProvider)
/// Falls back to the first visible list if that one is hidden or not there;
/// [currentListIdProvider] then follows.
final currentListConfigProvider = Provider<ListConfig?>((ref) {
  final currentId = ref.watch(currentListIdProvider);
  final configsAsync = ref.watch(listConfigsProvider);
  return configsAsync.when(
    data: (configs) {
      try {
        final config = configs.firstWhere((c) => c.uuid == currentId);
        if (config.isHidden) {
          final visible = configs.where((c) => !c.isHidden);
          return visible.isNotEmpty ? visible.first : null;
        }
        return config;
      } catch (_) {
        final visible = configs.where((c) => !c.isHidden);
        return visible.isNotEmpty ? visible.first : null;
      }
    },
    loading: () => null,
    error: (_, __) => null,
  );
});

/// Whether [currentListIdProvider] names another list than the one shown.
final currentListIsNotShownProvider = Provider<bool>((ref) {
  final shown = ref.watch(currentListConfigProvider);
  return shown != null && shown.uuid != ref.watch(currentListIdProvider);
});

/// Whether the lists have loaded and there is none to show: all are hidden, or
/// there are none. `itemsProvider` then holds no items.
final noListIsShownProvider = Provider<bool>(
  (ref) =>
      ref.watch(listConfigsProvider).hasValue &&
      ref.watch(currentListConfigProvider) == null,
);

/// Provider for items in the current list (merges with cache for HTML)
final itemsForCurrentListProvider = Provider<List<Item>>((ref) {
  final cache = ref.watch(itemCacheProvider);
  return ref.watch(itemsProvider).when(
    data: (items) => items.map((item) {
      final cached = cache[item.id];
      // Preserve HTML from cache if the current item doesn't have it
      if (cached?.html != null && item.html == null) {
        return item.copyWith(html: cached!.html);
      }
      return item;
    }).toList(),
    loading: () => [],
    error: (_, __) => [],
  );
});

/// StateNotifier for managing list configurations.
///
/// A context switch replaces this notifier, perhaps while a call is in flight.
/// Writing state after that throws, so each method checks [mounted] after its
/// await. A write the data source has accepted still stands.
class ListConfigsNotifier extends StateNotifier<AsyncValue<List<ListConfig>>> {
  final CardListDataSource _dataSource;

  ListConfigsNotifier(this._dataSource) : super(const AsyncValue.loading()) {
    _load();
  }

  Future<void> _load() async {
    state = const AsyncValue.loading();
    final loaded = await AsyncValue.guard(_dataSource.loadLists);
    if (!mounted) return;
    // A list deleted earlier can still be pointed at: where the context was
    // switched, or the lists had failed to load, its clean-up was not done.
    state = loaded.whenData((configs) {
      final ids = {for (final config in configs) config.uuid};
      return [for (final config in configs) config.pointingOnlyAt(ids)];
    });
  }

  /// Reload configs from data source
  Future<void> refresh() => _load();

  ListConfig? _find(String listId) => (state.valueOrNull ?? [])
      .where((config) => config.uuid == listId)
      .firstOrNull;

  /// Changes one list in the lists as they now are: another call may have
  /// changed them while a save was under way.
  void _replace(String listId, ListConfig Function(ListConfig) change) {
    if (!mounted) return;
    final configs = state.valueOrNull;
    if (configs == null) return;
    state = AsyncValue.data([
      for (final config in configs)
        config.uuid == listId ? change(config) : config,
    ]);
  }

  /// Update a single config. Returns whether it was saved; when it was not, the
  /// lists stay as they were.
  ///
  /// Pass as [from] the config that [config] was made from. Only the fields
  /// that differ are then changed, so that another save of the same list, such
  /// as of its sort order, is not undone. A [ListConfig.stageOrder] is not
  /// changed that way. Without [from], [config] takes the place of the whole
  /// list.
  Future<bool> updateConfig(ListConfig config, {ListConfig? from}) async {
    final current = _find(config.uuid);
    if (current == null) return false;
    final fields = from == null ? null : config.fieldsChangedFrom(from);
    if (fields != null && fields.isEmpty) return true;
    ListConfig change(ListConfig list) =>
        fields == null ? config : list.withFieldsOf(config, fields);
    try {
      await (fields == null
          ? _dataSource.updateList(config.uuid, config)
          : _saveFields(change(current), fields));
    } catch (_) {
      return false;
    }
    _replace(config.uuid, change);
    return true;
  }

  /// Create a new list and add it to state
  Future<ListConfig> createConfig({required String name}) async {
    final config = await _dataSource.createList(name: name);
    if (!mounted) return config;
    final configs = state.valueOrNull;
    // With no lists loaded, this one alone would pass for all of them.
    if (configs != null) state = AsyncValue.data([...configs, config]);
    return config;
  }

  /// Delete a list and remove it from state
  Future<void> deleteConfig(String listId) async {
    await _dataSource.deleteList(listId);
    // The clean-up below would go to the new context. The old one's lists are
    // cleaned when they load again.
    if (!mounted) return;
    final configs = state.valueOrNull;
    if (configs == null) return;
    final updated = configs.where((c) => c.uuid != listId).toList();
    state = AsyncValue.data(updated);
    // Sanitize remaining configs to remove references to deleted list
    final validIds = updated.map((c) => c.uuid).toSet();
    await sanitizeConfigs(validIds);
  }

  /// Set sort mode for a specific list. Sends a partial update (sort_mode
  /// only) so a stale cached config can't clobber fields another session
  /// changed (e.g. a rename). Returns whether it was saved; when it was not,
  /// the lists stay as they were.
  Future<bool> setSortMode(String listId, String mode) async {
    final updated = _find(listId)?.copyWith(sortMode: mode);
    if (updated == null) return false;
    try {
      await _dataSource.updateListFields(listId, updated, {'sort_mode'});
    } catch (_) {
      return false;
    }
    _replace(listId, (config) => config.copyWith(sortMode: mode));
    return true;
  }

  /// Takes what points at a list that is not in [validListIds] out of the
  /// other lists, and saves those that had any. One whose save fails is clean
  /// here all the same, and is cleaned again each time the lists load. So the
  /// saves stop where the lists load again meanwhile: what the lists were
  /// before that may be out of date.
  Future<void> sanitizeConfigs(Set<String> validListIds) async {
    final configs = state.valueOrNull;
    if (configs == null) return;
    final cleaned = [
      for (final config in configs) config.pointingOnlyAt(validListIds),
    ];
    final changed = {
      for (final (index, config) in cleaned.indexed)
        if (!identical(config, configs[index]))
          config: config.fieldsChangedFrom(configs[index]),
    };
    if (changed.isEmpty) return;
    state = AsyncValue.data(cleaned);
    for (final MapEntry(key: config, value: fields) in changed.entries) {
      ListConfig? sent;
      while (true) {
        // As it now is: null where it is gone, or the lists load
        final now = _find(config.uuid);
        if (now == null) break;
        // Once more only where the person set these fields during the save,
        // which can have undone that
        if (sent != null &&
            !now.fieldsChangedFrom(sent).any(fields.contains)) {
          break;
        }
        sent = now;
        try {
          await _saveFields(now, fields);
        } catch (e) {
          debugPrint('A list still points at a deleted one, not saved: $e');
          if (!mounted) return;
          break;
        }
        // The data source now serves another context: send it no more of these.
        if (!mounted) return;
      }
    }
  }

  /// Saves [fields] of [config] alone, so that no other change to the list is
  /// undone. The name goes with them: a server that keeps none of the others
  /// may refuse a save with nothing in it that it knows.
  Future<void> _saveFields(ListConfig config, Set<String> fields) =>
      _dataSource.updateListFields(config.uuid, config, {'name', ...fields});
}
