import 'package:flutter/material.dart';
import 'models/item.dart';
import 'models/list_config.dart';
import 'models/card_list_config.dart';
import 'status_card_list.dart';

class StatusCardListExample extends StatelessWidget {
  final List<Item> items;
  final ListConfig listConfig;
  final Future<bool> Function(Item, String) onStatusChanged;
  final Function(int, int) onReorder;
  final List<ListConfig> allConfigs;
  final Map<String, Item> itemMap;
  final Map<String, String> itemToListIndex;
  final Function(String, String) onNavigateToItem;
  final String? expandedItemId;
  final String? navigatedItemId;
  final ScrollController? scrollController;
  final void Function(String itemId)? onExpand;
  final CardListConfig? cardListConfig;
  final String? scrollTargetItemId;
  final GlobalKey? scrollTargetKey;
  final Widget? footer;
  final bool canReorder;

  const StatusCardListExample({
    super.key,
    required this.items,
    required this.listConfig,
    required this.onStatusChanged,
    required this.onReorder,
    required this.allConfigs,
    required this.itemMap,
    required this.itemToListIndex,
    required this.onNavigateToItem,
    required this.expandedItemId,
    required this.navigatedItemId,
    this.scrollController,
    this.onExpand,
    this.cardListConfig,
    this.scrollTargetItemId,
    this.scrollTargetKey,
    this.footer,
    this.canReorder = true,
  });

  @override
  Widget build(BuildContext context) {
    final Map<String, IconData> statusIcons = {};
    for (var entry in listConfig.buttons.entries) {
      final targetUuid = entry.value;
      final targetConfig = allConfigs.firstWhere(
        (config) => config.uuid == targetUuid,
        orElse: () => listConfig,
      );
      statusIcons[targetConfig.name] = targetConfig.icon;
    }

    return StatusCardList(
      items: items,
      statusIcons: statusIcons,
      swipeActions: listConfig.swipeActions,
      onStatusChanged: onStatusChanged,
      onReorder: onReorder,
      dueDateLabel: listConfig.dueDateLabel,
      listColor: listConfig.color,
      allConfigs: allConfigs,
      cardIcons: listConfig.cardIcons,
      itemMap: itemMap,
      itemToListIndex: itemToListIndex,
      onNavigateToItem: onNavigateToItem,
      expandedItemId: expandedItemId,
      navigatedItemId: navigatedItemId,
      listConfig: listConfig,
      scrollController: scrollController,
      onExpand: onExpand,
      cardListConfig: cardListConfig,
      scrollTargetItemId: scrollTargetItemId,
      scrollTargetKey: scrollTargetKey,
      footer: footer,
      canReorder: canReorder,
    );
  }
}
