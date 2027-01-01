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
    state = loaded;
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
  Future<bool> updateConfig(ListConfig config) async {
    if (_find(config.uuid) == null) return false;
    try {
      await _dataSource.updateList(config.uuid, config);
    } catch (_) {
      return false;
    }
    _replace(config.uuid, (_) => config);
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
    // The clean-up below would go to the new context. The old one's lists keep
    // their references to the deleted list (TD-005).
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

  /// Sanitize configs by removing references to deleted lists
  Future<void> sanitizeConfigs(Set<String> validListIds) async {
    final configs = state.valueOrNull;
    if (configs == null) return;

    var needsUpdate = false;
    final updated = configs.map((config) {
      final cleanedSwipeActions = Map<String, String>.from(config.swipeActions);
      cleanedSwipeActions
          .removeWhere((_, targetId) => !validListIds.contains(targetId));

      final cleanedButtons = Map<String, String>.from(config.buttons);
      cleanedButtons
          .removeWhere((_, targetId) => !validListIds.contains(targetId));

      final cleanedCardIcons = config.cardIcons
          .where((entry) => validListIds.contains(entry.targetListId))
          .toList();

      if (cleanedSwipeActions.length != config.swipeActions.length ||
          cleanedButtons.length != config.buttons.length ||
          cleanedCardIcons.length != config.cardIcons.length) {
        needsUpdate = true;
        return config.copyWith(
          swipeActions: cleanedSwipeActions,
          buttons: cleanedButtons,
          cardIcons: cleanedCardIcons,
        );
      }
      return config;
    }).toList();

    if (needsUpdate) {
      for (final config in updated) {
        await _dataSource.updateList(config.uuid, config);
        // The data source now serves another context: send it no more of these.
        if (!mounted) return;
      }
      state = AsyncValue.data(updated);
    }
  }
}
