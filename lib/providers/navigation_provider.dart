import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../widgets/move_messages.dart';
import 'actions_provider.dart';
import 'context_provider.dart';
import 'items_provider.dart';
import 'lists_provider.dart';

/// Provider for the currently expanded item ID (only one at a time)
final expandedItemIdProvider = StateProvider<String?>((ref) => null);

/// Item IDs whose detail load failed. Expanded-card builders watch this to
/// render an error + retry affordance instead of an endless spinner
/// (detail "loading" is otherwise indistinguishable from "failed" — both
/// leave `item.html` null).
final detailLoadFailedProvider = StateProvider<Set<String>>((ref) => {});

/// Load an item's detail, tracking failure in [detailLoadFailedProvider].
/// Returns whether the load succeeded. Safe to call again to retry — the
/// failed flag is cleared up front so the spinner shows during the retry.
Future<bool> loadItemDetailTracked(WidgetRef ref, String itemId) async {
  final failed = ref.read(detailLoadFailedProvider.notifier);
  final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
  failed.update((s) => s.contains(itemId) ? ({...s}..remove(itemId)) : s);
  try {
    await ref.read(actionsProvider).loadItemDetail(itemId);
    return true;
  } catch (_) {
    if (!switched()) failed.update((s) => {...s, itemId});
    return false;
  }
}

/// Provider for the navigated item ID (for highlight animation)
final navigatedItemIdProvider = StateProvider<String?>((ref) => null);

/// Provider for the scroll controller
/// Note: The actual ScrollController should be created in the widget tree
/// and passed to the StatusCardList. This provider tracks if we need to scroll.
final pendingScrollItemIdProvider = StateProvider<String?>((ref) => null);

/// Navigate to an item in a specific list
/// This coordinates: list switching, item expansion, highlighting, scrolling,
/// and detail loading.
///
/// An item whose list is hidden or not there is not opened: the screen stays as
/// it is, and a message says that the item is no longer available.
Future<void> navigateToItem(WidgetRef ref, String targetListId, String itemId) async {
  // Capture provider references BEFORE setting state. Setting expandedItemId
  // causes widget rebuilds which may dispose the calling widget (e.g.,
  // RelatedItemsSection inside the previously expanded card). A disposed
  // WidgetRef can't reliably read providers, so we grab what we need upfront.
  final listIdNotifier = ref.read(currentListIdProvider.notifier);
  final expandedNotifier = ref.read(expandedItemIdProvider.notifier);
  final navigatedNotifier = ref.read(navigatedItemIdProvider.notifier);
  final scrollNotifier = ref.read(pendingScrollItemIdProvider.notifier);
  final items = ref.read(itemsProvider.notifier);
  final actions = ref.read(actionsProvider);
  // A context switch clears the navigation state: from then on it is the new
  // context's, and there is nothing here to finish or to undo.
  final switched = contextSwitchCheck(ref.read(contextVersion.notifier));
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(ref.context);

  // Not known before the lists have loaded.
  bool isUnavailable() {
    final lists = container.read(listConfigsProvider).valueOrNull;
    return lists != null &&
        !lists.any((list) => list.uuid == targetListId && !list.isHidden);
  }

  void sayUnavailable() {
    if (messenger != null) showNotAvailableMessage(messenger);
  }

  // Whether the list on screen is another one by now, which the item must not
  // be put into: the lists came without the target, or the person chose one.
  bool hasLeft() {
    final unavailable = isUnavailable();
    if (!unavailable && listIdNotifier.state == targetListId) return false;
    if (expandedNotifier.state == itemId) expandedNotifier.state = null;
    if (navigatedNotifier.state == itemId) navigatedNotifier.state = null;
    if (unavailable) sayUnavailable();
    return true;
  }

  if (isUnavailable()) {
    sayUnavailable();
    return;
  }

  // 1. Set UI intent state first
  listIdNotifier.state = targetListId;
  expandedNotifier.state = itemId;
  navigatedNotifier.state = itemId;

  try {
    // 2. Await data loads so items and detail are ready before scroll/highlight
    await items.refresh();
    if (switched() || hasLeft()) return;
    final detail = await actions.loadItemDetail(itemId);
    if (switched() || hasLeft()) return;

    // 2b. If the target item isn't on the loaded page (pagination), inject it
    // so it appears in the list and can be scrolled to / expanded.
    if (!items.containsItem(itemId)) {
      items.injectItem(detail);
    }

    // 3. Signal scroll now that items are loaded (HomeScreen listens and scrolls)
    scrollNotifier.state = itemId;

    // 4. Clear highlight after 2 seconds (starts after data is loaded)
    Future.delayed(const Duration(seconds: 2), () {
      if (!switched() && navigatedNotifier.state == itemId) {
        navigatedNotifier.state = null;
      }
    });
  } catch (_) {
    if (switched()) return;
    // On failure, clear navigation state so the user isn't stuck
    expandedNotifier.state = null;
    navigatedNotifier.state = null;
    scrollNotifier.state = null;
  }
}

/// Clear the pending scroll after scrolling is complete
void clearPendingScroll(WidgetRef ref) {
  ref.read(pendingScrollItemIdProvider.notifier).state = null;
}

/// Toggle expanded state for an item
void toggleExpanded(WidgetRef ref, String itemId) {
  final current = ref.read(expandedItemIdProvider);
  ref.read(expandedItemIdProvider.notifier).state =
      current == itemId ? null : itemId;
}

/// Collapse all expanded items
void collapseAll(WidgetRef ref) {
  ref.read(expandedItemIdProvider.notifier).state = null;
}

/// Card height constants for scroll offset calculation
class CardDimensions {
  /// Approximate height of a collapsed card
  static const double collapsedHeight = 165.0;

  /// Additional height when card is expanded
  static const double expandedExtra = 135.0;

  /// Calculate scroll offset for an item at a given index
  static double calculateScrollOffset(int index, {bool isExpanded = false}) {
    double offset = index * collapsedHeight;
    if (isExpanded) {
      offset += expandedExtra;
    }
    return offset;
  }
}
