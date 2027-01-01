import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data_source/multi_context_data_source.dart';
import '../providers/context_provider.dart';
import '../providers/data_source_provider.dart';
import 'move_messages.dart';

/// Switches to [target], which the person chose in a menu. The menu may be gone
/// before the switch ends, so nothing here uses [context] after the wait.
///
/// With [onContextChanged] the app does it all, what it says of a failure
/// included: an error that it throws is passed on.
Future<void> switchToContext(
  BuildContext context,
  DataContext target, {
  Future<void> Function(String contextId)? onContextChanged,
}) async {
  if (onContextChanged != null) return onContextChanged(target.id);

  final messenger = ScaffoldMessenger.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final source = container.read(dataSourceProvider);
  if (source is! MultiContextDataSource) return;
  try {
    await source.switchContext(target.id);
  } catch (_) {
    showSaveFailedMessage(
      messenger,
      target.name,
      switched: false,
      verb: 'switch to',
    );
    return;
  }
  resetContextStateIn(container, defaultListId: source.defaultListId);
}
