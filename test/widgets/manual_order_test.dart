import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';
import 'package:status_card_list/status_card_list.dart';
import 'package:status_card_list/widgets/drawer_menu.dart';

import '../support/gated_data_source.dart';

/// In the list view a card can be dragged to another place only while the list
/// is in manual order. Each drag here is a real one, by touch.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  /// Shows the first list, in the order [sortMode], with a manual order of
  /// 3, 1, 2; by date it is 1, 2, 3.
  Future<void> show(WidgetTester tester, {required String sortMode}) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final list = (await source.loadLists()).first;
    await source.updateItemPosition(
      listId: list.uuid,
      itemId: '3',
      newPosition: 0,
    );
    await source.updateList(list.uuid, list.copyWith(sortMode: sortMode));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: HomeScreen(cardListConfig: CardListConfig(searchEnabled: true)),
      ),
    ));
    await tester.pumpAndSettle();
  }

  List<String> shown(WidgetTester tester) => [
        for (final card in tester.widgetList<StatusCard>(
          find.byType(StatusCard),
        ))
          card.item.id,
      ];

  String sortMode() => container.read(currentListConfigProvider)!.sortMode;

  int saves() => source.calls('updateItemPosition') - 1;

  /// Takes up the first card and holds it below the last.
  Future<TestGesture> holdFirstAtEnd(WidgetTester tester) async {
    final cards = find.byType(StatusCard);
    final gesture = await tester.startGesture(tester.getCenter(cards.first));
    await tester.pump(const Duration(milliseconds: 600));
    final end = tester.getBottomLeft(cards.last).dy;
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, end / 10));
      await tester.pump(const Duration(milliseconds: 50));
    }
    return gesture;
  }

  /// Drags the first card below the last.
  Future<void> dragFirstToEnd(WidgetTester tester) async {
    final gesture = await holdFirstAtEnd(tester);
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> chooseList(WidgetTester tester, String listId) async {
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    tester.widget<DrawerMenu>(find.byType(DrawerMenu)).onListSelected(listId);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
    await tester.pumpAndSettle();
  }

  /// The ids of the whole first list, as the data source has them.
  Future<List<String>> saved() async {
    source.pageSize = null;
    final page = await source.loadItems(listId: source.defaultListId);
    return [for (final item in page.items) item.id];
  }

  Future<void> sortBy(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('Sort order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('in manual order a dragged card stays where it was put',
      (tester) async {
    await show(tester, sortMode: 'manual');
    expect(shown(tester), ['3', '1', '2']);
    await dragFirstToEnd(tester);
    expect(shown(tester), ['1', '2', '3']);
    expect(saves(), 1);
    // The sort order is not saved again
    expect(source.calls('updateListFields'), 0);
  });

  testWidgets('in another order a drag moves and saves nothing',
      (tester) async {
    await show(tester, sortMode: 'dateAscending');
    expect(shown(tester), ['1', '2', '3']);
    await dragFirstToEnd(tester);
    expect(shown(tester), ['1', '2', '3']);
    expect(saves(), 0);
    expect(source.calls('updateListFields'), 0);
    expect(sortMode(), 'dateAscending');
  });

  testWidgets('once Manual is chosen a drag works', (tester) async {
    await show(tester, sortMode: 'dateAscending');
    await sortBy(tester, 'Manual');
    expect(shown(tester), ['3', '1', '2']);
    await dragFirstToEnd(tester);
    expect(shown(tester), ['1', '2', '3']);
  });

  testWidgets('a drag waits for the cards to come in manual order',
      (tester) async {
    await show(tester, sortMode: 'dateAscending');
    final gate = source.holdNext('loadItems');
    await sortBy(tester, 'Manual');
    expect(sortMode(), 'manual');
    expect(shown(tester), ['1', '2', '3']);
    await dragFirstToEnd(tester);
    expect(saves(), 0);

    gate.complete();
    await tester.pumpAndSettle();
    expect(shown(tester), ['3', '1', '2']);
    await dragFirstToEnd(tester);
    expect(shown(tester), ['1', '2', '3']);
  });

  testWidgets('a drag waits for the cards of a list just chosen',
      (tester) async {
    await show(tester, sortMode: 'manual');
    final other = (await source.loadLists())[1];
    await container
        .read(listConfigsProvider.notifier)
        .setSortMode(other.uuid, 'manual');
    final gate = source.holdNext('loadItems');
    await chooseList(tester, other.uuid);
    expect(container.read(currentListIdProvider), other.uuid);
    // Still the cards of the list before
    expect(shown(tester), ['3', '1', '2']);
    await dragFirstToEnd(tester);
    expect(saves(), 0);
    gate.complete();
    await tester.pumpAndSettle();
    expect(
      tester.widget<StatusCardList>(find.byType(StatusCardList)).canReorder,
      isTrue,
    );
  });

  testWidgets('no card is dragged during a search, or until the list is back',
      (tester) async {
    await show(tester, sortMode: 'manual');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);

    // The search has begun, and the whole list is still shown
    var gate = source.holdNext('loadItems');
    await tester.enterText(field, 'task');
    await tester.pump(const Duration(seconds: 1));
    await dragFirstToEnd(tester);
    expect(saves(), 0);
    gate.complete();
    await tester.pumpAndSettle();
    expect(shown(tester).length, greaterThan(1));
    await dragFirstToEnd(tester);
    expect(saves(), 0);

    // The search is over, and its results are still shown
    gate = source.holdNext('loadItems');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(container.read(searchQueryProvider), isNull);
    await dragFirstToEnd(tester);
    expect(saves(), 0);

    gate.complete();
    await tester.pumpAndSettle();
    await dragFirstToEnd(tester);
    expect(saves(), 1);
    expect(shown(tester), ['1', '2', '3']);
  });

  for (final held in ['updateItemPosition', 'loadItems']) {
    testWidgets('a second drag waits for $held of the first', (tester) async {
      await show(tester, sortMode: 'manual');
      final gate = source.holdNext(held);
      await dragFirstToEnd(tester);
      expect(shown(tester), ['3', '1', '2']);
      await dragFirstToEnd(tester);
      expect(saves(), 1);
      gate.complete();
      await tester.pumpAndSettle();
      expect(shown(tester), ['1', '2', '3']);
      await dragFirstToEnd(tester);
      expect(saves(), 2);
      expect(shown(tester), ['2', '3', '1']);
    });
  }

  testWidgets('a drag works again after one that was refused', (tester) async {
    await show(tester, sortMode: 'manual');
    final gate = source.holdNext('updateItemPosition');
    await dragFirstToEnd(tester);
    gate.completeError(StateError('refused'));
    await tester.pumpAndSettle();
    expect(shown(tester), ['3', '1', '2']);
    await dragFirstToEnd(tester);
    expect(shown(tester), ['1', '2', '3']);
  });

  testWidgets('a drag in one list does not wait for a save in another',
      (tester) async {
    await show(tester, sortMode: 'manual');
    final other = (await source.loadLists())[1];
    for (final id in ['1', '2']) {
      await source.moveItem(
        itemId: id,
        fromListId: source.defaultListId,
        targetListId: other.uuid,
      );
    }
    await container
        .read(listConfigsProvider.notifier)
        .setSortMode(other.uuid, 'manual');
    final gate = source.holdNext('updateItemPosition');
    await dragFirstToEnd(tester);
    await chooseList(tester, other.uuid);
    final before = shown(tester);
    await dragFirstToEnd(tester);
    expect(saves(), 2);
    gate.complete();
    await tester.pumpAndSettle();
    expect(shown(tester), [...before.skip(1), before.first]);
  });

  testWidgets('a card held while the cards come in another order is not saved',
      (tester) async {
    await show(tester, sortMode: 'manual');
    final gate = source.holdNext('updateItemPosition');
    await dragFirstToEnd(tester);
    final gesture = await holdFirstAtEnd(tester);
    gate.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(saves(), 1);
    expect(shown(tester), ['1', '2', '3']);
    await dragFirstToEnd(tester);
    expect(shown(tester), ['2', '3', '1']);
  });

  testWidgets('a screen reader can move a card after a drag that moved none',
      (tester) async {
    await show(tester, sortMode: 'manual');
    final gesture = await tester
        .startGesture(tester.getCenter(find.byType(StatusCard).first));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(saves(), 0);
    container.read(itemsProvider.notifier).removeItem('2');
    await tester.pumpAndSettle();
    // What the "Move down" action calls
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorder(0, 2);
    await tester.pumpAndSettle();
    expect(saves(), 1);
  });

  for (final how in ['a card leaves', 'a search begins']) {
    testWidgets('a screen reader can move a card after a drag ends as $how',
        (tester) async {
      await show(tester, sortMode: 'manual');
      final gesture = await holdFirstAtEnd(tester);
      if (how == 'a card leaves') {
        container.read(itemsProvider.notifier).removeItem('2');
        await tester.pumpAndSettle();
      } else {
        final query = container.read(searchQueryProvider.notifier);
        query.state = 'task';
        await tester.pumpAndSettle();
        query.state = null;
        container.read(itemsProvider.notifier).removeItem('2');
        await tester.pumpAndSettle();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(saves(), 0);
      tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .onReorder(0, 2);
      await tester.pumpAndSettle();
      expect(saves(), 1);
    });
  }

  testWidgets('a card opened from beyond the page has its own place once its '
      'page has loaded', (tester) async {
    // A fourth card, so that the list is 3, 1, 2, 4
    final other = (await source.loadLists())[1].uuid;
    final fourth = (await source.loadItems(listId: other)).items.first.id;
    await source.moveItem(
      itemId: fourth,
      fromListId: other,
      targetListId: source.defaultListId,
    );
    await show(tester, sortMode: 'manual');
    final list = await saved();
    expect(list, hasLength(4));
    source.pageSize = 2;
    final items = container.read(itemsProvider.notifier);
    await items.refresh();
    items.injectItem(await source.loadItemDetail(list[3]));
    await items.loadMore();
    await tester.pumpAndSettle();
    expect(shown(tester), [list[0], list[1], list[3], list[2]]);

    // Between the others: the place after the one above
    expect(items.placeInList(list[0], 1), 1);
    expect(items.placeInList(list[0], 2), 3);
    expect(items.placeInList(list[0], 3), 2);
    // Below the card that was opened: right after it in the list
    tester
        .widget<StatusCardList>(find.byType(StatusCardList))
        .onReorder(0, 3);
    await tester.pumpAndSettle();
    expect(await saved(), [list[1], list[2], list[3], list[0]]);
  });

  testWidgets('a page is asked for from the start after a load that failed',
      (tester) async {
    await show(tester, sortMode: 'manual');
    source.pageSize = 2;
    final items = container.read(itemsProvider.notifier);
    await items.refresh();
    items.injectItem(await source.loadItemDetail('2'));
    final gate = source.holdNext('loadItems');
    final load = items.refresh();
    await tester.pump();
    gate.completeError(StateError('refused'));
    await load;
    items.injectItem(await source.loadItemDetail('1'));
    await items.loadMore();
    await tester.pumpAndSettle();
    expect(shown(tester), ['1', '3']);
  });

  testWidgets('a card opened from beyond the page is not counted in a place',
      (tester) async {
    source.pageSize = 2;
    await show(tester, sortMode: 'manual');
    expect(shown(tester), ['3', '1']);
    final items = container.read(itemsProvider.notifier);
    items.injectItem(await source.loadItemDetail('2'));
    await tester.pumpAndSettle();
    expect(shown(tester), ['3', '1', '2']);

    // Nor while the cards load again
    final gate = source.holdNext('loadItems');
    final load = items.refresh();
    await tester.pump();
    expect(items.placeInList('3', 2), 1);
    gate.complete();
    await load;
    items.injectItem(await source.loadItemDetail('2'));
    await tester.pumpAndSettle();

    await dragFirstToEnd(tester);
    expect(await saved(), ['1', '3', '2']);
  });

  testWidgets('a card dropped after the order has changed is not saved',
      (tester) async {
    await show(tester, sortMode: 'manual');
    final drop =
        tester.widget<StatusCardList>(find.byType(StatusCardList)).onReorder;
    await sortBy(tester, 'Title');
    drop(0, 3);
    await tester.pumpAndSettle();
    expect(saves(), 0);
    expect(sortMode(), 'title');
  });

  for (final mode in ['manual', 'dateAscending']) {
    final manual = mode == 'manual';
    testWidgets(
        'a screen reader is ${manual ? '' : 'not '}offered to move a card '
        'in the order $mode', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester, sortMode: mode);
      final labels = <String?>{};
      void visit(SemanticsNode node) {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ?? <int>[]) {
          labels.add(CustomSemanticsAction.getAction(id)?.label);
        }
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.getSemantics(find.byType(StatusCardList)));
      expect(
        labels.contains('Move down'),
        manual,
        reason: '$labels',
      );
      semantics.dispose();
    });
  }

  for (final toManual in [true, false]) {
    testWidgets(
        'a tooltip that shows as the order becomes '
        '${toManual ? 'manual' : 'another'} breaks nothing', (tester) async {
      await show(tester, sortMode: toManual ? 'dateAscending' : 'manual');
      final gate = source.holdNext(toManual ? 'loadItems' : 'updateListFields');
      await sortBy(tester, toManual ? 'Manual' : 'Date Ascending');
      final button = find.descendant(
        of: find.byType(StatusCard).first,
        matching: find.byType(IconButton),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(button.first));
      await tester.pump(const Duration(seconds: 1));
      final tip = tester.widget<IconButton>(button.first).tooltip!;
      expect(find.text(tip), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<StatusCardList>(find.byType(StatusCardList)).canReorder,
        toManual,
      );
      expect(shown(tester), toManual ? ['3', '1', '2'] : ['1', '2', '3']);
    });
  }

  testWidgets('a card keeps its place and size as the order changes',
      (tester) async {
    // The same order both ways, so that each card can be compared
    await show(tester, sortMode: 'manual');
    await dragFirstToEnd(tester);
    Map<String, Rect> cards() => {
          for (final card in tester.widgetList<StatusCard>(
            find.byType(StatusCard),
          ))
            card.item.id: tester.getRect(find.byWidget(card)),
        };
    final before = cards();
    expect(before, hasLength(3));
    for (final (label, canReorder) in [
      ('Date Ascending', false),
      ('Manual', true),
    ]) {
      await sortBy(tester, label);
      expect(
        tester.widget<StatusCardList>(find.byType(StatusCardList)).canReorder,
        canReorder,
      );
      expect(cards(), before);
    }
  });
}
