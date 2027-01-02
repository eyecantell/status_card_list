import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/models/list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';

import '../support/gated_data_source.dart';

/// The real screen when what the person changed about a list is not saved.
void main() {
  late GatedDataSource source;
  late ProviderContainer container;
  late WidgetRef ref;
  final deleted = <String>[];

  setUp(() async {
    deleted.clear();
    source = await GatedDataSource.create();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> show(WidgetTester tester, [bool withScreen = true]) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return MaterialApp(
          home: withScreen
              ? HomeScreen(
                  cardListConfig: CardListConfig(
                    isListDeletable: (_) => true,
                    onDeleteList: deleted.add,
                  ),
                )
              : const Scaffold(),
        );
      }),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> sortByTitle(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Sort order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title').last);
    await tester.pumpAndSettle();
  }

  Future<void> openSettings(WidgetTester tester) async {
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List settings').first);
    await tester.pumpAndSettle();
  }

  Future<void> saveSettings(WidgetTester tester) async {
    await openSettings(tester);
    await tester.tap(find.widgetWithIcon(ChoiceChip, Icons.star));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  void switchContext() =>
      resetContextState(ref, defaultListId: source.defaultListId);

  for (final (name, method, act, what) in [
    ('sort order', 'updateListFields', sortByTitle, 'the sort order'),
    ('settings', 'updateListFields', saveSettings, 'the settings of Review'),
  ]) {
    testWidgets('a $name that is refused says so and leaves the cards',
        (tester) async {
      await show(tester);
      final lists = container.read(listConfigsProvider);
      final gate = source.holdNext(method);
      await act(tester);
      gate.completeError(StateError('refused'));
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't save $what"), findsOneWidget);
      expect(find.byType(StatusCard), findsWidgets);
      expect(container.read(listConfigsProvider), lists);
    });

    testWidgets('a $name that is saved says nothing', (tester) async {
      await show(tester);
      await act(tester);
      expect(source.calls(method), 1);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(StatusCard), findsWidgets);
    });
  }

  testWidgets('settings saved as they were are not sent', (tester) async {
    await show(tester);
    await openSettings(tester);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(source.calls('updateListFields'), 0);
    expect(source.calls('updateList'), 0);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('settings leave a sort order saved meanwhile', (tester) async {
    await show(tester);
    ListConfig shown() => container.read(listConfigsProvider).requireValue.first;
    final gate = source.holdNext('updateListFields');
    await saveSettings(tester);
    await sortByTitle(tester);
    gate.complete();
    await tester.pumpAndSettle();
    expect(shown().sortMode, 'title');
    expect(shown().iconName, 'star');
    expect((await source.loadLists()).first, shown());
  });

  testWidgets('a sort order that is refused loads nothing', (tester) async {
    await show(tester);
    final loads = source.calls('loadItems');
    final gate = source.holdNext('updateListFields');
    await sortByTitle(tester);
    gate.completeError(StateError('refused'));
    await tester.pumpAndSettle();
    expect(source.calls('loadItems'), loads);
  });

  testWidgets('settings opened before a context switch are not saved after it',
      (tester) async {
    await show(tester);
    await openSettings(tester);
    // The new context has a list with the same id.
    switchContext();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(source.calls('updateListFields'), 0);
    expect(find.text("Couldn't save the settings of Review of the lists you left."),
        findsOneWidget);
  });

  for (final switched in [false, true]) {
    testWidgets(
        'a list is ${switched ? 'not ' : ''}deleted '
        '${switched ? 'after' : 'without'} a context switch', (tester) async {
      await show(tester);
      await openSettings(tester);
      if (switched) switchContext();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete List'));
      await tester.pumpAndSettle();
      expect(deleted, switched ? isEmpty : [source.defaultListId]);
      expect(find.text("Couldn't delete Review of the lists you left."),
          switched ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('a sort order refused after a context switch names the old lists',
      (tester) async {
    await show(tester);
    final gate = source.holdNext('updateListFields');
    await sortByTitle(tester);
    switchContext();
    await tester.pumpAndSettle();
    gate.completeError(StateError('refused'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't save the sort order of the lists you left."),
        findsOneWidget);
  });

  testWidgets('a sort order saved after a context switch loads nothing',
      (tester) async {
    await show(tester);
    final gate = source.holdNext('updateListFields');
    await sortByTitle(tester);
    switchContext();
    await tester.pumpAndSettle();
    final loads = source.calls('loadItems');
    gate.complete();
    await tester.pumpAndSettle();
    expect(source.calls('loadItems'), loads);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a sort order saved after the screen is gone raises nothing',
      (tester) async {
    await show(tester);
    final gate = source.holdNext('updateListFields');
    await sortByTitle(tester);
    await show(tester, false);
    gate.complete();
    await tester.pumpAndSettle();
    expect(container.read(listConfigsProvider).requireValue.first.sortMode,
        'title');
  });
}
