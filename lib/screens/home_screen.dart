import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/list_config.dart';
import '../models/sort_option.dart';
import '../providers/actions_provider.dart';
import '../providers/context_provider.dart';
import '../providers/items_provider.dart';
import '../providers/lists_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/kanban_providers.dart';
import '../providers/view_mode_provider.dart';
import '../widgets/context_switch.dart';
import '../widgets/drawer_menu.dart';
import '../widgets/kanban_board.dart';
import '../widgets/move_messages.dart';
import '../widgets/list_settings_dialog.dart';
import '../models/card_list_config.dart';
import '../status_card_list_example.dart';

class HomeScreen extends ConsumerStatefulWidget {
  final CardListConfig? cardListConfig;

  const HomeScreen({super.key, this.cardListConfig});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey _scrollTargetKey = GlobalKey();
  bool _isSearching = false;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  /// Infinite scroll: fetch the next page when nearing the bottom.
  /// loadMore() itself guards against duplicate/pointless fetches.
  void _maybeLoadMore() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 600) {
      ref.read(itemsProvider.notifier).loadMore();
    }
  }

  /// Footer below the last card: shows load progress while more pages exist.
  /// The explicit button covers cases infinite scroll can't reach (e.g. the
  /// loaded page doesn't fill the viewport, or a failed fetch needs a retry).
  Widget? _buildLoadMoreFooter() {
    final hasMore = ref.watch(itemsHasMoreProvider);
    if (!hasMore) return null;
    final loadingMore = ref.watch(itemsLoadingMoreProvider);
    final loadedCount = ref.watch(itemsProvider).valueOrNull?.length ?? 0;
    final totalCount = ref.watch(itemsTotalCountProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child:
          loadingMore
              ? const Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              )
              : Center(
                child: TextButton(
                  onPressed: () => ref.read(itemsProvider.notifier).loadMore(),
                  child: Text(
                    'Showing $loadedCount of $totalCount · Load more',
                  ),
                ),
              ),
    );
  }

  /// Scroll to the pending scroll target. Retries once if the target widget
  /// hasn't been laid out yet (e.g. after injecting a navigated-to item).
  void _scrollToTarget(WidgetRef ref, {int retries = 1}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _scrollTargetKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          alignment: 0.2,
        );
        clearPendingScroll(ref);
      } else if (retries > 0) {
        // Target widget not yet laid out — retry after the next frame.
        _scrollToTarget(ref, retries: retries - 1);
      } else {
        clearPendingScroll(ref);
      }
    });
  }

  /// Loads all that the screen needs again: what stopped the lists may have
  /// stopped the rest, and the cards wait for the lists to know their order.
  void _retryFromStart() {
    // A next page under way leaves this true, and the new notifier may not
    // write to it while it is created (TD-011).
    ref.read(itemsLoadingMoreProvider.notifier).state = false;
    ref.invalidate(listConfigsProvider);
    ref.invalidate(itemsProvider);
    ref.invalidate(listCountsProvider);
    ref.invalidate(dataContextsProvider);
  }

  void _startSearch() {
    setState(() {
      _isSearching = true;
    });
  }

  /// Closes the search box, without a word to the search itself.
  void _closeSearchBox() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _isSearching = false;
    });
  }

  void _stopSearch() {
    _closeSearchBox();
    ref.read(searchQueryProvider.notifier).state = null;
    ref.read(itemsProvider.notifier).refresh();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      final query = value.trim().isEmpty ? null : value.trim();
      ref.read(searchQueryProvider.notifier).state = query;
      ref.read(itemsProvider.notifier).refresh();
    });
  }

  /// Returns whether the move succeeded — StatusCard uses `false` to animate
  /// the card back into place instead of leaving it dismissed.
  Future<bool> _handleStatusChange(
    BuildContext context,
    item,
    String targetListUuid,
  ) async {
    final currentListId = ref.read(currentListIdProvider);
    final allConfigs = ref.read(listConfigsProvider).valueOrNull ?? [];
    final messenger = ScaffoldMessenger.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Note: permanent-delete confirmation happens inside StatusCard
    // (_triggerAction), BEFORE the card animates away — by the time this
    // callback runs the move is already confirmed.
    ref.read(expandedItemIdProvider.notifier).state = null;

    final actions = ref.read(actionsProvider);
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    bool success;
    try {
      success = await actions.moveItem(
        item.id,
        currentListId,
        targetListUuid,
      );
    } catch (_) {
      success = false;
    }

    if (!success) {
      // Deliberately not gated on `mounted`: the messenger was captured
      // before the await, and the failure must be visible even if the user
      // navigated away mid-move.
      showMoveFailedMessage(messenger, item.title);
      return false;
    }

    if (mounted) {
      showMovedMessage(
        messenger,
        isDark: isDark,
        actions: actions,
        switched: switched,
        itemId: item.id,
        itemTitle: item.title,
        fromListId: currentListId,
        targetListId: targetListUuid,
        targetConfig: allConfigs.firstWhere(
          (c) => c.uuid == targetListUuid,
          orElse: () => allConfigs.first,
        ),
      );
    }
    return true;
  }

  /// The lists with a place being saved, until their cards have loaded again:
  /// what is on screen till then is the order before it.
  final _reordering = <(ItemsNotifier, String)>{};

  /// Whether the list on screen is in manual order with no search on, and not
  /// still showing cards that were loaded in another order, by a search or for
  /// another list: a place among those says nothing of the place to save.
  bool _canReorder() =>
      (ref.read(searchQueryProvider) ?? '').isEmpty &&
      ref.read(currentListConfigProvider)?.sortMode == SortOption.manual.id &&
      ref
          .read(itemsProvider.notifier)
          .holdsManualOrderOf(ref.read(currentListIdProvider));

  void _handleReorder(int oldIndex, int newIndex) async {
    // The order may have changed during the drag
    if (!_canReorder()) return;
    final currentListId = ref.read(currentListIdProvider);
    final reordering = (ref.read(itemsProvider.notifier), currentListId);
    if (!_reordering.add(reordering)) return;
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    final messenger = ScaffoldMessenger.of(context);

    try {
      await ref
          .read(actionsProvider)
          .reorderItems(currentListId, oldIndex, newIndex);
    } catch (_) {
      showOrderNotSavedMessage(messenger, switched: switched());
    } finally {
      _reordering.remove(reordering);
    }
  }

  void _handleNavigateToItem(
    BuildContext context,
    String targetListUuid,
    String itemId,
  ) async {
    final target =
        ref
            .read(visibleListConfigsProvider)
            .where((list) => list.uuid == targetListUuid)
            .firstOrNull;
    // Where there is none, navigateToItem says that the item is not available.
    if (target != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Navigated to ${target.name}')),
      );
    }

    await navigateToItem(ref, targetListUuid, itemId);
    // Scroll is handled reactively via ref.listen on pendingScrollItemIdProvider in build()
  }

  void _handleSwitchList(String listUuid) {
    if (listUuid == '__create_new__') {
      widget.cardListConfig?.onCreateList?.call();
      return;
    }
    ScaffoldMessenger.of(context).clearSnackBars();
    // Exit search mode when switching lists
    if (_isSearching) _stopSearch();
    // Switch to list view when a list is explicitly selected
    ref.read(viewModeProvider.notifier).set('list');
    ref.read(currentListIdProvider.notifier).state = listUuid;
    ref.read(expandedItemIdProvider.notifier).state = null;
    ref.read(navigatedItemIdProvider.notifier).state = null;
    // Refresh items for the new list
    ref.read(itemsProvider.notifier).refresh();
  }

  void _showSettingsDialog(BuildContext context, ListConfig config) {
    final allConfigs = ref.read(listConfigsProvider).valueOrNull ?? [];
    final isDeletable =
        widget.cardListConfig?.isListDeletable?.call(config) ?? false;
    final messenger = ScaffoldMessenger.of(context);
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));

    showDialog(
      context: context,
      builder:
          (context) => ListSettingsDialog(
            listConfig: config,
            allConfigs: allConfigs,
            isDeletable: isDeletable,
            onDelete:
                isDeletable
                    ? () {
                      // As for a save below
                      if (switched()) {
                        showSaveFailedMessage(
                          messenger,
                          config.name,
                          switched: true,
                          verb: 'delete',
                        );
                        return;
                      }
                      widget.cardListConfig?.onDeleteList?.call(config.uuid);
                    }
                    : null,
            onSave: (updatedConfig) async {
              // The new context may have a list with the same id
              final saved =
                  !switched() &&
                  await ref
                      .read(listConfigsProvider.notifier)
                      .updateConfig(updatedConfig);
              if (!saved) {
                showSaveFailedMessage(
                  messenger,
                  'the settings of ${config.name}',
                  switched: switched(),
                );
              }
            },
          ),
    );
  }

  void _handleExpand(String itemId) async {
    // Toggle expand state
    final currentExpanded = ref.read(expandedItemIdProvider);
    final willExpand = currentExpanded != itemId;
    ref.read(expandedItemIdProvider.notifier).state =
        willExpand ? itemId : null;
    if (!willExpand) return; // collapsing — nothing to load

    // Load detail if html is null
    final cache = ref.read(itemCacheProvider);
    final item = cache[itemId];
    if (item != null && item.html == null) {
      // Failure is tracked in detailLoadFailedProvider — the expanded card
      // renders an error + retry instead of spinning forever.
      await loadItemDetailTracked(ref, itemId);
      // No refresh needed - itemsForCurrentListProvider watches itemCacheProvider
    }
  }

  void _setSortMode(String modeId) async {
    final currentListId = ref.read(currentListIdProvider);
    final messenger = ScaffoldMessenger.of(context);
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    final saved = await ref
        .read(listConfigsProvider.notifier)
        .setSortMode(currentListId, modeId);
    if (!saved) {
      showSaveFailedMessage(
        messenger,
        'the sort order',
        switched: switched(),
      );
      return;
    }
    if (!mounted || switched()) return;
    // Refresh items with new sort mode
    ref.read(itemsProvider.notifier).refresh();
  }

  /// The drawer of a screen that has no lists to show.
  Widget _drawerWithoutLists({VoidCallback? onCreateList}) => DrawerMenu(
    listConfigs: const [],
    currentListUuid: '',
    onListSelected: (_) {},
    drawerItems: widget.cardListConfig?.drawerItems,
    drawerHeader: widget.cardListConfig?.drawerHeader,
    onContextChanged: widget.cardListConfig?.onContextChanged,
    onCreateList: onCreateList,
  );

  @override
  Widget build(BuildContext context) {
    final currentConfig = ref.watch(currentListConfigProvider);
    final currentItems = ref.watch(itemsForCurrentListProvider);
    final allConfigs = ref.watch(listConfigsProvider).valueOrNull ?? [];
    final itemCache = ref.watch(itemCacheProvider);
    final itemToListIndex = ref.watch(itemToListIndexProvider);
    final counts = ref.watch(listCountsProvider).valueOrNull ?? {};
    final currentListId = ref.watch(currentListIdProvider);
    final expandedItemId = ref.watch(expandedItemIdProvider);
    final navigatedItemId = ref.watch(navigatedItemIdProvider);
    final pendingScrollItemId = ref.watch(pendingScrollItemIdProvider);
    final viewMode = ref.watch(viewModeProvider);
    final kanbanColumns = ref.watch(kanbanColumnsProvider);
    final isKanban = viewMode == 'kanban' && kanbanColumns.isNotEmpty;

    // Reactively scroll to item when pendingScrollItemIdProvider is set (e.g., deep links)
    ref.listen<String?>(pendingScrollItemIdProvider, (_, itemId) {
      if (itemId == null) return;
      _scrollToTarget(ref);
    });

    // What the person did in the old context has no place in the new one. A
    // move still under way is reported when it ends, without an Undo button.
    ref.listen<int>(contextVersion, (_, __) {
      _closeSearchBox(); // resetContextState clears the search itself
      // At once: an Undo button must not be there to press while it fades.
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..removeCurrentSnackBar();
    });

    // Show loading or error state while data is loading
    if (currentConfig == null) {
      final listConfigsState = ref.watch(listConfigsProvider);
      if (listConfigsState.hasError) {
        return Scaffold(
          // The way to another context. No new list here: it would not show.
          drawer: _drawerWithoutLists(),
          appBar: AppBar(),
          body: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Failed to load lists',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  // The error may hold a whole page that the server sent.
                  Text(
                    '${listConfigsState.error}',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: _retryFromStart,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      // Loaded, but this context has no list to show
      if (listConfigsState.hasValue) {
        return Scaffold(
          drawer: _drawerWithoutLists(
            onCreateList: widget.cardListConfig?.onCreateList,
          ),
          appBar: AppBar(title: const Text('No Lists')),
          body: Center(
            child: Text(
              allConfigs.isEmpty
                  ? 'No lists available for this company.'
                  : 'All lists of this company are hidden.',
            ),
          ),
        );
      }
      // Still loading
      return Scaffold(
        // Its own: a Scaffold keeps whether its drawer is open, and would open
        // the one of the screen that comes next.
        key: const ValueKey('loading'),
        // As on the failed screen: the load may never end
        drawer: _drawerWithoutLists(),
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        leading:
            _isSearching
                ? IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _stopSearch,
                )
                : null,
        title:
            _isSearching
                ? TextField(
                  controller: _searchController,
                  autofocus: true,
                  onChanged: _onSearchChanged,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search notices...',
                    border: InputBorder.none,
                    suffixIcon:
                        _searchController.text.isNotEmpty
                            ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged('');
                              },
                            )
                            : null,
                  ),
                )
                : Builder(
                  builder: (context) {
                    final showLabels = MediaQuery.sizeOf(context).width >= 600;
                    return Row(
                      children: [
                        if (!isKanban)
                          PopupMenuButton<String>(
                            onSelected: _handleSwitchList,
                            tooltip: 'Select list',
                            color: Theme.of(context).cardTheme.color,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: currentConfig.color,
                                  width: 2,
                                ),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    currentConfig.icon,
                                    color: currentConfig.color,
                                  ),
                                  if (showLabels) ...[
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        currentConfig.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Icon(
                                    Icons.arrow_drop_down,
                                    color: currentConfig.color,
                                    size: 20,
                                  ),
                                ],
                              ),
                            ),
                            itemBuilder: (context) {
                              final items =
                                  allConfigs.where((c) => !c.isHidden).map((
                                    config,
                                  ) {
                                    final isSelected =
                                        config.uuid == currentListId;
                                    final count = counts[config.uuid] ?? 0;
                                    return PopupMenuItem<String>(
                                      value: config.uuid,
                                      child: Row(
                                        children: [
                                          if (isSelected)
                                            Icon(
                                              Icons.check,
                                              color: config.color,
                                              size: 18,
                                            )
                                          else
                                            const SizedBox(width: 18),
                                          const SizedBox(width: 8),
                                          Icon(
                                            config.icon,
                                            color: config.color,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            config.name,
                                            style: TextStyle(
                                              fontWeight:
                                                  isSelected
                                                      ? FontWeight.bold
                                                      : FontWeight.normal,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '($count)',
                                            style: TextStyle(
                                              color:
                                                  Theme.of(
                                                    context,
                                                  ).textTheme.bodySmall?.color,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }).toList();
                              if (widget.cardListConfig?.onCreateList != null) {
                                items.add(
                                  const PopupMenuItem<String>(
                                    enabled: false,
                                    height: 1,
                                    child: Divider(),
                                  ),
                                );
                                items.add(
                                  const PopupMenuItem<String>(
                                    value: '__create_new__',
                                    child: Row(
                                      children: [
                                        SizedBox(width: 18),
                                        SizedBox(width: 8),
                                        Icon(Icons.add),
                                        SizedBox(width: 8),
                                        Text('New list'),
                                      ],
                                    ),
                                  ),
                                );
                              }
                              return items;
                            },
                          ),
                        if (isKanban)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Text(
                              'Board',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        Expanded(
                          child: Center(
                            child: _CompanySelector(
                              onContextChanged:
                                  widget.cardListConfig?.onContextChanged,
                              showLabel: showLabels,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        actions:
            _isSearching
                ? null
                : [
                  if (kanbanColumns.isNotEmpty)
                    IconButton(
                      icon: Icon(
                        isKanban ? Icons.view_list : Icons.view_kanban,
                      ),
                      tooltip: isKanban ? 'List view' : 'Board view',
                      onPressed:
                          () => ref.read(viewModeProvider.notifier).toggle(),
                    ),
                  if (!isKanban && widget.cardListConfig?.searchEnabled == true)
                    IconButton(
                      icon: const Icon(Icons.search),
                      tooltip: 'Search',
                      onPressed: _startSearch,
                    ),
                  if (!isKanban &&
                      widget.cardListConfig?.appBarActionsBuilder != null)
                    ...widget.cardListConfig!.appBarActionsBuilder!(
                      context,
                      currentListId,
                    ),
                  if (!isKanban)
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.sort),
                      tooltip: 'Sort order',
                      color: Theme.of(context).cardTheme.color,
                      onSelected: _setSortMode,
                      itemBuilder: (context) {
                        final sortOptions =
                            widget.cardListConfig?.sortOptionsBuilder?.call(
                              currentListId,
                            ) ??
                            widget.cardListConfig?.sortOptions ??
                            SortOption.defaults;
                        // Fallback: if stored sortMode is not in the current options (e.g. curationDescending
                        // while curation is unavailable), show the first option as selected rather than
                        // rendering the menu with no active selection.
                        final effectiveSortMode =
                            sortOptions.any(
                                  (o) => o.id == currentConfig.sortMode,
                                )
                                ? currentConfig.sortMode
                                : sortOptions.first.id;
                        return sortOptions.map((option) {
                          final isSelected = option.id == effectiveSortMode;
                          return PopupMenuItem<String>(
                            value: option.id,
                            child: Row(
                              children: [
                                if (isSelected)
                                  Icon(
                                    Icons.check,
                                    color: currentConfig.color,
                                    size: 18,
                                  )
                                else
                                  const SizedBox(width: 18),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      option.label,
                                      style: TextStyle(
                                        fontWeight:
                                            isSelected
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                      ),
                                    ),
                                    if (option.subtitle != null)
                                      Text(
                                        option.subtitle!,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.color
                                              ?.withValues(alpha: 0.7),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }).toList();
                      },
                    ),
                ],
      ),
      drawer: DrawerMenu(
        listConfigs: allConfigs.where((c) => !c.isHidden).toList(),
        currentListUuid: currentListId,
        onListSelected: _handleSwitchList,
        drawerItems: widget.cardListConfig?.drawerItems,
        drawerHeader: widget.cardListConfig?.drawerHeader,
        onContextChanged: widget.cardListConfig?.onContextChanged,
        onCreateList: widget.cardListConfig?.onCreateList,
        hasKanbanColumns: kanbanColumns.isNotEmpty,
        isKanban: isKanban,
        onKanbanSelected: () {
          ref.read(viewModeProvider.notifier).set('kanban');
        },
        onConfigureList: (uuid) {
          final config = allConfigs.firstWhere(
            (c) => c.uuid == uuid,
            orElse: () => allConfigs.first,
          );
          _showSettingsDialog(context, config);
        },
      ),
      body:
          isKanban
              ? KanbanBoard(
                columns: kanbanColumns,
                allConfigs: allConfigs,
                cardListConfig: widget.cardListConfig,
                onItemTapped: (listId, itemId) {
                  ref.read(viewModeProvider.notifier).set('list');
                  navigateToItem(ref, listId, itemId);
                },
                onColumnTapped: _handleSwitchList,
              )
              : Builder(
                builder: (BuildContext scaffoldContext) {
                  final searchQuery = ref.watch(searchQueryProvider);
                  // Failed load — surface the error instead of rendering an
                  // empty list / "no results", which would read as success.
                  final itemsState = ref.watch(itemsProvider);
                  if (currentItems.isEmpty && itemsState is AsyncError) {
                    final error = (itemsState as AsyncError).error;
                    void retry() =>
                        ref.read(itemsProvider.notifier).refresh();
                    if (widget.cardListConfig?.errorStateBuilder != null) {
                      return widget.cardListConfig!.errorStateBuilder!(
                        context,
                        error,
                        retry,
                      );
                    }
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 48,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            "Couldn't load items",
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: retry,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    );
                  }
                  if (searchQuery != null &&
                      searchQuery.isNotEmpty &&
                      currentItems.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_off,
                            size: 64,
                            color: Theme.of(context).disabledColor,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No results for "$searchQuery"',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                    );
                  }
                  // Empty state (non-search) — only when data is loaded (not during loading)
                  final rawItemsState = ref.watch(itemsProvider);
                  if (currentItems.isEmpty &&
                      rawItemsState is AsyncData &&
                      widget.cardListConfig?.emptyStateBuilder != null) {
                    return widget.cardListConfig!.emptyStateBuilder!(
                      context,
                      currentConfig,
                      allConfigs,
                      counts,
                    );
                  }
                  return StatusCardListExample(
                    // New cards in a new context: one that waits for an answer,
                    // such as to a delete, must not act in it.
                    key: ValueKey(ref.watch(contextVersion)),
                    items: currentItems,
                    listConfig: currentConfig,
                    onStatusChanged:
                        (item, targetListUuid) => _handleStatusChange(
                          scaffoldContext,
                          item,
                          targetListUuid,
                        ),
                    onReorder: _handleReorder,
                    canReorder: _canReorder(),
                    allConfigs: allConfigs,
                    itemMap: itemCache,
                    itemToListIndex: itemToListIndex,
                    onNavigateToItem:
                        (targetListUuid, itemId) => _handleNavigateToItem(
                          scaffoldContext,
                          targetListUuid,
                          itemId,
                        ),
                    expandedItemId: expandedItemId,
                    navigatedItemId: navigatedItemId,
                    scrollController: _scrollController,
                    onExpand: _handleExpand,
                    cardListConfig: widget.cardListConfig,
                    scrollTargetItemId: pendingScrollItemId,
                    scrollTargetKey:
                        pendingScrollItemId != null ? _scrollTargetKey : null,
                    footer: _buildLoadMoreFooter(),
                  );
                },
              ),
    );
  }
}

class _CompanySelector extends ConsumerWidget {
  final Future<void> Function(String contextId)? onContextChanged;
  final bool showLabel;

  const _CompanySelector({this.onContextChanged, this.showLabel = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contexts = ref.watch(dataContextsProvider).valueOrNull ?? [];
    final currentContext = ref.watch(currentContextProvider);

    if (contexts.isEmpty) return const SizedBox.shrink();

    final enabled = contexts.length > 1;

    return Opacity(
      opacity: enabled ? 1.0 : 0.7,
      child: PopupMenuButton<String>(
        enabled: enabled,
        tooltip: enabled ? 'Switch company' : currentContext?.name ?? '',
        color: Theme.of(context).cardTheme.color,
        onSelected:
            (value) => switchToContext(
              context,
              value,
              onContextChanged: onContextChanged,
            ),
        itemBuilder:
            (context) =>
                contexts.map((ctx) {
                  final isSelected = ctx.id == currentContext?.id;
                  return PopupMenuItem<String>(
                    value: ctx.id,
                    child: Row(
                      children: [
                        if (isSelected)
                          Icon(
                            Icons.check,
                            color: Theme.of(context).colorScheme.primary,
                            size: 18,
                          )
                        else
                          const SizedBox(width: 18),
                        const SizedBox(width: 8),
                        Text(
                          ctx.name,
                          style: TextStyle(
                            fontWeight:
                                isSelected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 150),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.business, size: 18),
                if (showLabel) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      currentContext?.name ?? '',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                ],
                if (enabled) ...[
                  const SizedBox(width: 2),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
