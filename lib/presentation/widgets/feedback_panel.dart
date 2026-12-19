import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/localization/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/error_log.dart';
import '../../data/services/feedback_service.dart';
import 'app_toast.dart';
import 'df_ui.dart';
import 'study_os_svg_icons.dart';

/// Settings → Contact: report a bug or send a suggestion, and the author's
/// contacts.
class FeedbackPanel extends StatefulWidget {
  const FeedbackPanel({super.key});

  @override
  State<FeedbackPanel> createState() => _FeedbackPanelState();
}

class _FeedbackPanelState extends State<FeedbackPanel> {
  final _text = TextEditingController();
  String _kind = 'bug';
  int _rating = 0;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool _sending = false;

  Future<void> _send() async {
    // A second tap while the mail app opens must not open a second draft.
    if (_sending) return;
    final text = _text.text.trim();
    if (_kind == 'rating') {
      if (_rating == 0) {
        AppToast.showError(context, tr('Оберіть оцінку', 'Choose a rating'));
        return;
      }
    } else if (text.length < 5) {
      AppToast.showError(
          context,
          tr('Опишіть проблему або ідею кількома словами',
              'Describe it in a few words'));
      return;
    }
    final uri =
        FeedbackService.mailUri(kind: _kind, text: text, rating: _rating);
    var opened = false;
    _sending = true;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {} finally {
      _sending = false;
    }
    if (!mounted) return;
    if (opened) {
      // A sent rating starts from zero again, as the text does.
      _text.clear();
      setState(() => _rating = 0);
      return;
    }
    // No mail app: copy the text, so it can go by Telegram or web mail.
    // A rating with no comment still copies the rating.
    final clipText = _kind == 'rating'
        ? '${tr('Оцінка', 'Rating')}: $_rating/${FeedbackService.maxRating}${text.isEmpty ? '' : '\n\n$text'}'
        : text;
    await Clipboard.setData(ClipboardData(text: clipText));
    if (!mounted) return;
    AppToast.show(
        context,
        tr('Поштовий застосунок не знайдено. Текст скопійовано, надішліть його на ${FeedbackService.email}',
            'No mail app found. The text is copied; send it to ${FeedbackService.email}'));
  }

  Future<void> _open(String url) async {
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      AppToast.showError(context,
          tr('Не вдалося відкрити посилання', 'Could not open the link'));
    }
  }

  /// The error lines with the app version and system, for a letter that
  /// Windows would cut (FeedbackService.windowsMaxUrl).
  Future<void> _copyDiagnostics() async {
    await Clipboard.setData(ClipboardData(
        text: 'Errors:\n${ErrorLog.asText()}\n\n---\n'
            '${FeedbackService.appVersion}\n${FeedbackService.platformLine()}'));
    if (!mounted) return;
    AppToast.showSuccess(
        context, tr('Діагностику скопійовано', 'Diagnostics copied'));
  }

  Future<void> _clearLog() async {
    await ErrorLog.clear();
    if (!mounted) return;
    setState(() {});
    AppToast.showSuccess(context, tr('Журнал очищено', 'The log is cleared'));
  }

  @override
  Widget build(BuildContext context) {
    // A bug report carries the last errors (FeedbackService.mailUri).
    final withErrors = _kind == 'bug' && ErrorLog.entries.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DfLabel(tr('Повідомити', 'Report')),
        const SizedBox(height: 8),
        DfSegmented<String>(
          value: _kind,
          onChanged: (v) => setState(() => _kind = v),
          items: [
            DfSeg('bug', tr('Помилка', 'Bug')),
            DfSeg('idea', tr('Пропозиція', 'Suggestion')),
            DfSeg('rating', tr('Оцінка', 'Rating')),
          ],
        ),
        const SizedBox(height: 10),
        if (_kind == 'rating') ...[
          RatingStars(
            value: _rating,
            onChanged: (v) => setState(() => _rating = v),
          ),
          const SizedBox(height: 10),
        ],
        TextField(
          controller: _text,
          minLines: 4,
          maxLines: 8,
          maxLength: FeedbackService.maxLength,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: AppTheme.text, fontSize: 15),
          decoration: InputDecoration(
            hintText: switch (_kind) {
              'bug' => tr('Що сталося і що ви робили перед цим?',
                  'What happened and what did you do before it?'),
              'rating' => tr('Ваші враження (необовʼязково)',
                  'Your impressions (optional)'),
              _ => tr('Що варто додати або змінити?',
                  'What should be added or changed?'),
            },
            filled: true,
            fillColor: AppTheme.surface,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
          child: Text(
            withErrors
                ? tr('Відкриється пошта з вашим текстом. До листа додаються версія застосунку, система і останні помилки: лише їхній тип і рядок коду, без вашого тексту. Якщо лист задовгий, Windows обріже кінець: тоді скопіюйте діагностику і вставте її в лист.',
                    'Your mail app opens with the text. The app version, the system and the last errors are added: only their type and code line, none of your text. Windows cuts a long letter at the end: then copy the diagnostics and paste them into the letter.')
                : tr('Відкриється пошта з вашим текстом. До листа додаються лише версія застосунку та система.',
                    'Your mail app opens with the text. Only the app version and the system are added.'),
            style:
                TextStyle(fontSize: 12.5, height: 1.4, color: AppTheme.text3),
          ),
        ),
        if (withErrors)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                DfButton(
                  small: true,
                  kind: DfButtonKind.secondary,
                  icon: Icons.copy_rounded,
                  label: tr('Скопіювати діагностику', 'Copy diagnostics'),
                  onTap: _copyDiagnostics,
                ),
                DfButton(
                  small: true,
                  kind: DfButtonKind.ghost,
                  icon: Icons.delete_outline_rounded,
                  label: tr('Очистити журнал', 'Clear the log'),
                  onTap: _clearLog,
                ),
              ],
            ),
          ),
        DfButton(
          expand: true,
          label: tr('Надіслати', 'Send'),
          svg: StudyOsSvgIcons.sendSvg,
          // Off until the text is long enough to send (the same 5 letters
          // the send check asks for).
          onTap: (_kind == 'rating'
                  ? _rating == 0
                  : _text.text.trim().length < 5)
              ? null
              : _send,
        ),
        const SizedBox(height: 22),
        DfLabel(tr('Звʼязатися з автором', 'Contact the author')),
        const SizedBox(height: 8),
        DfGroup(
          children: [
            DfRow(
              onTap: () => _open(FeedbackService.telegramUrl),
              leading: const DfIconTile(StudyOsSvgIcons.sendSvg),
              body: const DfRowText(
                title: 'Telegram',
                subtitle: '@${FeedbackService.telegram}',
              ),
              trailing: StudyOsSvgIcons.icon(StudyOsSvgIcons.externalLinkSvg,
                  color: AppTheme.text3, size: 16),
            ),
            DfRow(
              onTap: () => _open(FeedbackService.contactUri().toString()),
              leading: const DfIconTile(StudyOsSvgIcons.linkSvg),
              body: DfRowText(
                title: tr('Пошта', 'Email'),
                subtitle: FeedbackService.email,
              ),
              trailing: StudyOsSvgIcons.icon(StudyOsSvgIcons.externalLinkSvg,
                  color: AppTheme.text3, size: 16),
            ),
          ],
        ),
      ],
    );
  }
}

/// 1..10 stars. Tapping a star sets the rating.
class RatingStars extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const RatingStars({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, c) {
          final size =
              (c.maxWidth / FeedbackService.maxRating).clamp(20.0, 36.0);
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 1; i <= FeedbackService.maxRating; i++)
                Semantics(
                  button: true,
                  selected: i == value,
                  label: '$i / ${FeedbackService.maxRating}',
                  child: InkResponse(
                    onTap: () => onChanged(i),
                    radius: 24,
                    child: SizedBox(
                      width: size,
                      height: 48,
                      child: Icon(
                        i <= value
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        size: size * 0.86,
                        color: i <= value ? AppTheme.warning : AppTheme.text3,
                      ),
                    ),
                  ),
                ),
            ],
          );
        }),
        const SizedBox(height: 4),
        Text(
          value == 0
              ? tr('Оберіть від 1 до 10', 'Pick 1 to 10')
              : '$value / ${FeedbackService.maxRating}',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: AppTheme.text2),
        ),
      ],
    );
  }
}

/// The one-time question after a few days of use: a rating and an
/// optional comment, sent by email like Settings → Report.
Future<void> showRatingPrompt(BuildContext context) async {
  var rating = 0;
  final text = TextEditingController();
  final send = await showAppDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        backgroundColor: AppTheme.elev,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(tr('Як вам Fiveam?', 'How do you like Fiveam?'),
            style:
                TextStyle(color: AppTheme.text, fontWeight: FontWeight.w600)),
        // At most 420 wide: a fixed 420 was cut on a phone.
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Поставте оцінку і, якщо хочете, напишіть враження. Це питання буде лише один раз.',
                    'Rate the app and, if you like, share your impressions. You will see this only once.'),
                style:
                    TextStyle(fontSize: 13, height: 1.4, color: AppTheme.text2),
              ),
              const SizedBox(height: 14),
              RatingStars(
                  value: rating, onChanged: (v) => setState(() => rating = v)),
              const SizedBox(height: 12),
              TextField(
                controller: text,
                minLines: 2,
                maxLines: 5,
                maxLength: FeedbackService.maxLength,
                style: TextStyle(color: AppTheme.text, fontSize: 14),
                decoration: InputDecoration(
                  hintText: tr('Ваші враження (необовʼязково)',
                      'Your impressions (optional)'),
                  filled: true,
                  fillColor: AppTheme.field,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Не зараз', 'Not now'),
                style: TextStyle(color: AppTheme.text2)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryAccent),
            onPressed: rating == 0 ? null : () => Navigator.pop(ctx, true),
            child: Text(tr('Надіслати', 'Send'),
                style: TextStyle(
                    // Disabled (no rating): grey button, grey text.
                    color: rating == 0 ? AppTheme.text3 : AppTheme.accentFg,
                    fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    ),
  );
  final body = text.text;
  disposeAfterClose([text]);
  if (send != true) return;
  var opened = false;
  try {
    opened = await launchUrl(
      FeedbackService.mailUri(kind: 'rating', text: body, rating: rating),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {}
  if (opened) return;
  // No mail app: the rating must not be lost; copy it.
  await Clipboard.setData(ClipboardData(
      text: '${tr('Оцінка', 'Rating')}: $rating/${FeedbackService.maxRating}${body.trim().isEmpty ? '' : '\n\n${body.trim()}'}'));
  if (!context.mounted) return;
  AppToast.show(
      context,
      tr('Поштовий застосунок не знайдено. Текст скопійовано, надішліть його на ${FeedbackService.email}',
          'No mail app found. The text is copied; send it to ${FeedbackService.email}'));
}
