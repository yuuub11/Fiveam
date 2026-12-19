import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-made categories, shared by plan items and tasks. Empty at first.
class ItemCategories {
  /// Local storage keys. Cloud sync reads them from here.
  static const key = 'item_categories_v1';
  static const oldKey = 'plan_item_types_v1';

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(key);
    if (list != null) return list;
    // One-time move from the older plan-only list.
    final old = prefs.getStringList(oldKey) ?? const <String>[];
    await prefs.setStringList(key, old);
    return [...old];
  }

  /// Bumped on every local change, so cloud sync sends the new list.
  static final ValueNotifier<int> changed = ValueNotifier(0);

  static Future<void> save(List<String> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(key, list);
    changed.value++;
  }

  static const iconsKey = 'item_category_icons_v1';
  static const _presetCleanupKey = 'item_categories_preset_cleanup_v1';

  /// Categories that habit presets used to add by themselves.
  static const presetLeftovers = {
    'Навчання',
    'Study',
    'Здоровʼя',
    "Здоров'я",
    'Health',
    'Програмування',
    'Coding',
    'Ранок',
    'Morning',
    'Вечір',
    'Evening',
    'Ментальне здоровʼя',
    'Mind',
    'Саморозвиток',
    'Growth',
  };

  /// Once: removes categories that presets added. One in [inUse] stays.
  /// Returns true when something was removed.
  static Future<bool> removePresetLeftovers({
    Set<String> inUse = const {},
    Set<String> Function()? inUseBuilder,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_presetCleanupKey) ?? false) return false;
    final used = inUseBuilder != null ? inUseBuilder() : inUse;
    final list = await load();
    final kept = list
        .where((c) => !presetLeftovers.contains(c) || used.contains(c))
        .toList();
    final removed = kept.length != list.length;
    if (removed) await save(kept);
    // Marked done only after the save: a failed save tries again next start.
    await prefs.setBool(_presetCleanupKey, true);
    return removed;
  }

  /// Emoji per category (Settings → Personalization). Loaded at app start.
  static final Map<String, String> icons = {};

  static Future<void> loadIcons() async {
    final prefs = await SharedPreferences.getInstance();
    icons.clear();
    try {
      final raw = prefs.getString(iconsKey);
      if (raw != null) {
        final m = jsonDecode(raw);
        if (m is Map) {
          for (final e in m.entries) {
            if (e.value is String && (e.value as String).isNotEmpty) {
              icons[e.key.toString()] = e.value as String;
            }
          }
        }
      }
    } catch (_) {}
  }

  /// [emoji] null or empty removes the icon.
  static Future<void> setIcon(String category, String? emoji) async {
    if (emoji == null || emoji.isEmpty) {
      icons.remove(category);
    } else {
      icons[category] = emoji;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(iconsKey, jsonEncode(icons));
    changed.value++;
  }

  /// "🏃 Sport" when the category has an emoji, else the name.
  static String label(String category) {
    final e = icons[category];
    return e == null ? category : '$e $category';
  }
}
