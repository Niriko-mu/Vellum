import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/reader/reader_page.dart';
import 'package:vellum/reader/reader_page_overlay.dart';
import 'package:vellum/reader/reader_paragraph.dart';
import 'package:vellum/services/book_importer.dart';
import 'package:vellum/services/library_models.dart';

/// A page turn that starts as a finger drag, asserted end to end.
///
/// The turn had three separate ways to go wrong and none of them showed up in
/// the pure-geometry tests: the page sliding away was never painted (only the
/// destination was), a drag ignored the chosen turn style, and the settle used
/// a different motion from a tap. These drive the real reader surface so all
/// three are covered.
void main() {
  ImportedBook book() => ImportedBook(
    title: '拖拽翻页',
    format: BookFormat.txt,
    paragraphs: [
      for (var i = 0; i < 40; i++) '第${i + 1}段。${'这一段用于验证拖拽翻页的动画内容是否完整。' * 5}',
    ],
  );

  Future<ReaderPageState> pumpReader(WidgetTester tester, String turn) async {
    await tester.pumpWidget(
      CupertinoApp(
        home: ReaderPage(
          book: book(),
          initialState: ReadingState(mode: 'page', pageTurn: turn),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<ReaderPageState>(find.byType(ReaderPage));
  }

  /// Presses at the right of the page and walks left by [fraction] of its
  /// width, in steps, so the turn sees real move events.
  Future<TestGesture> dragLeft(WidgetTester tester, double fraction) async {
    final box = tester.getRect(find.byType(ReaderPage));
    final gesture = await tester.startGesture(
      Offset(box.width * .85, box.height * .5),
    );
    await tester.pump();
    const steps = 8;
    for (var step = 0; step < steps; step++) {
      await gesture.moveBy(Offset(-box.width * fraction / steps, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    return gesture;
  }

  testWidgets('覆盖：正在翻走的那一页由翻页层完整绘制', (tester) async {
    final state = await pumpReader(tester, 'cover');
    expect(state.currentPage, 0);
    final outgoing = state.pages[0].map((fragment) => fragment.text).toSet();

    final gesture = await dragLeft(tester, .45);
    final overlay = find.byType(ReaderCoverTurnOverlay);
    expect(
      overlay,
      findsOneWidget,
      reason: 'the drag must mount the turn layer',
    );

    final painted = find
        .descendant(of: overlay, matching: find.byType(ReaderParagraph))
        .evaluate()
        .map((element) => (element.widget as ReaderParagraph).paragraph)
        .toSet();
    expect(
      painted.intersection(outgoing),
      isNotEmpty,
      reason:
          'the page under the finger has to be painted; drawing only the '
          'destination left a forward turn with an empty sheet, and 仿真 '
          'peeling a blank curl',
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(ReaderCoverTurnOverlay), findsNothing);
    expect(state.currentPage, 1);
  });

  testWidgets('平移：拖拽用平移样式，松手后落到下一页', (tester) async {
    final state = await pumpReader(tester, 'slide');

    final gesture = await dragLeft(tester, .5);
    final overlay = find.byType(ReaderCoverTurnOverlay);
    expect(overlay, findsOneWidget);
    expect(
      tester.widget<ReaderCoverTurnOverlay>(overlay).slide,
      isTrue,
      reason: 'the drag must look like the turn style the reader picked',
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(ReaderCoverTurnOverlay), findsNothing);
    expect(state.currentPage, 1);
  });

  testWidgets('无动画：拖拽期间不播动画，松手直接落页', (tester) async {
    final state = await pumpReader(tester, 'none');

    final gesture = await dragLeft(tester, .5);
    expect(
      find.byType(ReaderCoverTurnOverlay),
      findsNothing,
      reason: '无动画 must not paint a cover turn under the finger',
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(state.currentPage, 1);
  });

  testWidgets('短距离缓慢松手回到原页', (tester) async {
    final state = await pumpReader(tester, 'cover');

    final gesture = await dragLeft(tester, .15);
    expect(find.byType(ReaderCoverTurnOverlay), findsOneWidget);
    // The finger parks before lifting. Velocity is sampled from wall-clock
    // time, which a widget test does not advance, so rewind the sample the
    // same way 200 ms of stillness would.
    state.dragLastMicros -= 200000;
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.byType(ReaderCoverTurnOverlay), findsNothing);
    expect(state.currentPage, 0);
  });

  testWidgets('首尾页：没有上一页时纸面让位并回弹', (tester) async {
    final state = await pumpReader(tester, 'cover');
    expect(state.currentPage, 0);

    final box = tester.getRect(find.byType(ReaderPage));
    final gesture = await tester.startGesture(
      Offset(box.width * .3, box.height * .5),
    );
    await tester.pump();
    for (var step = 0; step < 6; step++) {
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      state.edgeAnim.value,
      greaterThan(0),
      reason: 'dragging back from the first page must bend the paper',
    );
    expect(state.currentPage, 0);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(state.edgeAnim.value, 0, reason: 'the edge must spring back');
  });
}
