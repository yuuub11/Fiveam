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

/// Where a report went.
enum ReportTarget { file, clipboard, failed }

class ObsidianSyncService {
  static final String _sep = kIsWeb ? '/' : Platform.pathSeparator;

  // [lessons] and [tasks] are passed by Settings and tests: kept.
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
    // The one copy of the names (same language switch as before).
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
            '- [$checked] ${s.startTime}–${s.endTime} **${s.title}** (${s.category})');
      }
      buffer.writeln();
    }

    if (dailyTasks.isNotEmpty) {
      buffer.writeln(
          '## ✅ ${tr('Щоденні та тижневі задачі', 'Daily & Weekly Tasks')}');
      for (final t in dailyTasks) {
        final checked = t.isCompleted ? 'x' : ' ';
        buffer.writeln('- [$checked] **${t.title}** (${t.category})');
      }
      buffer.writeln();
    }

    buffer.writeln('## ⚡ ${tr('Щоденні Звички', 'Daily Habits')}');
    if (habits.isEmpty) {
      buffer.writeln(tr('_Звички не налаштовані._', '_No habits configured._'));
    } else {
      for (final h in habits) {
        final checked = completedHabitIds.contains(h.id) ? 'x' : ' ';
        buffer.writeln('- [$checked] ${h.title}');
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
          '  - ${s.taskGoal} (${s.durationMinutes} ${AppStrings.minutesShort})');
    }
    buffer.writeln();

    // The user writes below this heading: see _mergeJournal.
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

  /// Where the report went and the text for the user (a path for a file).
  Future<({ReportTarget target, String text})> exportReport({
    String? customVaultPath,
    required String markdownContent,
    required DateTime date,
  }) async {
    final fileName = '${LogicalDateHelper.formatKey(date)}.md';
    // The clipboard only when no file can be written: the user's own
    // clipboard is not replaced on a normal export.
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

  /// Longest encoded note text sent inside an `obsidian://` link.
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

      // Use Uri.encodeComponent (%20) instead of queryParameters (+) so Obsidian renders clean spaces
      final encoded = Uri.encodeComponent(content);
      // A long link can be cut by the system: then Obsidian takes the text
      // from the clipboard. Only then is the clipboard used; when the copy
      // fails, the caller saves the file instead of a cut note.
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
      // The "open" link does not create the note: it only opens the vault.
      // Report not done, so the caller saves the file and says so.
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

  /// Start of the journal heading, the same in both languages.
  static const _journalMark = '## 📝';

  /// Writes the report into [dir] and returns the path. A note this app did
  /// not write, or one without the journal heading, stays as it is: the
  /// report goes to "`<date> (Fiveam).md`" (then "(Fiveam 2)") next to it.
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
        } catch (_) {
          // Unreadable: treat it as the user's file.
        }
        final merged = old == null ? null : _mergeJournal(old, report);
        if (merged == null) continue;
        text = merged;
      }
      await _replaceFile(file, text);
      return file.path;
    }
  }

  /// Writes beside the note first: a stop half-way must not cut the
  /// user's journal.
  static Future<void> _replaceFile(File file, String text) async {
    final tmp = File('${file.path}.tmp');
    try {
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(file.path);
    } on FileSystemException {
      // Some shared folders do not allow a rename: write the note itself.
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {
        // A leftover .tmp file does no harm.
      }
      await file.writeAsString(text, flush: true);
    }
  }

  /// The new [report] with the journal of the note [old] (everything from
  /// its heading on). Null when [old] is not a report of this app or its
  /// journal cannot be found: such a note is not written over.
  static String? _mergeJournal(String old, String report) {
    if (!old.contains('day_start_boundary:')) return null;
    final heading = RegExp('^$_journalMark', multiLine: true);
    final from = heading.firstMatch(old)?.start;
    final to = heading.firstMatch(report)?.start;
    if (from == null || to == null) return null;
    return report.substring(0, to) + old.substring(from);
  }
}
