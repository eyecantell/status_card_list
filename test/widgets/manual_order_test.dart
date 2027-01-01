import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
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
      child: const MaterialApp(home: HomeScreen()),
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

  /// Holds the first card, then drags it below the last.
  Future<void> dragFirstToEnd(WidgetTester tester) async {
    final cards = find.byType(StatusCard);
    final gesture = await tester.startGesture(tester.getCenter(cards.first));
    await tester.pump(const Duration(milliseconds: 600));
    final end = tester.getBottomLeft(cards.last).dy;
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, end / 10));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();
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
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    tester
        .widget<DrawerMenu>(find.byType(DrawerMenu))
        .onListSelected(other.uuid);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
    await tester.pumpAndSettle();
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
