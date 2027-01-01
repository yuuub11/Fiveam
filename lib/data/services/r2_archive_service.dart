import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/utils/error_log.dart';

typedef R2Pull = ({
  List<Map<String, dynamic>> months,
  String? cursor,
  Object? failure,
});

class R2ArchiveService {
  static final R2ArchiveService _instance = R2ArchiveService._internal();
  factory R2ArchiveService() => _instance;
  R2ArchiveService._internal();

  static const Duration _timeout = Duration(seconds: 20);
  static const int _maxConcurrentPulls = 4;

  final http.Client _defaultClient = http.Client();
  http.Client? _httpOverride;
  String? _baseUrlOverride;

  http.Client get _client => _httpOverride ?? _defaultClient;

  @visibleForTesting
  void configureForTest({http.Client? client, String? baseUrl}) {
    _httpOverride = client;
    _baseUrlOverride = baseUrl;
  }

  String get _baseUrl {
    final raw = _baseUrlOverride ?? AppConfig.r2ArchiveUrl;
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  bool get isConfigured => _baseUrl.isNotEmpty;

  static const _overlap = Duration(seconds: 30);

  final Map<String, String> _pulled = {};

  static String _withOverlap(String cursor) =>
      DateTime.tryParse(cursor)?.toUtc().subtract(_overlap).toIso8601String() ??
      cursor;

  static R2Pull _nothing(Object? failure) =>
      (months: const [], cursor: null, failure: failure);

  Future<R2Pull> pullArchives({
    required String accessToken,
    String? sinceCursor,
  }) async {
    if (!isConfigured || accessToken.isEmpty) {
      return _nothing(null);
    }
    final client = _client;
    final since = sinceCursor ?? '';
    if (since.isEmpty) _pulled.clear();
    try {
      final uri = Uri.parse('$_baseUrl/manifest').replace(
        queryParameters: {
          if (since.isNotEmpty) 'since': _withOverlap(since),
        },
      );
      final headers = {'Authorization': 'Bearer $accessToken'};
      final manifestRes =
          await client.get(uri, headers: headers).timeout(_timeout);
      if (manifestRes.statusCode != 200) {
        _noteStatus('manifest', manifestRes.statusCode);
        return _nothing(StateError('http ${manifestRes.statusCode}'));
      }
      final manifestJson = jsonDecode(manifestRes.body);
      final objects = manifestJson is Map && manifestJson['objects'] is List
          ? manifestJson['objects'] as List
          : const [];
      if (objects.isEmpty) {
        return _nothing(null);
      }

      final entries = <({String id, String? updatedAt})>[];
      for (final entry in objects) {
        if (entry is! Map) continue;
        final id = entry['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final updatedAt = entry['updated_at']?.toString();
        final alreadyApplied = updatedAt != null &&
            updatedAt.compareTo(since) <= 0 &&
            _pulled[id] == updatedAt;
        if (alreadyApplied) continue;
        entries.add((id: id, updatedAt: updatedAt));
      }

      final months = <Map<String, dynamic>>[];
      final results = <({bool ok, Map<String, dynamic>? data})>[];
      for (var i = 0; i < entries.length; i += _maxConcurrentPulls) {
        final batch = entries.sublist(
          i,
          (i + _maxConcurrentPulls).clamp(0, entries.length),
        );
        results.addAll(await Future.wait(
            batch.map((e) => _pullMonth(client, e.id, headers))));
      }
      String? oldestFailed;
      for (var i = 0; i < entries.length; i++) {
        final data = results[i].data;
        if (data != null) months.add(data);
        final u = entries[i].updatedAt;
        if (!results[i].ok &&
            u != null &&
            (oldestFailed == null || u.compareTo(oldestFailed) < 0)) {
          oldestFailed = u;
        }
      }
      String? newest;
      for (var i = 0; i < entries.length; i++) {
        final u = entries[i].updatedAt;
        if (!results[i].ok || u == null) continue;
        _pulled[entries[i].id] = u;
        if (oldestFailed != null && u.compareTo(oldestFailed) >= 0) continue;
        if (newest == null || u.compareTo(newest) > 0) newest = u;
      }
      if (newest != null && newest.compareTo(since) <= 0) newest = null;
      return (
        months: months,
        cursor: newest,
        failure: results.every((r) => r.ok)
            ? null
            : StateError('some archive months were not read'),
      );
    } catch (e) {
      ErrorLog.note('R2 ARCHIVE: pull error', e);
      return _nothing(e);
    }
  }

  static void _noteStatus(String what, int status) =>
      ErrorLog.note('R2 ARCHIVE: $what $status', StateError('http'));

  Future<({bool ok, Map<String, dynamic>? data})> _pullMonth(
    http.Client client,
    String id,
    Map<String, String> headers,
  ) async {
    try {
      final res = await client
          .get(Uri.parse('$_baseUrl/archive/$id'), headers: headers)
          .timeout(_timeout);
      if (res.statusCode == 404) return (ok: true, data: null);
      if (res.statusCode != 200) {
        _noteStatus('month', res.statusCode);
        return (ok: false, data: null);
      }
      Object? decoded;
      try {
        decoded = jsonDecode(res.body);
      } on FormatException catch (e) {
        ErrorLog.note('R2 ARCHIVE: unreadable month', e);
      }
      return (ok: true, data: decoded is Map<String, dynamic> ? decoded : null);
    } catch (e) {
      ErrorLog.note('R2 ARCHIVE: month', e);
      return (ok: false, data: null);
    }
  }

  Future<bool> uploadMonth({
    required String accessToken,
    required String kind,
    required String month,
    required List<Map<String, dynamic>> items,
  }) async {
    if (!isConfigured || accessToken.isEmpty || items.isEmpty) return false;
    try {
      final res = await _client
          .put(
            Uri.parse('$_baseUrl/archive/${kind}_$month'),
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json; charset=utf-8',
            },
            body: jsonEncode({'kind': kind, 'month': month, 'items': items}),
          )
          .timeout(_timeout);
      if (res.statusCode != 200) _noteStatus('upload', res.statusCode);
      return res.statusCode == 200;
    } catch (e) {
      ErrorLog.note('R2 ARCHIVE: upload error', e);
      return false;
    }
  }

  static const maxDeleteIds = 500;

  Future<bool> removeItems({
    required String accessToken,
    required String kind,
    required List<String> ids,
  }) async {
    if (!isConfigured || accessToken.isEmpty) return false;
    return _delete('items', accessToken, {'kind': kind, 'ids': ids});
  }

  Future<bool> deleteAll({required String accessToken}) async {
    if (!isConfigured) return true;
    if (accessToken.isEmpty) return false;
    return _delete('account', accessToken, null);
  }

  static void _noteCorruptMonths(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return;
    }
    if (decoded case {'corrupt': final num corrupt} when corrupt > 0) {
      ErrorLog.note('R2 ARCHIVE: delete skipped $corrupt unreadable months',
          StateError('corrupt'));
    }
  }

  Future<bool> _delete(String path, String accessToken, Object? body) async {
    try {
      final res = await _client
          .delete(
            Uri.parse('$_baseUrl/$path'),
            headers: {
              'Authorization': 'Bearer $accessToken',
              if (body != null)
                'Content-Type': 'application/json; charset=utf-8',
            },
            body: body == null ? null : jsonEncode(body),
          )
          .timeout(_timeout);
      if (res.statusCode == 200) _noteCorruptMonths(res.body);
      return res.statusCode == 200;
    } catch (e) {
      ErrorLog.note('R2 ARCHIVE: delete', e);
      return false;
    }
  }
}
