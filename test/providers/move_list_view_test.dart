import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/actions_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';

import '../support/gated_data_source.dart';

/// What the list view holds after a move, which may have been made on the
/// board, and while a load is on its way.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;
  late CardListActions actions;
  late String first;
  late String second;
  late String third;

  Future<void> settle() => Future.delayed(const Duration(milliseconds: 20));

  Iterable<String> shown() =>
      container.read(itemsProvider).requireValue.map((i) => i.id);

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
    final lists = (await source.loadLists()).map((c) => c.uuid).toList();
    [first, second, third] = lists.sublist(0, 3);
    actions = container.read(actionsProvider);
  });

  Future<void> open(String listId) async {
    container.read(currentListIdProvider.notifier).state = listId;
    container.listen(itemsProvider, (_, __) {});
    await settle();
  }

  test('a move into the list shown loads it again, once', () async {
    await open(second);
    final loads = source.calls('loadItems');
    await actions.moveItem('1', first, second);
    await settle();
    expect(shown(), contains('1'));
    expect(source.calls('loadItems'), loads + 1);
  });

  test('a move out of the list shown, or past it, loads nothing', () async {
    await open(first);
    final loads = source.calls('loadItems');
    await actions.moveItem('1', first, second);
    await actions.moveItem('1', second, third);
    await settle();
    expect(shown(), isNot(contains('1')));
    expect(source.calls('loadItems'), loads);
  });

  test('a move past the list shown leaves its load alone', () async {
    await open(third);
    final gate = source.holdNextAnswer();
    container.read(itemsProvider.notifier).refresh();
    await settle();
    final loads = source.calls('loadItems');
    await actions.moveItem('1', first, second);
    gate.complete();
    await settle();
    expect(source.calls('loadItems'), loads);
  });

  test('a load answered before a move does not bring the card back', () async {
    await open(first);
    final gate = source.holdNextAnswer();
    container.read(itemsProvider.notifier).refresh();
    await settle();
    final loads = source.calls('loadItems');
    final seen = <Iterable<String>>[];
    await actions.moveItem('1', first, second);
    container.listen(itemsProvider,
        (_, next) => seen.add(next.requireValue.map((i) => i.id)));
    gate.complete();
    await settle();
    expect(seen, isNotEmpty);
    expect(seen.expand((ids) => ids), isNot(contains('1')));
    expect(shown(), contains('2'));
    expect(container.read(itemToListIndexProvider)['1'], second);
    expect(source.calls('loadItems'), loads);
  });

  test('nor does a next page answered before the move', () async {
    source.pageSize = 2;
    await open(first);
    expect(shown(), ['1', '2']);
    final gate = source.holdNextAnswer();
    container.read(itemsProvider.notifier).loadMore();
    await settle();
    await actions.moveItem('3', first, second);
    gate.complete();
    await settle();
    expect(shown(), ['1', '2']);
    expect(container.read(itemToListIndexProvider)['3'], second);
  });

  test('a card that left while the list loads is back after Undo', () async {
    await open(first);
    final gate = source.holdNextAnswer();
    container.read(itemsProvider.notifier).refresh();
    await settle();
    await actions.moveItem('1', first, second);
    await actions.undoMove('1', first, second);
    gate.complete();
    await settle();
    expect(shown(), contains('1'));
    expect(container.read(itemToListIndexProvider)['1'], first);
  });

  test('a card put back while the list loads stays', () async {
    await open(first);
    final items = container.read(itemsProvider.notifier);
    final gate = source.holdNextAnswer();
    items.refresh();
    await settle();
    items.removeItem('1');
    items.injectItem(container.read(itemCacheProvider)['1']!);
    gate.complete();
    await settle();
    expect(shown(), contains('1'));
  });

  test('a move with nothing showing the list loads it once', () async {
    container.read(currentListIdProvider.notifier).state = first;
    final loads = source.calls('loadItems');
    await actions.moveItem('1', first, second);
    await settle();
    expect(source.calls('loadItems'), loads + 1);
  });

  test('a move before the list has loaded does not show it as empty',
      () async {
    container.read(currentListIdProvider.notifier).state = first;
    final gate = source.holdNextAnswer();
    container.listen(itemsProvider, (_, __) {});
    await settle();
    await actions.moveItem('1', first, second);
    expect(container.read(itemsProvider).isLoading, isTrue);
    gate.complete();
    await settle();
    expect(shown(), contains('2'));
    expect(shown(), isNot(contains('1')));
  });
}
