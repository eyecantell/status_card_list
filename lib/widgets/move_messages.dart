import 'package:flutter/material.dart';
import '../models/list_config.dart';
import '../providers/actions_provider.dart';

/// Says that a move was made, with an Undo button for five seconds.
///
/// The message outlives the view that made the move: the person can go from
/// the board to the list, or back, and then press Undo. So it takes [actions]
/// and [switched] (a `contextSwitchCheck` from before the move) and never a
/// widget's own ref. After a context switch it does not undo: the move belongs
/// to the old context, and the data source now serves another.
void showMovedMessage(
  ScaffoldMessengerState messenger, {
  required bool isDark,
  required CardListActions actions,
  required bool Function() switched,
  required String itemId,
  required String itemTitle,
  required String fromListId,
  required String targetListId,
  required ListConfig? targetConfig,
}) {
  final buttonColor = isDark ? Colors.black87 : Colors.white;

  Future<void> undo() async {
    if (messenger.mounted) messenger.hideCurrentSnackBar();
    bool undone;
    try {
      undone =
          !switched() &&
          await actions.undoMove(itemId, fromListId, targetListId);
    } catch (_) {
      undone = false;
    }
    if (undone) return;
    _show(
      messenger,
      SnackBar(
        content: Text("Couldn't undo — $itemTitle is still in the new list."),
        backgroundColor: Colors.red[700],
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  _show(
    messenger,
    SnackBar(
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              targetConfig != null && targetConfig.isPermanentDelete
                  ? '$itemTitle permanently deleted'
                  : '$itemTitle moved to ${targetConfig?.name ?? ""}',
            ),
          ),
          if (!switched()) ...[
            const SizedBox(width: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: buttonColor,
                side: BorderSide(color: buttonColor.withAlpha(180)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
              ),
              onPressed: undo,
              child: const Text(
                'Undo',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ],
      ),
      duration: const Duration(seconds: 5),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Says that a move was not made.
void showMoveFailedMessage(ScaffoldMessengerState messenger, String itemTitle) {
  _show(
    messenger,
    SnackBar(
      content: Text(
        "Couldn't move $itemTitle — check your connection and try again.",
      ),
      backgroundColor: Colors.red[700],
      duration: const Duration(seconds: 5),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Says that [what] the person changed was not saved, or what else [verb] says
/// was not done to it. [switched] is whether the
/// context was switched since: then there is nothing to try again here.
void showSaveFailedMessage(
  ScaffoldMessengerState messenger,
  String what, {
  required bool switched,
  String verb = 'save',
}) {
  _show(
    messenger,
    SnackBar(
      content: Text(
        switched
            ? "Couldn't $verb $what of the lists you left."
            : "Couldn't $verb $what — check your connection and try again.",
      ),
      backgroundColor: Colors.red[700],
      duration: const Duration(seconds: 5),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Says that a card's new place in its list was not saved.
void showOrderNotSavedMessage(
  ScaffoldMessengerState messenger, {
  required bool switched,
}) => showSaveFailedMessage(
  messenger,
  'the order of the cards',
  switched: switched,
);

/// Says that an item cannot be opened, where its list is not one to show.
void showNotAvailableMessage(ScaffoldMessengerState messenger) {
  _show(
    messenger,
    const SnackBar(
      content: Text('This item is no longer available.'),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// Shows [message] in place of the last one. A move can outlast even the
/// messenger, where an app gives the screen one of its own.
void _show(ScaffoldMessengerState messenger, SnackBar message) {
  if (!messenger.mounted) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(message);
}
