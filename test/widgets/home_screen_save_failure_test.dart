import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/lists_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';
import 'package:status_card_list/status_card.dart';
import 'package:status_card_list/status_card_list.dart';

import '../support/gated_data_source.dart';

/// The real screen when what the person changed about a list is not saved.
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

  Future<void> show(WidgetTester tester, [bool withScreen = true]) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: withScreen ? const HomeScreen() : const Scaffold()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> sortByTitle(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Sort order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title').last);
    await tester.pumpAndSettle();
  }

  Future<void> saveSettings(WidgetTester tester) async {
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  Future<void> drag(WidgetTester tester) async {
    tester.widget<StatusCardList>(find.byType(StatusCardList)).onReorder(0, 2);
    await tester.pumpAndSettle();
  }

  for (final (name, method, act, what) in [
    ('sort order', 'updateListFields', sortByTitle, 'the sort order'),
    ('settings', 'updateList', saveSettings, 'the settings of Review'),
    ('drag', 'updateListFields', drag, 'the sort order'),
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

  testWidgets('a sort order that is refused loads nothing', (tester) async {
    await show(tester);
    final loads = source.calls('loadItems');
    final gate = source.holdNext('updateListFields');
    await sortByTitle(tester);
    gate.completeError(StateError('refused'));
    await tester.pumpAndSettle();
    expect(source.calls('loadItems'), loads);
  });

  testWidgets('a drag saved after the screen is gone raises nothing',
      (tester) async {
    await show(tester);
    final gate = source.holdNext('updateItemPosition');
    await drag(tester);
    await show(tester, false);
    gate.complete();
    await tester.pumpAndSettle();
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
