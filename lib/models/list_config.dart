// ignore_for_file: invalid_annotation_target
import 'dart:convert';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import '../utils/constants.dart';

part 'list_config.freezed.dart';
part 'list_config.g.dart';

@freezed
class ListConfig with _$ListConfig {
  const factory ListConfig({
    required String uuid,
    required String name,
    required Map<String, String> swipeActions,
    required Map<String, String> buttons,
    @Default('Due Date') String dueDateLabel,
    @JsonKey(name: 'sort_mode') @Default('manual') String sortMode,
    @Default('list') String iconName,
    @Default(0xFF2196F3) int colorValue,
    @CardIconListConverter() @Default([]) List<CardIconEntry> cardIcons,
    @JsonKey(name: 'stage_order', includeToJson: false) int? stageOrder,
    @Default(false) bool isHidden,
    @Default(false) bool isDefaultInbox,
  }) = _ListConfig;

  const ListConfig._();

  factory ListConfig.fromJson(Map<String, dynamic> json) =>
      _$ListConfigFromJson(json);

  /// The JSON keys, as [toJson] has them, whose values differ from [other]'s.
  /// [stageOrder] is never among them, since the JSON leaves it out.
  Set<String> fieldsChangedFrom(ListConfig other) {
    final before = other.toJson();
    // The order of the keys of a map, such as the swipe actions, says nothing.
    bool isSame(Object? a, Object? b) =>
        a is Map && b is Map ? mapEquals(a, b) : jsonEncode(a) == jsonEncode(b);
    return {
      for (final MapEntry(:key, :value) in toJson().entries)
        if (!isSame(value, before[key])) key,
    };
  }

  /// This list with the values that [other] has for [fields], which are JSON
  /// keys as [toJson] has them.
  ListConfig withFieldsOf(ListConfig other, Set<String> fields) {
    final changed = other.toJson()
      ..removeWhere((key, _) => !fields.contains(key));
    // The JSON leaves the stage order out.
    return ListConfig.fromJson({...toJson(), ...changed})
        .copyWith(stageOrder: stageOrder);
  }

  /// This list without the swipe actions, buttons and card icons that point at
  /// a list that is not in [listIds]. The same object where there are none.
  ListConfig pointingOnlyAt(Set<String> listIds) {
    bool isThere(String listId) => listIds.contains(listId);
    if (swipeActions.values.every(isThere) &&
        buttons.values.every(isThere) &&
        cardIcons.every((icon) => isThere(icon.targetListId))) {
      return this;
    }
    return copyWith(
      swipeActions: {
        for (final MapEntry(:key, :value) in swipeActions.entries)
          if (isThere(value)) key: value,
      },
      buttons: {
        for (final MapEntry(:key, :value) in buttons.entries)
          if (isThere(value)) key: value,
      },
      cardIcons: [
        for (final icon in cardIcons)
          if (isThere(icon.targetListId)) icon,
      ],
    );
  }

  /// Get the IconData for this list's icon
  IconData get icon => iconMapForLists[iconName] ?? Icons.list;

  /// Whether moving an item here deletes it for good. The person is asked
  /// first, and told so afterwards.
  bool get isPermanentDelete => isHidden && uuid.endsWith('-deleted');

  /// Get the Color for this list
  Color get color => Color(colorValue);
}

@freezed
class CardIconEntry with _$CardIconEntry {
  const factory CardIconEntry({
    required String iconName,
    required String targetListId,
    String? tooltip,
  }) = _CardIconEntry;

  factory CardIconEntry.fromJson(Map<String, dynamic> json) =>
      _$CardIconEntryFromJson(json);
}

/// Custom converter for cardIcons field to handle legacy array format
class CardIconListConverter
    implements JsonConverter<List<CardIconEntry>, List<dynamic>> {
  const CardIconListConverter();

  @override
  List<CardIconEntry> fromJson(List<dynamic> json) {
    return json.map((item) {
      if (item is List) {
        // Legacy format: ["check_circle", "uuid"]
        return CardIconEntry(
          iconName: item[0] as String,
          targetListId: item[1] as String,
        );
      } else {
        // New format: {"iconName": "check_circle", "targetListId": "uuid"}
        return CardIconEntry.fromJson(item as Map<String, dynamic>);
      }
    }).toList();
  }

  @override
  List<dynamic> toJson(List<CardIconEntry> object) {
    return object.map((e) => e.toJson()).toList();
  }
}
