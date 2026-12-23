import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/pending_saves.dart';

/// Keeps the text of an open "add" form when Android kills the app in the
/// background. Saved while typing and when the app goes away, filled in when the form opens
/// again, removed when the form closes.
class FormDraft {
  FormDraft(String form, this._fields) : _key = '$keyPrefix$form' {
    PendingSaves.add(_save);
    _last = _load();
    for (final c in _fields.values) {
      c.addListener(_onEdit);
    }
  }

  Timer? _wait;

  /// A crash gives no warning: a pause in typing saves the draft too.
  void _onEdit() {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 800), () => unawaited(_save()));
  }

  static const keyPrefix = 'form_draft_';

  final String _key;
  final Map<String, TextEditingController> _fields;
  bool _closed = false;

  // One after another, so a late save cannot bring a removed draft back.
  late Future<void> _last;

  @visibleForTesting
  Future<void> get ready => _last;

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null || _closed) return;
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return;
      for (final e in _fields.entries) {
        final text = m[e.key];
        // Typed already: the new text stays.
        if (text is String && e.value.text.isEmpty) e.value.text = text;
      }
    } on FormatException {
      await p.remove(_key);
    }
  }

  Future<void> _save() {
    final text = {
      for (final e in _fields.entries)
        if (e.value.text.trim().isNotEmpty) e.key: e.value.text,
    };
    return _last = _last.then((_) async {
      if (_closed) return;
      final p = await SharedPreferences.getInstance();
      text.isEmpty
          ? await p.remove(_key)
          : await p.setString(_key, jsonEncode(text));
    });
  }

  /// The form was saved or closed by the user. Call before the controllers
  /// are disposed.
  void close() {
    if (_closed) return;
    _closed = true;
    _wait?.cancel();
    for (final c in _fields.values) {
      c.removeListener(_onEdit);
    }
    PendingSaves.remove(_save);
    _last = _last.then((_) async {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key);
    });
  }
}
