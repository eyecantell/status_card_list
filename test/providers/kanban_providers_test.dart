import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';

import '../support/gated_data_source.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

/// What a column does when no context switch comes between.
/// context_switch_test.dart has the rest.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
  });

  tearDown(() => container.dispose());

  group('KanbanColumnNotifier', () {
    List<String> ids() => container
        .read(kanbanItemsProvider(source.defaultListId))
        .requireValue
        .map((i) => i.id)
        .toList();

    KanbanColumnNotifier notifier() =>
        container.read(kanbanItemsProvider(source.defaultListId).notifier);

    setUp(() async {
      container.listen(kanbanItemsProvider(source.defaultListId), (_, __) {});
      await settle();
    });

    test('a load fills the column and the shared caches', () {
      expect(ids(), ['1', '2', '3']);
      expect(container.read(itemCacheProvider).keys, ids());
      expect(container.read(itemToListIndexProvider),
          {for (final id in ids()) id: source.defaultListId});
    });

    test('a refresh shows what the source has now', () async {
      await source.updateItemPosition(
          listId: source.defaultListId, itemId: '3', newPosition: 0);
      await notifier().refresh();
      expect(ids(), ['3', '1', '2']);
    });

    test('a refresh that fails shows its error', () async {
      source.holdNext('loadItems').completeError(StateError('refused'));
      await notifier().refresh();
      expect(container.read(kanbanItemsProvider(source.defaultListId)).hasError,
          isTrue);
    });

    test('a reorder is kept, and the list view loads again', () async {
      container.listen(itemsProvider, (_, __) {});
      await settle();
      final before = source.calls('loadItems');
      await notifier().reorderItem(0, 3);
      await settle();
      expect(ids(), ['2', '3', '1']);
      expect(source.calls('loadItems'), before + 1);
    });

    test('a reorder that is refused is put back', () async {
      source.holdNext('updateItemPosition').completeError(StateError('no'));
      await notifier().reorderItem(0, 3);
      expect(ids(), ['1', '2', '3']);
    });
  });
}
