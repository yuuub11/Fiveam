import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/presentation/widgets/app_toast.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:daily_tracker_app/presentation/widgets/feedback_panel.dart';
import 'package:daily_tracker_app/presentation/widgets/personalization_panel.dart';
import 'package:daily_tracker_app/presentation/widgets/study_os_svg_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PrefFold builder is lazy when collapsed and builds when open',
      (tester) async {
    var buildCount = 0;
    Widget wrap(bool open) => MaterialApp(
          home: Scaffold(
            body: PrefFold(
              title: 'Section',
              open: open,
              onToggle: () {},
              builder: (_) {
                buildCount++;
                return const Text('Body');
              },
            ),
          ),
        );

    await tester.pumpWidget(wrap(false));
    expect(buildCount, 0);
    expect(find.text('Body'), findsNothing);

    await tester.pumpWidget(wrap(true));
    await tester.pumpAndSettle();
    expect(buildCount, greaterThanOrEqualTo(1));
    expect(find.text('Body'), findsOneWidget);
  });

  testWidgets('DfWave uses CustomPaint in both self-pulsing and level modes',
      (tester) async {
    final level = ValueNotifier<double>(0.0);
    addTearDown(level.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: DfWave(level: level, bars: 12)),
    ));
    expect(find.byType(CustomPaint), findsWidgets);

    level.value = 0.7;
    await tester.pump(const Duration(milliseconds: 120));

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: DfWave(bars: 8)),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('DfReplayScope replays DfCountUp and DfPage via DfReplayListener',
      (tester) async {
    final replay = ValueNotifier<int>(0);
    addTearDown(replay.dispose);
    final scrollCtrl = ScrollController();
    addTearDown(scrollCtrl.dispose);

    await tester.pumpWidget(MaterialApp(
      home: DfReplayScope(
        notifier: replay,
        child: Scaffold(
          body: DfPage(
            controller: scrollCtrl,
            children: [
              const DfCountUp(value: 42, style: TextStyle(fontSize: 16)),
              SizedBox(height: 1500, child: Container()),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    scrollCtrl.jumpTo(200);
    expect(scrollCtrl.offset, 200);

    replay.value++;
    await tester.pump();
    expect(scrollCtrl.offset, 0);
    await tester.pumpAndSettle();
    expect(find.text('42'), findsOneWidget);
  });

  testWidgets('RatingStars provides 48dp hit target height and updates value',
      (tester) async {
    var picked = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: RatingStars(
            value: picked,
            onChanged: (v) => picked = v,
          ),
        ),
      ),
    ));

    final star = find.byIcon(Icons.star_outline_rounded).first;
    expect(tester.getSize(find.ancestor(of: star, matching: find.byType(SizedBox)).first).height, 48);

    await tester.tap(star);
    expect(picked, 1);
  });

  testWidgets('StudyOsSvgIcons.icon caches SvgStringLoader per SVG string',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            StudyOsSvgIcons.icon(StudyOsSvgIcons.checkSvg, size: 16),
            StudyOsSvgIcons.icon(StudyOsSvgIcons.checkSvg, size: 20),
          ],
        ),
      ),
    ));

    final svgs = tester.widgetList<SvgPicture>(find.byType(SvgPicture)).toList();
    expect(svgs.length, 2);
    expect(identical(svgs[0].bytesLoader, svgs[1].bytesLoader), isTrue);
  });

  testWidgets('DfColorPickerSheet hue slider Stack does not clip thumb',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DfColorPickerSheet(
            initial: Colors.red,
            onPicked: (_) {},
          ),
        ),
      ),
    ));

    final unclippedStacks = tester
        .widgetList<Stack>(find.byType(Stack))
        .where((s) => s.clipBehavior == Clip.none)
        .toList();
    expect(unclippedStacks, isNotEmpty);
  });

  testWidgets('AppToast.showError uses danger icon color in SnackBar fallback',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      scaffoldMessengerKey: AppToast.rootScaffoldMessengerKey,
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => AppToast.show(
              ctx,
              'Error',
              svg: StudyOsSvgIcons.alertCircleSvg,
              backgroundColor: AppTheme.danger,
              action: SnackBarAction(label: 'Retry', onPressed: () {}),
            ),
            child: const Text('Trigger'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect(
      svg.colorFilter,
      ColorFilter.mode(AppTheme.danger, BlendMode.srcIn),
    );

    // Let the guaranteed dismissal timer complete.
    await tester.pump(const Duration(seconds: 3));
  });
}
