import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/actions_provider.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/providers/navigation_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card_list.dart';
import 'package:status_card_list/widgets/related_items_section.dart';

import '../support/gated_data_source.dart';

/// Calls that outlive a context switch without belonging to a notifier it
/// replaces: a card's detail, a move, a reorder, going to an item, finding a
/// related item. Each is run with no switch, where its result must arrive, and
/// with one while it is in flight, where it must write nothing.
/// context_switch_test.dart has the loads of the lists, items and board.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;
  late WidgetRef ref;

  setUp(() async {
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> show(WidgetTester tester, Widget child,
      {bool settle = true}) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return MaterialApp(home: child);
      }),
    ));
    settle ? await tester.pumpAndSettle() : await tester.pump();
  }

  void switchContext() =>
      resetContextState(ref, defaultListId: source.defaultListId);

  for (final switched in [false, true]) {
    final when = switched ? 'after a switch' : 'with no switch';

    testWidgets('a detail that loads $when', (tester) async {
      await show(tester, const SizedBox());
      final gate = source.holdNext('loadItemDetail');
      final call = container.read(actionsProvider).loadItemDetail('1');
      if (switched) switchContext();
      gate.complete();
      expect((await call).id, '1');
      expect(container.read(itemCacheProvider).keys, switched ? [] : ['1']);
    });

    testWidgets('a detail that fails $when', (tester) async {
      await show(tester, const SizedBox());
      final gate = source.holdNext('loadItemDetail');
      final call = loadItemDetailTracked(ref, '1');
      if (switched) switchContext();
      gate.completeError(StateError('refused'));
      expect(await call, isFalse);
      expect(container.read(detailLoadFailedProvider),
          switched ? <String>{} : {'1'});
    });

    testWidgets('a move that finishes $when', (tester) async {
      await show(tester, const SizedBox());
      final target =
          (await source.loadLists()).map((c) => c.uuid).toList()[1];
      container.listen(itemsProvider, (_, __) {});
      await tester.pumpAndSettle();
      final gate = source.holdNext('moveItem');
      final call = container
          .read(actionsProvider)
          .moveItem('1', source.defaultListId, target);
      if (switched) switchContext();
      await tester.pumpAndSettle();
      final stamped = container.read(itemCacheProvider)['1']!.movedAt;
      expect(stamped, isNull);

      gate.complete();
      expect(await call, isTrue);
      expect(container.read(itemToListIndexProvider)['1'],
          switched ? source.defaultListId : target);
      expect(container.read(itemCacheProvider)['1']!.movedAt,
          switched ? isNull : isNotNull);
      expect(container.read(itemsProvider).requireValue.map((i) => i.id),
          switched ? contains('1') : isNot(contains('1')));
    });

    if (switched) {
      testWidgets('a related item that is not found $when is still looked for',
          (tester) async {
        final gate = source.holdNext('findListContainingItem');
        await show(
          tester,
          settle: false,
          const Scaffold(
            body: RelatedItemsSection(relatedNotices: [
              {'id': '1', 'title': 'Task 1'},
            ]),
          ),
        );
        final again = source.holdNext('findListContainingItem');
        switchContext();
        for (var i = 0; i < 3; i++) {
          await tester.pump();
        }
        gate.completeError(StateError('refused'));
        await tester.pump();
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        again.complete();
        await tester.pumpAndSettle();
        expect(find.byType(TextButton), findsOneWidget);
      });
    }

    testWidgets('a related item that is found $when', (tester) async {
      final gate = source.holdNext('findListContainingItem');
      // One frame: the section shows a spinner until the item is found.
      await show(
        tester,
        settle: false,
        const Scaffold(
          body: RelatedItemsSection(relatedNotices: [
            {'id': '1', 'title': 'Task 1'},
          ]),
        ),
      );
      expect(source.calls('findListContainingItem'), 1);
      final again = switched ? source.holdNext('findListContainingItem') : null;
      if (switched) switchContext();
      // The list configs arrive, and the section is drawn as still looking.
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(container.read(itemToListIndexProvider),
          switched ? isEmpty : {'1': source.defaultListId});
      expect(find.byType(CircularProgressIndicator),
          switched ? findsOneWidget : findsNothing);

      // The new context is asked too, and its answer is the one kept.
      expect(source.calls('findListContainingItem'), switched ? 2 : 1);
      again?.complete();
      await tester.pump();
      await tester.pump();
      expect(container.read(itemToListIndexProvider),
          {'1': source.defaultListId});
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    if (switched) {
      testWidgets('a related item found before a switch is looked for again',
          (tester) async {
        const section = Scaffold(
          body: RelatedItemsSection(relatedNotices: [
            {'id': '1', 'title': 'Task 1'},
          ]),
        );
        await show(tester, section);
        expect(find.byType(TextButton), findsOneWidget);
        final again = source.holdNext('findListContainingItem');
        switchContext();
        await tester.pump();
        await tester.pump();
        expect(source.calls('findListContainingItem'), 2);
        expect(find.byType(TextButton), findsNothing);
        again.completeError(StateError('not found'));
        await tester.pumpAndSettle();
        expect(find.byType(TextButton), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    }

    testWidgets('a reorder that is saved $when', (tester) async {
      final list = (await source.loadLists()).first;
      await source.updateList(list.uuid, list.copyWith(sortMode: 'manual'));
      await show(tester, const HomeScreen());
      final gate = source.holdNext('updateItemPosition');
      tester
          .widget<StatusCardList>(find.byType(StatusCardList))
          .onReorder(0, 2);
      if (switched) switchContext();
      await tester.pumpAndSettle();
      final loads = source.calls('loadItems');
      gate.complete();
      await tester.pumpAndSettle();
      expect(source.calls('loadItems'), switched ? loads : greaterThan(loads));
      expect(source.calls('updateListFields'), 0);
    });
  }

  group('going to an item', () {
    testWidgets('with no switch scrolls to it', (tester) async {
      await show(tester, const SizedBox());
      await navigateToItem(ref, source.defaultListId, '1');
      expect(container.read(pendingScrollItemIdProvider), '1');
      expect(container.read(expandedItemIdProvider), '1');
      await tester.pump(const Duration(seconds: 2));
      expect(container.read(navigatedItemIdProvider), isNull);
    });

    testWidgets('leaves the highlight of a new context alone', (tester) async {
      await show(tester, const SizedBox());
      await navigateToItem(ref, source.defaultListId, '1');
      switchContext();
      container.read(navigatedItemIdProvider.notifier).state = '1';
      await tester.pump(const Duration(seconds: 2));
      expect(container.read(navigatedItemIdProvider), '1');
    });

    testWidgets('that fails with no switch clears what it set', (tester) async {
      await show(tester, const SizedBox());
      final gate = source.holdNext('loadItemDetail');
      final call = navigateToItem(ref, source.defaultListId, '4');
      await tester.pumpAndSettle();
      expect(container.read(expandedItemIdProvider), '4');
      gate.completeError(StateError('refused'));
      await call;
      expect(container.read(expandedItemIdProvider), isNull);
      expect(container.read(navigatedItemIdProvider), isNull);
    });

    // What the new context has opened by the time the old call returns.
    void openAnother() {
      container.read(expandedItemIdProvider.notifier).state = 'new';
      container.read(navigatedItemIdProvider.notifier).state = 'new';
    }

    void expectAnotherStillOpen() {
      expect(container.read(expandedItemIdProvider), 'new');
      expect(container.read(navigatedItemIdProvider), 'new');
      expect(container.read(pendingScrollItemIdProvider), isNull);
    }

    testWidgets('stops when the switch comes during the list load',
        (tester) async {
      await show(tester, const SizedBox());
      container.listen(itemsProvider, (_, __) {});
      await tester.pumpAndSettle();
      final gate = source.holdNext('loadItems');
      final call = navigateToItem(ref, source.defaultListId, '1');
      await tester.idle();
      switchContext();
      openAnother();
      gate.complete();
      await call;
      expectAnotherStillOpen();
      expect(source.calls('loadItemDetail'), 0);
    });

    for (final fails in [false, true]) {
      testWidgets(
          'stops when the switch comes before the detail '
          '${fails ? 'fails' : 'loads'}', (tester) async {
        await show(tester, const SizedBox());
        final gate = source.holdNext('loadItemDetail');
        // '4' is in another list, so its detail is asked for.
        final call = navigateToItem(ref, source.defaultListId, '4');
        await tester.pumpAndSettle();
        expect(source.calls('loadItemDetail'), 1);
        switchContext();
        openAnother();
        fails ? gate.completeError(StateError('refused')) : gate.complete();
        await call;
        expectAnotherStillOpen();
        await tester.pump(const Duration(seconds: 2));
      });
    }

    // In a debug build the replaced ItemsNotifier throws when asked for its
    // items, which hides whether the call stopped by itself. A release build
    // has no such check, so here the version moves and the notifier stays.
    testWidgets('stops by itself, with no error to stop it', (tester) async {
      await show(tester, const SizedBox());
      container.listen(itemsProvider, (_, __) {});
      final gate = source.holdNext('loadItemDetail');
      final call = navigateToItem(ref, source.defaultListId, '4');
      await tester.pumpAndSettle();
      container.read(contextVersion.notifier).state++;
      gate.complete();
      await call;
      expect(container.read(pendingScrollItemIdProvider), isNull);
      expect(container.read(itemsProvider).requireValue.map((i) => i.id),
          isNot(contains('4')));
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
