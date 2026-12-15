import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/reader/reader_page.dart';
import 'package:vellum/services/book_importer.dart';
import 'package:vellum/services/library_models.dart';
import 'package:vellum/theme/vellum_theme.dart';

/// 底部栏的 日间/夜间 按钮切换的是**阅读纸张**，不是 App 主题。
///
/// 纸张由读者选择、明确不跟随 App 主题；一旦书里存了纸（最常见的是白色），
/// 原来点按钮只会把 App 主题翻过去，正文底色纹丝不动，按钮文案却从「夜间」
/// 变成「日间」，看起来就是"点了没反应"。
void main() {
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const device = MethodChannel('vellum/device');
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('vellum_day_night');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProvider, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return temp.path;
      }
      return null;
    });
    // 阅读页会读电量；测试里没有插件实现，不接住会抛 MissingPluginException。
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'batteryLevel') return 80;
      return null;
    });
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProvider, null);
    messenger.setMockMethodCallHandler(device, null);
    temp.deleteSync(recursive: true);
  });

  Future<ReaderPageState> pumpReader(
    WidgetTester tester, {
    int? backgroundValue,
    Brightness themeBrightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      CupertinoApp(
        theme: CupertinoThemeData(brightness: themeBrightness),
        home: ReaderPage(
          book: const ImportedBook(
            title: '日夜测试',
            format: BookFormat.txt,
            paragraphs: ['第一段正文用于检查日夜间切换。'],
          ),
          initialState: ReadingState(
            mode: 'page',
            backgroundValue: backgroundValue,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<ReaderPageState>(find.byType(ReaderPage));
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(400, 300));
    await tester.pumpAndSettle();
  }

  /// 点按钮后给真实的文件写入一点时间。
  ///
  /// applyPaper 会把新纸写进磁盘再 setState；widget 测试的假时钟不会推进
  /// 真实的 dart:io future，只 pumpAndSettle 会一直看到旧纸。
  Future<void> tapToggle(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('白纸：点夜间变暗，再点日间回到白纸', (tester) async {
    final state = await pumpReader(
      tester,
      backgroundValue: VellumTheme.readerWhite.toARGB32(),
    );
    await openMenu(tester);
    expect(find.text('夜间'), findsOneWidget);

    await tapToggle(tester, '夜间');
    expect(
      state.paper.colorValue,
      VellumTheme.readerNight.toARGB32(),
      reason: '纸张必须真的换成夜间色，而不是只把 App 主题翻过去',
    );
    expect(find.text('日间'), findsOneWidget);
    expect(find.text('夜间'), findsNothing);

    await tapToggle(tester, '日间');
    expect(
      state.paper.colorValue,
      VellumTheme.readerWhite.toARGB32(),
      reason: '日间应回到切换前的纸',
    );
    expect(find.text('夜间'), findsOneWidget);
  });

  testWidgets('米黄纸：切到夜间再切回来，恢复的是米黄而不是白', (tester) async {
    final state = await pumpReader(
      tester,
      backgroundValue: VellumTheme.readerSepia.toARGB32(),
    );
    await openMenu(tester);

    await tapToggle(tester, '夜间');
    expect(state.paper.colorValue, VellumTheme.readerNight.toARGB32());

    await tapToggle(tester, '日间');
    expect(
      state.paper.colorValue,
      VellumTheme.readerSepia.toARGB32(),
      reason: '夜间按钮不该把读者自己选的纸冲掉',
    );
  });

  testWidgets('跟着 App 深浅走的默认纸：按钮描述的是纸，不是主题', (tester) async {
    // 没有存过纸，深色 App 主题下正文就是夜间纸：按钮应当显示「日间」。
    final state = await pumpReader(tester, themeBrightness: Brightness.dark);
    await openMenu(tester);
    expect(find.text('日间'), findsOneWidget);

    await tapToggle(tester, '日间');
    expect(
      state.paper.colorValue,
      VellumTheme.readerWhite.toARGB32(),
      reason: '日间必须真的给出浅色纸，不能仍跟随深色主题',
    );
    expect(find.text('夜间'), findsOneWidget);
  });
}
