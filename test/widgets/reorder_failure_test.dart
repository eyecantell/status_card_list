import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/kanban_providers.dart';
import 'package:status_card_list/providers/view_mode_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';
import 'package:status_card_list/status_card_list.dart';
import 'package:status_card_list/widgets/kanban_card.dart';

import '../support/gated_data_source.dart';

/// A card dragged to another place in its list, on the real screen.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;
  late WidgetRef ref;
  final notSaved = find.text("Couldn't save the order of the cards — "
      'check your connection and try again.');

  setUp(() async {
    source = await GatedDataSource.create();
    // The list view lets a card be dragged in this order only.
    final list = (await source.loadLists()).first;
    await source.updateList(list.uuid, list.copyWith(sortMode: 'manual'));
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> goTo(WidgetTester tester, String view) async {
    container.read(viewModeProvider.notifier).set(view);
    await tester.pumpAndSettle();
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

  /// Puts the first card of the first list last.
  Future<void> drag(WidgetTester tester, String view) async {
    view == 'list'
        ? tester
            .widget<StatusCardList>(find.byType(StatusCardList))
            .onReorder(0, 3)
        : tester
            .widget<ReorderableListView>(find.byType(ReorderableListView).first)
            .onReorder(0, 3);
    await tester.pumpAndSettle();
  }

  List<String> shown(WidgetTester tester, String view) => [
        if (view == 'list')
          for (final card in tester.widgetList<StatusCard>(
            find.byType(StatusCard),
          ))
            card.item.id
        else
          for (final card in tester.widgetList<KanbanCard>(
            find.byType(KanbanCard),
          ))
            if (card.listId == source.defaultListId) card.item.id,
      ];

  for (final view in ['list', 'kanban']) {
    final other = view == 'list' ? 'kanban' : 'list';

    testWidgets('a place in the $view view that is refused says so',
        (tester) async {
      await show(tester, view);
      final before = shown(tester, view);
      expect(before, hasLength(3));
      final gate = source.holdNext('updateItemPosition');
      await drag(tester, view);
      expect(notSaved, findsNothing);
      gate.completeError(StateError('refused'));
      await tester.pumpAndSettle();
      expect(notSaved, findsOneWidget);
      expect(shown(tester, view), before);
      expect(source.calls('updateListFields'), 0);
    });

    testWidgets('a place in the $view view that is saved says nothing',
        (tester) async {
      await show(tester, view);
      final before = shown(tester, view);
      await drag(tester, view);
      expect(shown(tester, view), isNot(before));
      expect(find.byType(SnackBar), findsNothing);
    });

    for (final refused in [false, true]) {
      testWidgets(
          'a place in the $view view that is ${refused ? 'refused' : 'saved'} '
          'after the person has gone to the other', (tester) async {
        await show(tester, view);
        final before = shown(tester, view);
        final gate = source.holdNext('updateItemPosition');
        await drag(tester, view);
        await goTo(tester, other);
        refused ? gate.completeError(StateError('refused')) : gate.complete();
        await tester.pumpAndSettle();
        expect(notSaved, refused ? findsOneWidget : findsNothing);
        expect(
          shown(tester, other),
          refused ? before : [...before.skip(1), before.first],
        );
      });

      testWidgets(
          'a place in the $view view that is ${refused ? 'refused' : 'saved'} '
          'after a context switch', (tester) async {
        await show(tester, view);
        final gate = source.holdNext('updateItemPosition');
        await drag(tester, view);
        resetContextState(ref, defaultListId: source.defaultListId);
        await tester.pumpAndSettle();
        final loads = source.calls('loadItems');
        refused ? gate.completeError(StateError('refused')) : gate.complete();
        await tester.pumpAndSettle();
        expect(
          find.text("Couldn't save the order of the cards of the lists you "
              'left.'),
          refused ? findsOneWidget : findsNothing,
        );
        expect(source.calls('loadItems'), loads);
      });
    }
  }

  for (final refused in [false, true]) {
    testWidgets(
        'a place that is ${refused ? 'refused' : 'saved'} after the screen is '
        'gone raises nothing', (tester) async {
      await show(tester, 'list');
      final gate = source.holdNext('updateItemPosition');
      await drag(tester, 'list');
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const SizedBox(),
      ));
      refused ? gate.completeError(StateError('refused')) : gate.complete();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a place saved after a switch makes no column for the old list',
      (tester) async {
    await show(tester, 'list');
    final gate = source.holdNext('updateItemPosition');
    await drag(tester, 'list');
    resetContextState(ref, defaultListId: source.defaultListId);
    await tester.pumpAndSettle();
    expect(container.exists(kanbanItemsProvider(source.defaultListId)), isFalse);
    gate.complete();
    await tester.idle();
    expect(container.exists(kanbanItemsProvider(source.defaultListId)), isFalse);
    expect(container.read(itemsProvider).hasValue, isTrue);
  });
}
