import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/localization/app_strings.dart';
import '../../domain/models/planner_entities.dart';
import 'tasks_storage_service.dart' show ScheduleSlotItem;
import '../../core/localization/date_names.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/logical_date_helper.dart';
import 'habits_storage_service.dart' show StoredHabit;
import '../../core/utils/error_log.dart';

enum ReportTarget { file, clipboard, failed }

class ObsidianSyncService {
  static final String _sep = kIsWeb ? '/' : Platform.pathSeparator;
  static final RegExp _lineBreaks = RegExp(r'[\r\n]+');
  static final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _windowsAbsPath = RegExp(r'^[A-Za-z]:[\\/]');

  static String _oneLine(String text) =>
      text.replaceAll(_lineBreaks, ' ').trim();

  @visibleForTesting
  static bool isSafeVaultPath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty || _controlChars.hasMatch(trimmed)) return false;
    final segments = trimmed.split(RegExp(r'[\\/]'));
    if (segments.any((s) => s == '..')) return false;
    final isAbs = _windowsAbsPath.hasMatch(trimmed) ||
        trimmed.startsWith(r'\\') ||
        trimmed.startsWith('/');
    return isAbs;
  }

  String generateDailyReportMarkdown({
    required DateTime date,
    required int dayStartHour,
    List<KpiLesson> lessons = const [],
    List<SubjectTask> tasks = const [],
    required List<StoredHabit> habits,
    required List<HabitLog> habitLogs,
    required List<DeepWorkSession> deepWorkSessions,
    List<ScheduleSlotItem> dailySlots = const [],
    List<TaskItem> dailyTasks = const [],
  }) {
    final dateFormat = LogicalDateHelper.formatKey(date);
    final weekdayName = DateNames.weekdayLong(date.weekday);
    final displayDate = tr(
        '${pad2(date.day)}.${pad2(date.month)}.${date.year} ($weekdayName)',
        '$weekdayName, ${DateNames.enMonths[date.month - 1]} ${date.day}, ${date.year}');
    final completedHabitIds = habitLogs.map((l) => l.habitId).toSet();

    final buffer = StringBuffer()
      ..writeln('---')
      ..writeln('date: $dateFormat')
      ..writeln('tags: [daily-tracker, kpi, study]')
      ..writeln(
          'day_start_boundary: "${hhmm(dayStartHour, LogicalDateHelper.dayStartMinute)}"')
      ..writeln('generated_at: "${DateTime.now().toIso8601String()}"')
      ..writeln('---')
      ..writeln()
      ..writeln(
          '# 📅 ${tr('Щоденний звіт за', 'Daily Report for')} $displayDate')
      ..writeln();

    if (dailySlots.isNotEmpty) {
      buffer.writeln('## 🗓 ${tr('Розклад дня', 'Daily Schedule')}');
      for (final s in dailySlots) {
        final checked = s.isDone ? 'x' : ' ';
        buffer.writeln(
            '- [$checked] ${s.startTime}–${s.endTime} **${_oneLine(s.title)}** (${_oneLine(s.category)})');
      }
      buffer.writeln();
    }

    if (lessons.isNotEmpty) {
      buffer.writeln('## 🎓 ${tr('Пари КПІ', 'KPI Classes')}');
      for (final l in lessons) {
        final start = l.time.length >= 5 ? l.time.substring(0, 5) : l.time;
        final end =
            l.endTime.length >= 5 ? l.endTime.substring(0, 5) : l.endTime;
        final timeSpan = end.isNotEmpty ? '$start–$end' : start;
        final type = _oneLine(l.type);
        final name = _oneLine(l.name);
        final room = _oneLine(l.location ?? '');
        final details = [
          if (type.isNotEmpty) type,
          if (room.isNotEmpty) room,
        ].join(', ');
        buffer.writeln(details.isEmpty
            ? '- $timeSpan **$name**'
            : '- $timeSpan **$name** ($details)');
      }
      buffer.writeln();
    }

    final activeSubjectTasks =
        tasks.where((t) => t.status != SubjectTaskStatus.completed).toList();
    if (activeSubjectTasks.isNotEmpty) {
      buffer.writeln(
          '## 📚 ${tr('Завдання з предметів', 'Subject Assignments')}');
      for (final t in activeSubjectTasks) {
        final due = LogicalDateHelper.formatKey(t.dueDate);
        buffer.writeln(
            '- [ ] **${_oneLine(t.title)}** (${_oneLine(t.subjectName)} · $due)');
      }
      buffer.writeln();
    }

    if (dailyTasks.isNotEmpty) {
      buffer.writeln(
          '## ✅ ${tr('Щоденні та тижневі задачі', 'Daily & Weekly Tasks')}');
      for (final t in dailyTasks) {
        final checked = t.isCompleted ? 'x' : ' ';
        buffer.writeln(
            '- [$checked] **${_oneLine(t.title)}** (${_oneLine(t.category)})');
      }
      buffer.writeln();
    }

    buffer.writeln('## ⚡ ${tr('Щоденні Звички', 'Daily Habits')}');
    if (habits.isEmpty) {
      buffer.writeln(tr('_Звички не налаштовані._', '_No habits configured._'));
    } else {
      for (final h in habits) {
        final checked = completedHabitIds.contains(h.id) ? 'x' : ' ';
        buffer.writeln('- [$checked] ${_oneLine(h.title)}');
      }
    }
    buffer.writeln();

    buffer.writeln(
        '## ⏱ ${tr('Deep Work Фокус-сесії', 'Deep Work Focus Sessions')}');
    final completedSessions = deepWorkSessions.where((s) {
      if (!s.isCompleted) return false;
      final ts = s.endedAt ?? s.startedAt;
      return LogicalDateHelper.formatKey(
              LogicalDateHelper.getLogicalDate(ts)) ==
          dateFormat;
    }).toList();
    final totalFocusMinutes =
        completedSessions.fold<int>(0, (sum, s) => sum + s.durationMinutes);
    buffer.writeln(
        '- **${tr('Успішних сесій', 'Completed sessions')}**: ${completedSessions.length}');
    buffer.writeln(
        '- **${tr('Сумарний час у фокусі', 'Total focus time')}**: $totalFocusMinutes ${AppStrings.minutesShort}');
    for (final s in completedSessions) {
      buffer.writeln(
          '  - ${_oneLine(s.taskGoal)} (${s.durationMinutes} ${AppStrings.minutesShort})');
    }
    buffer.writeln();

    buffer.writeln('$_journalMark ${tr('Щоденний журнал', 'Daily Journal')}');
    buffer.writeln(
        '### ${tr('Головні досягнення дня:', 'Key Wins & Highlights:')}');
    buffer.writeln('- ');
    buffer.writeln();
    buffer.writeln(
        '### ${tr('Що можна було зробити краще:', 'What Could Be Improved:')}');
    buffer.writeln('- ');
    buffer.writeln();
    buffer.writeln('### ${tr('Думки та ідеї:', 'Thoughts & Notes:')}');
    buffer.writeln('- ');
    buffer.writeln();

    return buffer.toString();
  }

  Future<({ReportTarget target, String text})> exportReport({
    String? customVaultPath,
    required String markdownContent,
    required DateTime date,
  }) async {
    final fileName = '${LogicalDateHelper.formatKey(date)}.md';
    if (kIsWeb) {
      if (await _copy(markdownContent)) {
        return (
          target: ReportTarget.clipboard,
          text: tr(
            'Скопійовано в буфер обміну: вставте в Obsidian ($fileName)',
            'Copied to clipboard: paste into Obsidian ($fileName)',
          ),
        );
      }
      return (
        target: ReportTarget.failed,
        text: tr('Не вдалося скопіювати звіт', 'Could not copy the report'),
      );
    }

    if (customVaultPath != null &&
        customVaultPath.trim().isNotEmpty &&
        !isSafeVaultPath(customVaultPath)) {
      return (
        target: ReportTarget.failed,
        text: tr('Некоректний шлях до сховища', 'Invalid vault path'),
      );
    }

    try {
      Directory targetDir;
      if (customVaultPath != null && customVaultPath.trim().isNotEmpty) {
        targetDir = Directory(customVaultPath.trim());
      } else {
        final docDir = await getApplicationDocumentsDirectory();
        targetDir = Directory('${docDir.path}${_sep}Obsidian_Daily_Tracker');
      }
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      return (
        target: ReportTarget.file,
        text: await _writeReport(targetDir, fileName, markdownContent),
      );
    } catch (e) {
      ErrorLog.note('OBSIDIAN EXPORT FALLBACK', e);
      try {
        final docDir = await getApplicationDocumentsDirectory();
        final fallbackDir = Directory('${docDir.path}${_sep}DailyTracker_Notes');
        if (!await fallbackDir.exists()) {
          await fallbackDir.create(recursive: true);
        }
        return (
          target: ReportTarget.file,
          text: await _writeReport(fallbackDir, fileName, markdownContent),
        );
      } catch (_) {
        if (await _copy(markdownContent)) {
          return (
            target: ReportTarget.clipboard,
            text: tr(
              'Скопійовано в буфер обміну (шлях недоступний)',
              'Copied to clipboard (vault path unavailable)',
            ),
          );
        }
        return (
          target: ReportTarget.failed,
          text: tr('Не вдалося зберегти звіт', 'Could not save the report'),
        );
      }
    }
  }

  static const int maxUriContentLength = 6000;

  Future<bool> launchInObsidianApp({
    String? vaultNameOrPath,
    required DateTime date,
    required String content,
  }) async {
    try {
      final noteName = LogicalDateHelper.formatKey(date);
      String vaultParam = '';
      if (vaultNameOrPath != null && vaultNameOrPath.trim().isNotEmpty) {
        final trimmed = vaultNameOrPath.trim();
        if (trimmed.contains('/') || trimmed.contains('\\')) {
          final parts = trimmed
              .split(RegExp(r'[\\/]'))
              .where((p) => p.isNotEmpty)
              .toList();
          if (parts.isNotEmpty) vaultParam = parts.last;
        } else {
          vaultParam = trimmed;
        }
      }

      final encoded = Uri.encodeComponent(content);
      final long = encoded.length > maxUriContentLength;
      if (long && !await _copy(content)) return false;
      final queryParts = <String>[
        if (vaultParam.isNotEmpty) 'vault=${Uri.encodeComponent(vaultParam)}',
        'file=${Uri.encodeComponent(noteName)}',
        if (long)
          'clipboard'
        else
          'content=$encoded',
      ];
      final uri = Uri.parse('obsidian://new?${queryParts.join('&')}');

      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return true;
      }

      final fallbackQuery = <String>[
        if (vaultParam.isNotEmpty) 'vault=${Uri.encodeComponent(vaultParam)}',
        'file=${Uri.encodeComponent(noteName)}',
      ];
      final fallbackUri =
          Uri.parse('obsidian://open?${fallbackQuery.join('&')}');
      await launchUrl(fallbackUri, mode: LaunchMode.externalApplication);
      return false;
    } catch (e) {
      ErrorLog.note('OBSIDIAN DEEP LINK', e);
      return false;
    }
  }

  static Future<bool> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } catch (_) {
      return false;
    }
  }

  static const _journalMark = '## 📝';

  static Future<String> _writeReport(
      Directory dir, String fileName, String report) async {
    final base = fileName.endsWith('.md')
        ? fileName.substring(0, fileName.length - 3)
        : fileName;
    for (var i = 0;; i++) {
      final suffix = switch (i) { 0 => '', 1 => ' (Fiveam)', _ => ' (Fiveam $i)' };
      final file = File('${dir.path}$_sep$base$suffix.md');
      var text = report;
      if (await file.exists()) {
        String? old;
        try {
          old = await file.readAsString();
        } catch (e, st) {
          ErrorLog.note('OBSIDIAN FILE', e, st);
        }
        final merged = old == null ? null : _mergeJournal(old, report);
        if (merged == null) continue;
        text = merged;
      }
      await _replaceFile(file, text);
      return file.path;
    }
  }

  static Future<void> _replaceFile(File file, String text) async {
    final tmp = File('${file.path}.tmp');
    try {
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(file.path);
    } on FileSystemException {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (e, st) {
        ErrorLog.note('OBSIDIAN FILE', e, st);
      }
      await file.writeAsString(text, flush: true);
    }
  }

  @visibleForTesting
  static String? mergeJournal(String old, String report) =>
      _mergeJournal(old, report);

  static String? _mergeJournal(String old, String report) {
    if (!old.contains('day_start_boundary:')) return null;
    final heading = RegExp('^$_journalMark', multiLine: true);
    final oldMatches = heading.allMatches(old).toList();
    final reportMatches = heading.allMatches(report).toList();
    if (oldMatches.isEmpty || reportMatches.isEmpty) return null;
    final from = oldMatches.last.start;
    final to = reportMatches.last.start;
    return report.substring(0, to) + old.substring(from);
  }
}
