import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/actions_provider.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/providers/view_mode_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';
import 'package:status_card_list/status_card_list.dart';
import 'package:status_card_list/widgets/kanban_board.dart';
import 'package:status_card_list/widgets/kanban_card.dart';
import 'package:status_card_list/widgets/move_messages.dart';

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

  /// Moves an item out of the first list, the way each view does.
  void move(WidgetTester tester, String view, [String itemId = '1']) {
    if (view == 'kanban') {
      final card = tester
          .widgetList<KanbanCard>(find.byType(KanbanCard))
          .firstWhere((c) => c.item.id == itemId);
      card.onMove!(itemId, from, to);
    } else {
      final list = tester.widget<StatusCardList>(find.byType(StatusCardList));
      list.onStatusChanged(
          container
              .read(itemsProvider)
              .requireValue
              .firstWhere((i) => i.id == itemId),
          to);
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

    testWidgets('a switch takes down the message of a move in $madeIn at once',
        (tester) async {
      await show(tester, madeIn);
      move(tester, madeIn);
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsOneWidget);
      resetContextState(ref, defaultListId: from);
      await tester.pump();
      expect(find.text('Undo'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  testWidgets('a switch takes down messages that wait their turn',
      (tester) async {
    await show(tester, 'list');
    final messenger =
        tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger));
    messenger.showSnackBar(const SnackBar(content: Text('first')));
    messenger.showSnackBar(const SnackBar(content: Text('second')));
    await tester.pumpAndSettle();
    resetContextState(ref, defaultListId: from);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Undo after a switch made when the screen is gone is refused',
      (tester) async {
    await show(tester, 'list');
    move(tester, 'list');
    await tester.pumpAndSettle();
    // No screen is left to take the message down.
    tester.state<NavigatorState>(find.byType(Navigator)).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsNothing);
    resetContextState(ref, defaultListId: from);
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(source.calls('moveItem'), 1);
    expect(failure, findsOneWidget);
  });

  for (final (madeIn, shownIn) in [('list', 'kanban'), ('kanban', 'list')]) {
    testWidgets('a move made in $madeIn that finishes in $shownIn shows there',
        (tester) async {
      await show(tester, madeIn);
      final gate = source.holdNext('moveItem');
      move(tester, madeIn);
      await goTo(tester, shownIn);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('Task 1 moved to Saved'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(inList(), isNot(contains('1')));
      if (shownIn == 'kanban') {
        expect(inColumn(from), isNot(contains('1')));
        expect(inColumn(to), contains('1'));
      }
    });

    testWidgets('a move made in $madeIn that is refused in $shownIn says so',
        (tester) async {
      await show(tester, madeIn);
      final gate = source.holdNext('moveItem');
      move(tester, madeIn);
      await goTo(tester, shownIn);
      gate.completeError(StateError('refused'));
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't move Task 1"), findsOneWidget);
    });
  }

  testWidgets('a card moved on the board is in the list it went to',
      (tester) async {
    container.read(currentListIdProvider.notifier).state = to;
    await show(tester, 'list');
    expect(inList(), isNot(contains('1')));
    await tester.tap(find.byTooltip('Board view'));
    await tester.pumpAndSettle();
    move(tester, 'kanban');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();
    expect(inList(), contains('1'));
    expect(
        tester
            .widget<StatusCardList>(find.byType(StatusCardList))
            .items
            .map((i) => i.id),
        contains('1'));
  });

  testWidgets('a move on the board changes both columns', (tester) async {
    await show(tester, 'kanban');
    final loads = source.calls('loadItems');
    move(tester, 'kanban');
    await tester.pumpAndSettle();
    expect(inColumn(from), isNot(contains('1')));
    expect(inColumn(to), contains('1'));
    // Only the column it went to: the other drops the card at once.
    expect(source.calls('loadItems'), loads + 1);
  });

  testWidgets('a move refused after its screen is gone still says so',
      (tester) async {
    await show(tester, 'list');
    final gate = source.holdNext('moveItem');
    move(tester, 'list');
    tester.state<NavigatorState>(find.byType(Navigator)).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsNothing);
    gate.completeError(StateError('refused'));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't move Task 1"), findsOneWidget);
  });

  testWidgets('a card leaves a column that is loading at once', (tester) async {
    await show(tester, 'kanban');
    container.invalidate(kanbanItemsProvider(from));
    final gate = source.holdNext('loadItems');
    await tester.pump();
    final column = container.read(kanbanItemsProvider(from));
    expect(column.isLoading && column.hasValue, isTrue);

    final loads = source.calls('loadItems');
    // The column's next load is slow too: the card must not wait for it.
    final next = source.holdNext('loadItems');
    move(tester, 'kanban');
    await tester.pump();
    expect(container.read(kanbanItemsProvider(from)).isLoading, isTrue);
    expect(container.read(kanbanItemsProvider(from)).value!.map((i) => i.id),
        isNot(contains('1')));
    // Both: the load under way may have been answered before the move.
    expect(source.calls('loadItems'), loads + 2);
    gate.complete();
    next.complete();
    await tester.pumpAndSettle();
    expect(inColumn(from), isNot(contains('1')));
    expect(inColumn(to), contains('1'));
  });

  testWidgets('a move that outlasts its messenger is not reported',
      (tester) async {
    Widget app(bool withScreen) => UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: withScreen
                ? const ScaffoldMessenger(child: HomeScreen())
                : const Scaffold(),
          ),
        );
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    await goTo(tester, 'kanban');
    final gate = source.holdNext('moveItem');
    move(tester, 'kanban');
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a move on the board into a permanent-delete list asks first',
      (tester) async {
    source = _WithDeleteList(await SharedPreferences.getInstance());
    await source.initialize();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
    await show(tester, 'kanban');
    to = 'x-deleted';

    move(tester, 'kanban');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(source.calls('moveItem'), 0);

    move(tester, 'kanban');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Permanently delete'));
    await tester.pumpAndSettle();
    expect(source.calls('moveItem'), 1);
    expect(find.textContaining('permanently deleted'), findsOneWidget);

    // Confirmed after a switch that the board stays through
    move(tester, 'kanban', '2');
    await tester.pumpAndSettle();
    resetContextState(ref, defaultListId: source.defaultListId);
    container.read(listConfigsProvider);
    await tester.idle();
    await tester.pump();
    expect(find.byType(KanbanBoard), findsOneWidget);
    await tester.tap(find.text('Permanently delete'));
    await tester.pumpAndSettle();
    expect(source.calls('moveItem'), 1);
  });

  testWidgets('a delete in the list confirmed after a switch is not made',
      (tester) async {
    source = _WithDeleteList(await SharedPreferences.getInstance());
    await source.initialize();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
    await show(tester, 'list');
    for (final switched in [true, false]) {
      await tester.drag(find.byType(StatusCard).first, const Offset(600, 0));
      await tester.pumpAndSettle();
      if (switched) {
        resetContextState(ref, defaultListId: source.defaultListId);
        // All is there before the next frame, so the list never goes.
        container.read(listConfigsProvider);
        container.read(itemsProvider);
        await tester.idle();
        await tester.pump();
        expect(find.byType(StatusCardList), findsOneWidget);
      }
      await tester.tap(find.text('Permanently delete'));
      await tester.pumpAndSettle();
      expect(source.calls('moveItem'), switched ? 0 : 1);
    }
  });

  testWidgets('a new message takes the place of the last', (tester) async {
    await show(tester, 'kanban');
    move(tester, 'kanban');
    await tester.pumpAndSettle();
    move(tester, 'kanban', '2');
    await tester.pumpAndSettle();
    expect(find.textContaining('Task 1 moved'), findsNothing);
    expect(find.textContaining('Task 2 moved'), findsOneWidget);

    final gate = source.holdNext('moveItem');
    move(tester, 'kanban', '3');
    gate.completeError(StateError('refused'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Task 2 moved'), findsNothing);
    expect(find.textContaining("Couldn't move"), findsOneWidget);
  });

  testWidgets('the message goes after five seconds', (tester) async {
    await show(tester, 'list');
    move(tester, 'list');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('a move into a permanent-delete list says so', (tester) async {
    await show(tester, 'list');
    showMovedMessage(
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)),
      isDark: false,
      actions: container.read(actionsProvider),
      switched: () => false,
      itemId: '1',
      itemTitle: 'Task 1',
      fromListId: from,
      targetListId: 'x-deleted',
      targetConfig: const ListConfig(
        uuid: 'x-deleted',
        name: 'Deleted',
        swipeActions: {},
        buttons: {},
        isHidden: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Task 1 permanently deleted'), findsOneWidget);
  });

  for (final madeIn in ['list', 'kanban']) {
    testWidgets('a move in $madeIn that finishes after a switch offers no Undo',
        (tester) async {
      await show(tester, madeIn);
      final gate = source.holdNext('moveItem');
      move(tester, madeIn);
      resetContextState(ref, defaultListId: from);
      await tester.pumpAndSettle();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('moved to Saved'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    });
  }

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

/// Has a hidden list that deletes for good what is moved there.
class _WithDeleteList extends GatedDataSource {
  _WithDeleteList(super.prefs);

  @override
  Future<List<ListConfig>> loadLists() async => [
        for (final list in await super.loadLists())
          list.copyWith(swipeActions: {'right': 'x-deleted'}),
        const ListConfig(
          uuid: 'x-deleted',
          name: 'Deleted',
          swipeActions: {},
          buttons: {},
          isHidden: true,
        ),
      ];
}
