import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data_source/multi_context_data_source.dart';
import 'data_source_provider.dart';
import 'items_provider.dart';
import 'lists_provider.dart';
import 'navigation_provider.dart';

final dataContextsProvider = FutureProvider<List<DataContext>>((ref) async {
  final ds = ref.read(dataSourceProvider);
  return ds is MultiContextDataSource ? await ds.loadContexts() : [];
});

/// Incremented on each context switch to force [currentContextProvider] to rebuild.
final contextVersion = StateProvider<int>((ref) => 0);

/// For a call that waits on the data source: returns a check for whether the
/// context has been switched since. After a switch, its result belongs to the
/// old context and must not be written to the state the two share. Pass
/// `ref.read(contextVersion.notifier)`; the check needs no [Ref] afterwards.
bool Function() contextSwitchCheck(StateController<int> version) {
  final startedIn = version.state;
  return () => version.state != startedIn;
}

final currentContextProvider = Provider<DataContext?>((ref) {
  ref.watch(contextVersion); // force rebuild on every context switch
  final ds = ref.read(dataSourceProvider);
  return ds is MultiContextDataSource ? ds.currentContext : null;
});

/// Resets all context-dependent state after switching data source contexts.
/// Must be called AFTER [MultiContextDataSource.switchContext] completes.
/// [defaultListId] is the new context's default list ID (from the data source).
///
/// This is the canonical list of providers that must be reset on context switch.
/// Consuming apps should call this instead of manually resetting individual providers.
void resetContextState(WidgetRef ref, {required String defaultListId}) =>
    resetContextStateIn(
      ProviderScope.containerOf(ref.context, listen: false),
      defaultListId: defaultListId,
    );

/// [resetContextState] for a caller whose widget may be gone by then.
void resetContextStateIn(
  ProviderContainer container, {
  required String defaultListId,
}) {
  // 1. Set new default list
  container.read(currentListIdProvider.notifier).state = defaultListId;
  // 2. Bump context version to force currentContextProvider rebuild
  container.read(contextVersion.notifier).state++;
  // 3. Clear stale item state
  container.read(itemCacheProvider.notifier).state = {};
  container.read(itemToListIndexProvider.notifier).state = {};
  // 4. Clear navigation and search state
  container.read(expandedItemIdProvider.notifier).state = null;
  container.read(navigatedItemIdProvider.notifier).state = null;
  container.read(pendingScrollItemIdProvider.notifier).state = null;
  container.read(searchQueryProvider.notifier).state = null;
  container.read(detailLoadFailedProvider.notifier).state = {};
  // 5. Invalidate async providers to refetch for new context
  container.invalidate(listConfigsProvider);
  container.invalidate(itemsProvider);
  container.invalidate(listCountsProvider);
  container.invalidate(dataContextsProvider);
}
