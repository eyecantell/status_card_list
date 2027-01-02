# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **`KanbanColumnNotifier.isLoadUnderWay`** — whether a load of a board column is under way, which the column's state does not say once a card was dragged meanwhile.
- **`shownListCountsProvider`** — the list counts to show: those that `listCountsProvider` last loaded in the current context, and none until it has. An app that shows counts itself should watch it in place of `listCountsProvider`, which keeps the old context's counts until new ones load.
- **`ListConfigsNotifier.updateConfig(from:)`** — pass the config that the new one was made from, and only what differs is saved, through `updateListFields`. The settings dialog of `HomeScreen` does so. Without it the whole list is saved, as before.
- **`resetContextStateIn()`** — `resetContextState()` for a caller that holds a `ProviderContainer`, whose widget may be gone by the time a switch ends.
- **`resetContextState()` helper** — canonical function in `context_provider.dart` that resets all context-dependent providers on context switch. Consuming apps should call this instead of manually resetting individual providers. Clears list ID, item cache, item-to-list index, navigation state, and invalidates async providers.
- **`CardListConfig.onContextChanged` callback** — optional `Future<void> Function(String contextId)?` that lets consuming apps handle context-switch provider mutations themselves. When provided, `DrawerMenu` delegates to the callback instead of performing internal invalidations. This decouples context-switching logic from library versioning.
- **Empty-state UI for contexts with no lists** — `HomeScreen` now shows "No lists available for this company." with a working drawer (for switching contexts) instead of an infinite spinner when `listConfigsProvider` loads successfully but returns an empty list.
- **Caller-defined sort options** — `SortOption` class replaces the hardcoded `SortMode` enum. Consumers define their own sort options using `byField()`, `byExtra()`, or custom comparators. No engine changes needed to add new sorts.
- **`Item.movedAt` field** — `DateTime?` stamped when an item is moved between lists. Enables "Recently Moved" sorting for trash/archive lists.
- **`CardListConfig.sortOptions`** — optional list of `SortOption` for the sort dropdown. Falls back to `SortOption.defaults` (Manual, Title, Date Ascending, Date Descending).
- **`InMemoryDataSource` accepts `sortOptions`** — optional constructor parameter for local sorting with custom sort options.
- **`InMemoryDataSource` persists items** — `_saveItemsToPrefs()` method saves items after mutation (e.g., `movedAt` stamp).
- **Undo on move** — snackbar with Undo button appears after moving an item via swipe or action icon. 5-second timeout.
- **`CardListConfig.drawerItems`** — optional `List<Widget>` to inject custom entries into the navigation drawer.
- **Optimistic card removal** — cards collapse and disappear immediately on move without waiting for data source refresh.
- **List item counts on startup** — `listCountsProvider` fetches counts via `getStatus()` without loading all items.
- **Tooltips on card action icons**
- **`docs/` directory** — guides for sorting, card interactions, and custom drawer items.

### Changed
- **`ListConfig.sortMode`** — type changed from `SortMode` enum to `String` (default `'manual'`). Backward compatible with persisted enum strings.
- **`CardListDataSource.loadItems(sortMode:)`** — parameter changed from `SortMode` to `String`.
- **Default sort mode** — changed from `dateAscending` to `'manual'` in the abstract interface. Individual list configs can still set their own defaults.
- **Sort dropdown** — now reads labels from `SortOption.label` instead of hardcoded switch statement.
- **Settings and theme toggle** — moved from AppBar actions to navigation drawer.
- **Sort button** — replaced text dropdown with icon-only popup to prevent AppBar overflow.
- **Card icon tap animation** — animates in matching swipe direction.
- **Undo snackbar styling** — outlined button with proper contrast in light/dark themes.

### Removed
- **`SortMode` enum** — deleted `sort_mode.dart` and `sort_mode.g.dart`. Replaced by `SortOption` class.
- **`ItemsNotifier.sortItems()` public method** — sorting logic moved to `SortOption` comparators and `InMemoryDataSource`.

### Fixed
- **A card on the board that went back to its old place** — where a card was dragged within a column while that column loaded, the load could show the old order again, though the new place was saved. The column is now loaded once more when no place in it is being saved any longer.
- **A card on the board that came back after a move** — where a card was dragged within a column while that column loaded, and another was then moved out of it, the load could put the moved one back. The column is now loaded again after such a move, as it was without the drag.
- **Counts of the old context after a switch** — the drawer, the list menu, the board's column headers and `emptyStateBuilder` no longer show them while the new context's counts load, or after they fail to. They show 0, and `emptyStateBuilder` is given an empty map, as when the app starts. A refresh that fails still keeps the last counts. An app that overrides `listCountsProvider` has its counts shown as it returns them.
- **Saves of one list that undid each other** — settings, a sort order and the clean-up after a delete each save only the fields they change, so that none puts back what another changed meanwhile, and a list made during a clean-up stays. The list's name still goes with settings and a clean-up, and can put back a rename made on another device. Settings that were not changed are not sent. `InMemoryDataSource.updateListFields` writes the named fields only. A data source that does not have its own `updateListFields` still writes the whole list, and there two saves at the same time can still undo each other.
- **Actions that point at a deleted list** — each time the lists load, a swipe action, button or card icon that points at a list that is not among them is left out. One stayed where the context was switched during the delete, or the lists had failed to load. Nothing is written for this. `loadLists` has to give every list, hidden ones included: an action that points at a list it leaves out is no longer shown.
- **The clean-up after a delete** — only the lists that pointed at the deleted one are saved, through `updateListFields`, where every list was, through `updateList`. One that is refused no longer makes `deleteConfig` fail after the list is gone; a debug print says so. A data source with its own `updateListFields` now gets the settings and this clean-up there too, and not only the sort order: it has to save each field it is given.
- **Cards left out after a reload** — a next page is no longer asked for while the list loads again, such as after a move, a search or a change of sort order. One that came back after the reload was put below its first page, and the cards between the two were missing until the next one. A next page now also comes in the sort order, and for the search, of the cards it follows. An app that changes `searchQueryProvider` has to call `refresh()` after it, as the engine does.
- **A list that never loads after a context switch, in a debug build** — where the next page was still loading at the switch, the new context's list showed a spinner, and a refresh did not help. It now loads. The same goes for an app that invalidates `itemsProvider` itself. An app has nothing to change.
- **A card dragged during a search** — in the list view no card can be dragged while a search is on, or until the whole list is back after it: the place among the results was saved as the place in the list. A second drag does nothing until the cards have loaded again after the first, nor is a card saved that was held while the cards came in another order. A card opened by a link from beyond the loaded page no longer shifts the place of another, also once its own page has loaded. `CardListDataSource.updateItemPosition` now says what `newPosition` means: the index among the items that `loadItems` gives in manual order with no search. An app whose data source leaves items out of those, such as by a filter of its own, should check that it works out the place in the whole list. `ItemsNotifier` has a new `placeInList`. Other apps need no change beyond moving their pin.
- **A card dragged in a list that is not in manual order** — in the list view a card can now be dragged to another place only while the list is in manual order; people choose Manual in the sort menu first. In another order the drag was saved and the sort order set to manual, yet the card went back to where it was. A drag no longer changes the sort order. A screen reader is no longer offered to move a card either where it cannot be moved. The board always shows the manual order, and is as before. An app needs an option with the id `'manual'` in its `sortOptions` for people to choose it. `StatusCardList` and `StatusCardListExample` have a new `canReorder`, true by default, and `ItemsNotifier` a new `holdsManualOrderOf`. Apps whose sort options have `'manual'` need no change beyond moving their pin.
- **A card's new place that is not saved** — a drag within a list whose save is refused now says "Couldn't save the order of the cards", in the list view and on the board, where nothing was said and the list view left an uncaught error. The card goes back to where it was, and on the board other drags that overlap it, and cards that leave the column meanwhile, now stay as they are. `KanbanColumnNotifier.reorderItem` now returns whether the place was saved; an app that overrides it has to return a `bool`. A drag saved after a context switch no longer loads anything in the new context. Apps need no other change beyond moving their pin.
- **Old cards on the board after a context switch** — where the board stays on screen through a switch, its columns no longer keep the old context's cards, or a spinner that never ends. Each column empties at the switch and loads again once the new context's lists are there, if its list is among them. A permanent delete that is confirmed after a switch is no longer made in the new context, from the board or from the list view, and a `RelatedItemsSection` that stays on screen looks up its items again. `kanbanItemsProvider` and its key are as before, and apps need no change beyond moving their pin.
- **One list's name over another's cards** — where the current list is hidden, or not there, the engine now sets `currentListIdProvider` to the first visible list, whose name was already shown, and loads that list's cards. Moves, drags and the sort order then act on it too. An app can no longer show a hidden list by setting `currentListIdProvider` to it. An app that listens to that provider hears of the change. `navigateToItem` no longer opens an item whose list is hidden or not there: the screen stays as it is and says "This item is no longer available." It also no longer puts the item into another list that was chosen while it loaded. Where every list of a context is hidden, or there is none, `itemsProvider` holds no items, and "New list" is offered in both cases. Apps need no change beyond moving their pin.
- **A spinner with no way out** — a context whose lists are all hidden now says "All lists of this company are hidden.", with the drawer, where the spinner never ended. The spinner itself now has an app bar and the drawer too, so that a person can switch context while the lists load. "New list" is left out of the spinner's. Apps need no change beyond moving their pin.
- **Switching context from the drawer or the app bar** — the drawer now closes when a context is chosen, before the switch and before an app's `onContextChanged` runs; it used to close after. Closing it during a switch no longer leaves the screen on the old context, or takes the screen with it. A switch by the engine itself that fails now says so; an app with its own `onContextChanged` still has to. Such an app must not pop the drawer itself: that pop would now take the screen. A drawer that was open when the lists reload no longer comes back open. Other apps need no change beyond moving their pin.
- **A way out of "Failed to load lists"** — that screen now has an app bar and the drawer, with an app's own entries and header, so that a person who switched to a context whose lists fail can switch back. "New list" is left out there. Apps need no change beyond moving their pin.
- **When a list's settings or sort order are not saved** — the cards stay on screen and a message says so, where "Failed to load lists" took their place. `ListConfigsNotifier.updateConfig` and `setSortMode` now return whether the change was saved, and no longer put an error in `listConfigsProvider` when it was not. An app that calls them should look at what they return, and say so itself when it is false; one that overrides them has to return a `bool`. The error itself is dropped, as it is for a move. Settings opened before a context switch are no longer saved into the new context, nor is a list deleted there, and saves of different lists that overlap keep what each changed. With no lists loaded, the notifier's methods no longer throw the earlier load's error.
- **When a first load fails** — `HomeScreen` shows "Failed to load lists", the start of the error and a Retry button, where it threw while building. Retry loads the cards, the counts and the contexts again too. When the counts or the contexts fail, the screen and the drawer are shown without them, where they threw as well. Apps need no change beyond moving their pin.
- **What the screen keeps after a context switch** — `HomeScreen` takes down the message of a move with its Undo button, closes and empties the search box, and no longer runs a search typed just before the switch. It takes down any other snackbar too, shown or waiting its turn, as a list switch does: an app that shows one of its own about the switch does so after `resetContextState`. Apps that do so already need no change beyond moving their pin.
- **Two refreshes of the list view at once** — `ItemsNotifier.refresh` runs one load at a time, so an older answer can no longer take the place of a newer one. Calls that wait for the same load now share the one that follows it, where each made its own; every caller still returns only once a load asked for after its call is over. Apps need no change beyond moving their pin.
- **A card moved on the board into the list that the list view has open** — it is there when the person goes back to the list. A page of the list that was answered before a move no longer brings the moved card back, and `ItemsNotifier.removeItem` no longer turns a list that has not loaded, or failed to, into an empty one. An item it removes stays out of later pages until the next fresh load. After such a move the list view starts again at its first page. Apps need no change beyond moving their pin.
- **Undo after going from the board to the list, or back** — Undo of a move made on the board no longer fails once the board has left the screen, and each view shows the item again whichever one Undo is pressed in. After a context switch, Undo no longer asks the new context to move the old one's item. Apps need no change beyond moving their pin; `CardListActions.undoMove` and `ListConfig.isPermanentDelete` are new.
- **A move that finishes after the person has gone to the other view** — a move made on the board now says that it was made, or that it was refused, and one made in the list is shown on the board. `CardListActions.moveItem` brings the board's columns in line itself.
- **Context switch while a card's detail, a move, a reorder or a related item is on its way** — what the call returns is no longer written to the new context's item cache, item-to-list index, navigation state or sort mode. Apps need no change beyond moving their pin. An app that writes to the engine's shared state after a wait of its own can use the new `contextSwitchCheck`.
- **Context switch while the lists or the board load** — `ListConfigsNotifier` no longer writes its state after it has been disposed, which raised an uncaught `Bad state: Tried to use ListConfigsNotifier after dispose was called`. A board column's late load no longer puts the old context's items back in the shared cache. Apps need no change beyond moving their pin.
- **Context switch while a list loads** — `ItemsNotifier` no longer writes its state after it has been disposed, which raised an uncaught `Bad state: Tried to use ItemsNotifier after dispose was called`. Apps need no change beyond moving their pin.
- Card flash on move eliminated by optimistic removal
- Expanded card spinner not resolving after detail fetch
- Smooth collapse animation when card is moved to another list

## [2.0.0] - 2025-06-15

### Added
- **Riverpod state management** — replaced StatefulWidget-based state with Riverpod providers
  - `itemsProvider` — manages items state with async loading
  - `listConfigsProvider` — manages list configurations
  - `itemCacheProvider` — cross-list item cache
  - `itemToListIndexProvider` — item-to-list mapping
  - `navigationProvider` — handles expanded/navigated item state
  - `themeModeProvider` — controls light/dark theme toggle
- **Freezed models** — immutable data models with code generation
  - `Item` — immutable item model with `formatDueDateRelative()` method
  - `ListConfig` — immutable list configuration with computed `icon` and `color` getters
  - `CardIconEntry` — represents card action button configuration
- **CardListDataSource abstraction** — `InMemoryDataSource` and `HttpDataSource` implementations
- **`CardListConfig`** — builder callbacks for custom card rendering (`collapsedBuilder`, `expandedBuilder`, `trailingBuilder`, `subtitleBuilder`)
- **On-demand detail loading** — `Item.html` is nullable; fetched on card expand
- **`Item.extra`** — `Map<String, dynamic>` for consumer-specific metadata
- **Multi-context support** — `DataContext` model for multi-tenant switching
- **Local persistence** — data persists between sessions via SharedPreferences
- **Comprehensive test suite** — ~148 unit tests covering models, data sources, providers, and widgets

### Changed
- **Due date calculation** — uses `DateTime.now()` instead of hardcoded date
- **Card icons format** — `List<CardIconEntry>` with backward-compatible JSON parsing
- **File structure** — reorganized into `models/`, `providers/`, `data_source/`, `screens/`, `utils/`

### Removed
- `lib/app.dart` — replaced by `lib/screens/home_screen.dart`
- `lib/data.dart` — replaced by data sources with sample data
- Direct state mutation — replaced by immutable models and Riverpod

### Fixed
- Hardcoded date bug in due date formatting

## [1.0.0] - 2025-06-06

### Added
- Initial release with card-based list UI
- Multiple list support (Review, Saved, Trash)
- Swipe gestures to move items between lists
- Card action buttons for quick item movement
- Related items with navigation
- Manual drag-and-drop reordering
- Sort by date (ascending/descending), title, or manual order
- List customization (icon, color, swipe actions, card buttons)
- Light/dark theme toggle
- Expandable HTML content in cards
