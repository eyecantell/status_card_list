import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';
import 'package:status_card_list/providers/view_mode_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card_list.dart';
import 'package:status_card_list/widgets/kanban_board.dart';
import 'package:status_card_list/widgets/kanban_card.dart';

import '../support/gated_data_source.dart';

/// The message after a move and its Undo button, on the real screen, whichever
/// view the move was made in and whichever is shown when Undo is pressed.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;
  late WidgetRef ref;
  late String from;
  late String to;

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
    from = source.defaultListId;
    to = (await source.loadLists()).map((c) => c.uuid).elementAt(1);
  });

  Future<void> goTo(WidgetTester tester, String view) async {
    container.read(viewModeProvider.notifier).set(view);
    await tester.pumpAndSettle();
    expect(find.byType(KanbanBoard),
        view == 'kanban' ? findsOneWidget : findsNothing);
  }

  Future<void> show(WidgetTester tester, String view) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return const MaterialApp(home: HomeScreen());
      }),
    ));
    await tester.pumpAndSettle();
    await goTo(tester, view);
  }

  /// Moves item 1 out of the first list, the way each view does.
  void move(WidgetTester tester, String view) {
    if (view == 'kanban') {
      final card = tester
          .widgetList<KanbanCard>(find.byType(KanbanCard))
          .firstWhere((c) => c.item.id == '1');
      card.onMove!('1', from, to);
    } else {
      final list = tester.widget<StatusCardList>(find.byType(StatusCardList));
      list.onStatusChanged(
          container.read(itemsProvider).requireValue.first, to);
    }
  }

  Iterable<String> inList() =>
      container.read(itemsProvider).requireValue.map((i) => i.id);

  Iterable<String> inColumn(String id) =>
      container.read(kanbanItemsProvider(id)).requireValue.map((i) => i.id);

  final failure = find.textContaining("Couldn't undo");

  for (final madeIn in ['list', 'kanban']) {
    for (final undoneIn in ['list', 'kanban']) {
      testWidgets('a move made in $madeIn is undone from $undoneIn',
          (tester) async {
        await show(tester, madeIn);
        move(tester, madeIn);
        await tester.pumpAndSettle();
        expect(find.textContaining('moved to Saved'), findsOneWidget);
        expect(inList(), isNot(contains('1')));

        await goTo(tester, undoneIn);
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(failure, findsNothing);
        expect(await source.findListContainingItem('1'), from);
        expect(inList(), contains('1'));
        if (undoneIn == 'kanban') {
          expect(inColumn(from), contains('1'));
          expect(inColumn(to), isNot(contains('1')));
        }
      });
    }

    testWidgets('an undo in $madeIn that is refused says so', (tester) async {
      await show(tester, madeIn);
      move(tester, madeIn);
      await tester.pumpAndSettle();
      final gate = source.holdNext('moveItem');
      await tester.tap(find.text('Undo'));
      gate.completeError(StateError('refused'));
      await tester.pumpAndSettle();
      expect(failure, findsOneWidget);
      expect(await source.findListContainingItem('1'), to);
    });

    testWidgets('a move in $madeIn that is refused says so', (tester) async {
      await show(tester, madeIn);
      source.holdNext('moveItem').completeError(StateError('refused'));
      move(tester, madeIn);
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't move Task 1"), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('Undo of a move in $madeIn asks nothing of a new context',
        (tester) async {
      await show(tester, madeIn);
      move(tester, madeIn);
      await tester.pumpAndSettle();
      resetContextState(ref, defaultListId: from);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(source.calls('moveItem'), 1);
      expect(failure, findsOneWidget);
    });
  }

  testWidgets('a move that finishes after a switch offers no Undo',
      (tester) async {
    await show(tester, 'list');
    final gate = source.holdNext('moveItem');
    move(tester, 'list');
    resetContextState(ref, defaultListId: from);
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('moved to Saved'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('an undo that returns after a switch reloads nothing',
      (tester) async {
    await show(tester, 'list');
    move(tester, 'list');
    await tester.pumpAndSettle();
    final gate = source.holdNext('moveItem');
    await tester.tap(find.text('Undo'));
    resetContextState(ref, defaultListId: from);
    await tester.pumpAndSettle();
    final loads = source.calls('loadItems');
    gate.complete();
    await tester.pumpAndSettle();
    expect(source.calls('loadItems'), loads);
    expect(failure, findsNothing);
  });
}
