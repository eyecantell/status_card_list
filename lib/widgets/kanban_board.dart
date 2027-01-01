import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/card_list_config.dart';
import '../models/list_config.dart';
import '../providers/actions_provider.dart';
import '../providers/context_provider.dart';
import '../providers/items_provider.dart';
import '../providers/kanban_providers.dart';
import '../providers/lists_provider.dart';
import '../utils/confirm_dialogs.dart';
import 'kanban_card.dart';
import 'move_messages.dart';

class KanbanBoard extends ConsumerWidget {
  final List<ListConfig> columns;
  final List<ListConfig> allConfigs;
  final CardListConfig? cardListConfig;
  final void Function(String listId, String itemId)? onItemTapped;
  final void Function(String listId)? onColumnTapped;

  const KanbanBoard({
    super.key,
    required this.columns,
    required this.allConfigs,
    this.cardListConfig,
    this.onItemTapped,
    this.onColumnTapped,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = ref.watch(listCountsProvider).valueOrNull ?? {};

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children:
            columns.map((col) {
              return SizedBox(
                width: 280,
                child: Column(
                  children: [
                    _KanbanColumnHeader(
                      config: col,
                      count: counts[col.uuid] ?? 0,
                      cardListConfig: cardListConfig,
                      onTap:
                          onColumnTapped != null
                              ? () => onColumnTapped!(col.uuid)
                              : null,
                    ),
                    Expanded(
                      child: _KanbanColumn(
                        listConfig: col,
                        allConfigs: allConfigs,
                        cardListConfig: cardListConfig,
                        onItemTapped: onItemTapped,
                        onMove:
                            (itemId, fromListId, targetListId) => _handleMove(
                              context,
                              ref,
                              itemId,
                              fromListId,
                              targetListId,
                            ),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
      ),
    );
  }

  void _handleMove(
    BuildContext context,
    WidgetRef ref,
    String itemId,
    String fromListId,
    String targetListId,
  ) async {
    final allConfigsList = ref.read(listConfigsProvider).valueOrNull ?? [];
    final messenger = ScaffoldMessenger.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Get item title before removing
    final cache = ref.read(itemCacheProvider);
    final item = cache[itemId];
    final itemTitle = item?.title ?? 'Item';

    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    // Permanent delete is the one move that can't be recovered from the UI —
    // confirm before acting (nothing has been removed yet at this point).
    final preTarget =
        allConfigsList
            .where((c) => c.uuid == targetListId && c.isHidden)
            .firstOrNull;
    if (preTarget != null && preTarget.isPermanentDelete) {
      final confirmed = await confirmPermanentDelete(context, itemTitle);
      // The board may stay on screen through a context switch.
      if (!context.mounted || !confirmed || switched()) return;
    }

    final actions = ref.read(actionsProvider);
    bool success;
    try {
      success = await actions.moveItem(itemId, fromListId, targetListId);
    } catch (_) {
      success = false;
    }

    // From here on only what was captured above is used: the board may have
    // left the screen, and the person must be told all the same.
    if (!success) {
      // The card is still in its source column — just tell the user why
      // nothing moved.
      showMoveFailedMessage(messenger, itemTitle);
      return;
    }

    showMovedMessage(
      messenger,
      isDark: isDark,
      actions: actions,
      switched: switched,
      itemId: itemId,
      itemTitle: itemTitle,
      fromListId: fromListId,
      targetListId: targetListId,
      targetConfig: allConfigsList.cast<ListConfig?>().firstWhere(
        (c) => c!.uuid == targetListId,
        orElse: () => allConfigsList.first,
      ),
    );
  }
}

class _KanbanColumnHeader extends StatelessWidget {
  final ListConfig config;
  final int count;
  final CardListConfig? cardListConfig;
  final VoidCallback? onTap;

  const _KanbanColumnHeader({
    required this.config,
    required this.count,
    this.cardListConfig,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actions = cardListConfig?.kanbanColumnActionsBuilder?.call(
      context,
      config.uuid,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: config.color, width: 2)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(4),
              child: Row(
                children: [
                  Icon(config.icon, color: config.color, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      config.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (actions != null) ...actions,
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: config.color.withAlpha(30),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: config.color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KanbanColumn extends ConsumerWidget {
  final ListConfig listConfig;
  final List<ListConfig> allConfigs;
  final CardListConfig? cardListConfig;
  final void Function(String listId, String itemId)? onItemTapped;
  final void Function(String itemId, String fromListId, String targetListId)?
  onMove;

  const _KanbanColumn({
    required this.listConfig,
    required this.allConfigs,
    this.cardListConfig,
    this.onItemTapped,
    this.onMove,
  });

  Future<void> _handleReorder(
    BuildContext context,
    WidgetRef ref,
    int oldIndex,
    int newIndex,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
    final saved = await ref
        .read(kanbanItemsProvider(listConfig.uuid).notifier)
        .reorderItem(oldIndex, newIndex);
    // Said even if the board has left the screen, as for a move
    if (!saved) showOrderNotSavedMessage(messenger, switched: switched());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncItems = ref.watch(kanbanItemsProvider(listConfig.uuid));

    return asyncItems.when(
      loading:
          () => const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
      error:
          (error, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.error_outline,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Failed to load',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed:
                        () => ref.invalidate(
                          kanbanItemsProvider(listConfig.uuid),
                        ),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
      data: (items) {
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No notices',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).disabledColor,
                ),
              ),
            ),
          );
        }

        return Column(
          children: [
            if (items.length >= 200)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Text(
                  'Showing first 200',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).disabledColor,
                  ),
                ),
              ),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                buildDefaultDragHandles: false,
                onReorder:
                    (oldIndex, newIndex) =>
                        _handleReorder(context, ref, oldIndex, newIndex),
                proxyDecorator: (child, index, animation) {
                  return Material(
                    elevation: 4.0,
                    borderRadius: BorderRadius.circular(8),
                    child: child,
                  );
                },
                itemCount: items.length,
                itemBuilder: (context, index) {
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey(items[index].id),
                    index: index,
                    child: KanbanCard(
                      item: items[index],
                      listConfig: listConfig,
                      listId: listConfig.uuid,
                      allConfigs: allConfigs,
                      cardListConfig: cardListConfig,
                      onMove: onMove,
                      onTap: onItemTapped,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
