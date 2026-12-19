import 'package:daily_tracker_app/core/theme/app_theme.dart';
import 'package:daily_tracker_app/presentation/widgets/df_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UI rules tokens', () {
    test('nested corners: inner radius is the outer minus the gap', () {
      expect(AppTheme.rCtlInner, AppTheme.rCtl - AppTheme.ctlInset);
      expect(AppTheme.rInner(16, 8), 8);
      // Never a sharp corner from a big gap.
      expect(AppTheme.rInner(12, 20), 2);
    });

    test('borders are the text colour with alpha, not a solid colour', () {
      final a = AppTheme.line.a;
      expect(a, lessThan(1));
      expect(
          a,
          closeTo(
              AppTheme.isDark
                  ? AppTheme.lineAlphaDark
                  : AppTheme.lineAlphaLight,
              0.01));
      expect(AppTheme.lineStrong.a, greaterThan(a));
    });
  });

  group('DfIconSwap', () {
    testWidgets('blurs through a swap and ends sharp', (tester) async {
      Widget app(String svgKey) => MaterialApp(
            home: Center(
              child: DfIconSwap(
                swapKey: svgKey,
                child: Text(svgKey, textDirection: TextDirection.ltr),
              ),
            ),
          );
      await tester.pumpWidget(app('a'));
      await tester.pumpWidget(app('b'));
      await tester.pump(const Duration(milliseconds: 40));
      // Mid-swap: both icons, the filters on.
      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      expect(
          tester
              .widgetList<ImageFiltered>(find.byType(ImageFiltered))
              .any((f) => f.enabled),
          isTrue);
      await tester.pumpAndSettle();
      expect(find.text('a'), findsNothing);
      expect(
          tester
              .widgetList<ImageFiltered>(find.byType(ImageFiltered))
              .every((f) => !f.enabled),
          isTrue);
    });

    testWidgets('reduced motion: the icon changes at once', (tester) async {
      Widget app(String k) => MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: DfIconSwap(swapKey: k, child: Text(k)),
            ),
          );
      await tester.pumpWidget(app('a'));
      await tester.pumpWidget(app('b'));
      expect(find.text('a'), findsNothing);
      expect(find.text('b'), findsOneWidget);
      expect(find.byType(ImageFiltered), findsNothing);
    });
  });

  testWidgets('DfWheelScroll fades only the edge with more items past it',
      (tester) async {
    late ScrollController controller;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 200,
          height: 40,
          child: DfWheelScroll(builder: (_, c) {
            controller = c;
            return ListView(
              controller: c,
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < 20; i++)
                  SizedBox(width: 50, child: Text('$i')),
              ],
            );
          }),
        ),
      ),
    ));
    await tester.pump();
    // The mask is always in the tree, so scrolling keeps the list state.
    expect(find.byType(ShaderMask), findsOneWidget);
    controller.jumpTo(100);
    await tester.pump();
    expect(controller.offset, 100);
    expect(find.byType(ShaderMask), findsOneWidget);
  });
}
