import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:status_card_list/data_source/items_page.dart';
import 'package:status_card_list/models/card_list_config.dart';
import 'package:status_card_list/providers/context_provider.dart';
import 'package:status_card_list/providers/data_source_provider.dart';
import 'package:status_card_list/providers/items_provider.dart';
import 'package:status_card_list/screens/home_screen.dart';

import '../support/gated_data_source.dart';

/// The search box on the real screen, and what a context switch does to it.
void main() {
  late _SearchedDataSource source;
  late ProviderContainer container;
  late WidgetRef ref;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    source = _SearchedDataSource(await SharedPreferences.getInstance());
    await source.initialize();
    container = ProviderContainer(
      overrides: [dataSourceProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
  });

  Future<void> openSearch(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: Consumer(builder: (_, widgetRef, __) {
        ref = widgetRef;
        return const MaterialApp(
          home: HomeScreen(cardListConfig: CardListConfig(searchEnabled: true)),
        );
      }),
    ));
    await tester.pumpAndSettle();
    await openSearch(tester);
  }

  void switchContext() =>
      resetContextState(ref, defaultListId: source.defaultListId);

  testWidgets('a context switch closes the search box and empties it',
      (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'task');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(source.searches.last, 'task');

    switchContext();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(container.read(searchQueryProvider), isNull);
    expect(source.searches.last, isNull);

    await openSearch(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
  });

  testWidgets('a search typed just before a context switch does not run',
      (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'task');
    await tester.pump(const Duration(milliseconds: 100));
    switchContext();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(container.read(searchQueryProvider), isNull);
    expect(source.searches, everyElement(isNull));
  });

  testWidgets('a context switch loads the new list once', (tester) async {
    await show(tester);
    final loads = source.searches.length;
    switchContext();
    await tester.pumpAndSettle();
    expect(source.searches, hasLength(loads + 1));
  });

  testWidgets('the back button closes the search box and ends the search',
      (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'task');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(source.searches.last, isNull);
  });
}

/// Keeps what was searched for in each load.
class _SearchedDataSource extends GatedDataSource {
  _SearchedDataSource(super.prefs);

  final searches = <String?>[];

  @override
  Future<ItemsPage> loadItems({
    required String listId,
    String sortMode = 'manual',
    int limit = 50,
    int offset = 0,
    String? searchQuery,
  }) {
    searches.add(searchQuery);
    return super.loadItems(
      listId: listId,
      sortMode: sortMode,
      limit: limit,
      offset: offset,
      searchQuery: searchQuery,
    );
  }
}
