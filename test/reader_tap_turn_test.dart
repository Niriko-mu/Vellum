import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/reader/reader_page.dart';
import 'package:vellum/reader/reader_page_overlay.dart';
import 'package:vellum/services/book_importer.dart';
import 'package:vellum/services/library_models.dart';

/// 覆盖模式下连续点击翻页。
///
/// 第二次点击曾经完全没有动画：翻页控制器在上一次结束时停在 1，下一次
/// animateTo(1) 就是「原地不动」，页面一帧就换掉了 —— 读者看到的是一次抽动。
void main() {
  ImportedBook book() => ImportedBook(
    title: '连续翻页',
    format: BookFormat.txt,
    paragraphs: [
      for (var i = 0; i < 40; i++)
        '第${i + 1}段。${'这一段用于验证连续点击翻页的动画是否完整。' * 5}',
    ],
  );

  Future<ReaderPageState> pumpReader(WidgetTester tester) async {
    await tester.pumpWidget(
      CupertinoApp(
        home: ReaderPage(
          book: book(),
          initialState: const ReadingState(mode: 'page', pageTurn: 'cover'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<ReaderPageState>(find.byType(ReaderPage));
  }

  Future<void> tapNext(WidgetTester tester) async {
    final box = tester.getRect(find.byType(ReaderPage));
    await tester.tapAt(Offset(box.width * .9, box.height * .5));
  }

  testWidgets('第二次点击翻页同样有完整动画', (tester) async {
    final state = await pumpReader(tester);
    expect(state.currentPage, 0);

    // 第一次
    await tapNext(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      state.coverAnim.value,
      inExclusiveRange(0, 1),
      reason: '第一次翻页应当正处在动画中',
    );
    await tester.pumpAndSettle();
    expect(state.currentPage, 1);
    expect(state.coverAnim.value, 1, reason: '上一次结束时控制器停在 1');

    // 第二次
    await tapNext(tester);
    await tester.pump();
    expect(find.byType(ReaderCoverTurnOverlay), findsOneWidget);
    expect(
      state.coverAnim.value,
      0,
      reason: '新一次翻页必须从 0 起跑；从 1 起跑等于没有动画',
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      state.coverAnim.value,
      inExclusiveRange(0, 1),
      reason: '第二次翻页也要真的动起来，而不是一帧换页',
    );
    // 两次翻页的时长应当一致：240ms 的动画在 200ms 时还没走完。
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      state.coverAnim.value,
      lessThan(1),
      reason: '第二次翻页不该比第一次短，更不能一帧就结束',
    );
    await tester.pumpAndSettle();
    expect(state.currentPage, 2);
  });

  testWidgets('连续三次点击都落在正确的页上', (tester) async {
    final state = await pumpReader(tester);
    for (var turn = 1; turn <= 3; turn++) {
      await tapNext(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        state.coverAnim.value,
        inExclusiveRange(0, 1),
        reason: '第 $turn 次点击必须处在动画中',
      );
      await tester.pumpAndSettle();
      expect(state.currentPage, turn);
    }
  });
}
