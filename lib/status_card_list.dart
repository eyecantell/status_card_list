import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'models/item.dart';
import 'models/list_config.dart';
import 'models/card_list_config.dart';
import 'status_card.dart';

class StatusCardList extends StatefulWidget {
  final List<Item> items;
  final Map<String, IconData> statusIcons;
  final Map<String, String> swipeActions;
  final Future<bool> Function(Item, String) onStatusChanged;
  final Function(int, int) onReorder;
  final String dueDateLabel;
  final Color listColor;
  final List<ListConfig> allConfigs;
  final List<CardIconEntry> cardIcons;
  final Map<String, Item> itemMap;
  final Map<String, String> itemToListIndex;
  final Function(String, String) onNavigateToItem;
  final String? expandedItemId;
  final String? navigatedItemId;
  final ScrollController? scrollController;
  final void Function(String itemId)? onExpand;
  final CardListConfig? cardListConfig;
  final ListConfig listConfig;
  final String? scrollTargetItemId;
  final GlobalKey? scrollTargetKey;

  /// Rendered below the last card, inside the scroll view.
  /// Used for pagination ("Load more") affordances.
  final Widget? footer;

  /// Whether the person can move a card to another place in the list. When
  /// false, [onReorder] is not called.
  final bool canReorder;

  const StatusCardList({
    super.key,
    required this.items,
    required this.statusIcons,
    required this.swipeActions,
    required this.onStatusChanged,
    required this.onReorder,
    required this.dueDateLabel,
    required this.listColor,
    required this.allConfigs,
    required this.cardIcons,
    required this.itemMap,
    required this.itemToListIndex,
    required this.onNavigateToItem,
    required this.expandedItemId,
    required this.navigatedItemId,
    required this.listConfig,
    this.scrollController,
    this.onExpand,
    this.cardListConfig,
    this.scrollTargetItemId,
    this.scrollTargetKey,
    this.footer,
    this.canReorder = true,
  });

  @override
  State<StatusCardList> createState() => _StatusCardListState();
}

class _StatusCardListState extends State<StatusCardList> {
  /// The drag under way: the index it began at, and the cards at that time.
  (int, List<String>)? _drag;

  @override
  void didUpdateWidget(StatusCardList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Flutter gives up the drag then, and calls nothing
    if (!widget.canReorder || widget.items.length != oldWidget.items.length) {
      _drag = null;
    }
  }

  List<String> get _ids => [for (final item in widget.items) item.id];

  Widget _buildCard(int index) {
    final item = widget.items[index];
    final card = StatusCard(
      item: item,
      index: index,
      statusIcons: widget.statusIcons,
      swipeActions: widget.swipeActions,
      onStatusChanged: widget.onStatusChanged,
      onReorder: widget.onReorder,
      dueDateLabel: widget.dueDateLabel,
      listColor: widget.listColor,
      allConfigs: widget.allConfigs,
      cardIcons: widget.cardIcons,
      itemMap: widget.itemMap,
      itemToListIndex: widget.itemToListIndex,
      onNavigateToItem: widget.onNavigateToItem,
      listConfig: widget.listConfig,
      isExpanded: widget.expandedItemId == item.id,
      isNavigated: widget.navigatedItemId == item.id,
      onExpand: widget.onExpand,
      cardListConfig: widget.cardListConfig,
      scrollController: widget.scrollController,
    );
    final isTarget =
        widget.scrollTargetKey != null && widget.scrollTargetItemId == item.id;
    return isTarget
        ? KeyedSubtree(key: widget.scrollTargetKey!, child: card)
        : card;
  }

  /// The cards where none can be moved. Not a [ReorderableListView] that
  /// ignores drags: that still offers a screen reader to move each card. The
  /// cards start afresh when this changes: moved into the other list by a global
  /// key, one whose tooltip shows breaks the layout.
  Widget _buildFixedCards() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (int index = 0; index < widget.items.length; index++)
        RepaintBoundary(
          key: ValueKey(widget.items[index].id),
          child: Semantics(container: true, child: _buildCard(index)),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(iconTheme: Theme.of(context).iconTheme),
      child: SingleChildScrollView(
        controller: widget.scrollController,
        physics: const ClampingScrollPhysics(),
        child: Column(
          children: [
            if (!widget.canReorder)
              _buildFixedCards()
            else
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderStart: (index) => _drag = (index, _ids),
                onReorderEnd: (index) {
                  // onReorder comes later, and only for a card that has moved
                  if (_drag?.$1 == index) _drag = null;
                },
                onReorder: (oldIndex, newIndex) {
                  // The cards may have come in another order during the drag:
                  // the index is then another card's.
                  final before = _drag?.$2;
                  _drag = null;
                  if (before != null && !listEquals(before, _ids)) return;
                  widget.onReorder(oldIndex, newIndex);
                },
                proxyDecorator: (child, index, animation) {
                  return Material(
                    elevation: 4.0,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: MediaQuery.of(context).size.width - 32,
                      padding: const EdgeInsets.all(12.0),
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardTheme.color,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        widget.items[index].title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  );
                },
                children: [
                  for (int index = 0; index < widget.items.length; index++)
                    ReorderableDelayedDragStartListener(
                      key: ValueKey(widget.items[index].id),
                      index: index,
                      child: _buildCard(index),
                    ),
                ],
              ),
            if (widget.footer != null) widget.footer!,
          ],
        ),
      ),
    );
  }
}
