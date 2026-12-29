import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suixin_notebook/core.dart';
import 'package:suixin_notebook/l10n.dart';
import 'package:suixin_notebook/main.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  static int fakeStatus = 404;
  static String fakeBody = '{"message":"Not Found"}';
  @override
  int get statusCode => fakeStatus;
  @override
  int get contentLength => utf8.encode(fakeBody).length;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable([utf8.encode(fakeBody)]).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest extends Fake implements HttpClientRequest {
  @override
  HttpHeaders get headers => _FakeHeaders();
  @override
  Future<HttpClientResponse> close() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return _FakeResponse();
  }
}

class _FakeClient extends Fake implements HttpClient {
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeRequest();
  @override
  void close({bool force = false}) {}
}

class _NotFoundHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeClient();
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.path);
  final String path;
  @override
  Future<String?> getExternalStoragePath() async => path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void seedStore() {
  store.categories = [
    Category(
      id: 1,
      kind: Kind.account,
      name: '默认',
      template: defaultTemplate(),
    ),
    Category(id: 2, kind: Kind.note, name: '默认'),
  ];
  store.entries = [
    Entry(
      id: 1,
      kind: Kind.account,
      categoryId: 1,
      label: '谷歌邮箱',
      values: {'账户': 'a@gmail.com', '密码': 'secret123', '备注': ''},
    ),
    Entry(id: 2, kind: Kind.note, categoryId: 2, label: '测试记事', body: '正文内容'),
  ];
  store.settings = Settings()..language = 'zh';
  store.vaultLock = VaultLock();
  store.vaultSalt = '';
  store.vaultUnlocked = false;
  store.exportDirUri = null;
  store.exportDirName = null;
  store.webdavUrl = '';
  store.webdavUser = '';
  store.webdavPassword = '';
  store.webdavFolder = 'SuiXinNote';
  store.myTemplates = [];
  store.loaded = true;
}

void main() {
  test('AES-256-GCM 加密往返, 密文不含明文', () {
    final box = CryptoBox(Uint8List.fromList(List.generate(32, (i) => i)));
    final enc = box.encryptText('密码 secret123 中文');
    expect(enc.contains('secret123'), isFalse);
    expect(box.decryptText(enc), '密码 secret123 中文');
    // 同明文两次密文不同 (随机 IV)
    expect(box.encryptText('x') == box.encryptText('x'), isFalse);
  });

  test('多语言表 zh/en/ja key 齐全', () {
    final zh = l10nTable['zh']!.keys.toSet();
    expect(l10nTable['en']!.keys.toSet(), zh);
    expect(l10nTable['ja']!.keys.toSet(), zh);
    expect(const S('en').t('accounts'), 'Accounts');
    expect(const S('ja').catName('默认'), 'デフォルト');
  });

  test('检查更新版本比较与 release 解析', () {
    expect(compareVersions('v1.0.23', '1.0.22'), greaterThan(0));
    expect(compareVersions('1.0.22', '1.0.22'), 0);
    expect(compareVersions('v1.0.21', '1.0.22'), lessThan(0));
    expect(compareVersions('v1.1', '1.0.99'), greaterThan(0));
    expect(compareVersions('v1.0.22-beta', '1.0.22'), 0);
    // 国内源 version.json 解析 (相对 apk 名拼国内源地址)
    final rel = parseLatestRelease({
      'version': '1.0.24',
      'versionCode': 26,
      'notes': '1. 新增检查更新\n2. 修复问题',
      'apk': 'SuiXinNote.Android.V1.0.24.apk',
    });
    expect(rel?.tag, '1.0.24');
    expect(rel?.url, '$updateBaseUrl/SuiXinNote.Android.V1.0.24.apk');
    expect(rel?.notes, contains('新增检查更新'));
    expect(rel?.isApk, isTrue);
    expect(rel?.assetName, 'SuiXinNote.Android.V1.0.24.apk');
    expect(
      updateApkFileName(rel!.tag, rel.assetName),
      'SuiXinNote.Android.V1.0.24.apk',
    );
    expect(updateApkFileName('v1.0.24', ''), 'SuiXinNote.Android.V1.0.24.apk');
    expect(updateApkFileName('v1.0.24', '../evil.apk'), 'evil.apk');
    expect(parseLatestRelease({'apk': 'x.apk'}), isNull);
    expect(parseLatestRelease(null), isNull);
    // 更新源走国内 Instabox, 不走 GitHub
    expect(
      updateApiUrl,
      'https://8003-agq2wptml5xfnwp63fiqovdu6m.instabox.tech/version.json',
    );
    expect(updateApiUrl, isNot(contains('github')));
  });

  testWidgets('版本页点检查更新有反应: 检查中转圈, 404明确报错可重试取消', (tester) async {
    seedStore();
    final prev = HttpOverrides.current;
    _FakeResponse.fakeStatus = 404;
    _FakeResponse.fakeBody = '{"message":"Not Found"}';
    HttpOverrides.global = _NotFoundHttpOverrides();
    addTearDown(() => HttpOverrides.global = prev);
    await tester.pumpWidget(const MaterialApp(home: VersionPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    // 立刻有反应: 检查中 + 转圈
    expect(find.text('正在检查更新…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    // 仓库未建 404: 明确报错 + 重试 + 取消, 不是没反应
    expect(find.text('暂未发布更新，请稍后重试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    // 点重试再次检查中再报错
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(find.text('正在检查更新…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('暂未发布更新，请稍后重试'), findsOneWidget);
    // 取消回检查更新按钮
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsOneWidget);
    // 国内源返回同版本: 已是最新版本
    _FakeResponse.fakeStatus = 200;
    _FakeResponse.fakeBody =
        '{"version":"$appVersion","notes":"说明","apk":"SuiXinNote.Android.V$appVersion.apk"}';
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    expect(find.text('正在检查更新…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('已是最新版本'), findsOneWidget);
  });

  testWidgets('升级跳安装权限返回后自动续装, 只自动一次不用再点', (tester) async {
    seedStore();
    final prev = HttpOverrides.current;
    _FakeResponse.fakeStatus = 200;
    _FakeResponse.fakeBody =
        '{"version":"9.9.9","notes":"说明","apk":"SuiXinNote.Android.V9.9.9.apk"}';
    HttpOverrides.global = _NotFoundHttpOverrides();
    addTearDown(() => HttpOverrides.global = prev);
    final tmp = Directory.systemTemp.createTempSync('suixin_update_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final oldPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    addTearDown(() => PathProviderPlatform.instance = oldPathProvider);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var installCalls = 0;
    messenger.setMockMethodCallHandler(
      const MethodChannel('suixin/export'),
      (call) async {
        if (call.method == 'installApk') {
          installCalls++;
          // 第一次没权限跳系统设置, 自动续装时已授权打开安装器
          return installCalls == 1 ? 'permission' : 'installing';
        }
        return null;
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('suixin/export'),
        null,
      );
    });
    await tester.pumpWidget(const MaterialApp(home: VersionPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('确认更新'), findsOneWidget);
    await tester.tap(find.text('确认更新'));
    // 假 HTTP 延迟走假时钟, 写文件是真 IO: 两边交替推进直到第一次调安装
    for (var i = 0; i < 100 && installCalls == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(installCalls, 1);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.text('请允许安装未知应用，返回后将自动继续安装'), findsOneWidget);
    // 模拟去权限页再返回 App: 不点任何按钮应自动续装
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(installCalls, 2);
    // 安装器再返回不再自动跳, 防取消后无限循环
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(installCalls, 2);
  });

  test('标签在账号上面显示规则', () {
    expect(accountRowLines('谷歌邮箱', 'a@gmail.com'), ('谷歌邮箱', 'a@gmail.com'));
    expect(accountRowLines('', 'a@gmail.com'), ('a@gmail.com', ''));
    expect(accountRowLines('a@gmail.com', 'a@gmail.com'), ('a@gmail.com', ''));
  });

  test('账户必填拦截', () {
    expect(accountSaveable({'账户': ''}), isFalse);
    expect(accountSaveable({'账户': '  '}), isFalse);
    expect(accountSaveable({'账户': 'x'}), isTrue);
  });

  test('模板至少启用一个', () {
    final fields = defaultTemplate();
    expect(canDisableField(fields, fields[0]), isTrue);
    fields[1].enabled = false;
    fields[2].enabled = false;
    expect(canDisableField(fields, fields[0]), isFalse);
  });

  test('菜单底色雾蓝默认第一, 微信绿第二, 加号深蓝', () {
    expect(menuPresets[0].key, 'blue');
    expect(menuPresets[1].key, 'green');
    expect(menuPresets[0].bg, const Color(0xFFC3DAF8));
    expect(menuPresets[0].tx, const Color(0xFF0F56C2));
    expect(menuPresets[0].fabBg, const Color(0xFF1F5293));
    expect(menuPresets[1].bg, const Color(0xFF2E9B3D));
    expect(Settings().menuKey, 'blue');
    expect(Settings().passwordVisible, isTrue);
    expect(Settings().showCategories, isTrue);
    expect(Settings().listStyle, 'card'); // 默认卡片样式
  });

  test('删类别条目进回收站, 恢复按原模板建回', () async {
    seedStore();
    final cat = store.categories.first;
    await store.deleteCategory(cat);
    expect(store.catsOf(Kind.account), isEmpty);
    expect(store.trashOf(Kind.account).length, 1);
    final e = store.trashOf(Kind.account).first;
    await store.restoreEntry(e);
    expect(store.catsOf(Kind.account).length, 1);
    expect(store.catsOf(Kind.account).first.name, '默认');
    expect(store.catsOf(Kind.account).first.template.length, 3);
    expect(store.liveOf(Kind.account).length, 1);
  });

  test('导出导入往返', () async {
    seedStore();
    final json = store.exportJson();
    store.entries = [];
    final n = await store.importJson(json);
    expect(n, 2);
    expect(store.liveOf(Kind.account).first.accountValue, 'a@gmail.com');
    expect(store.liveOf(Kind.note).first.body, '正文内容');
  });

  testWidgets('底部四项, 账户标题计数, 一键展开看标签行', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('账户(1)'), findsOneWidget);
    expect(find.text('一键展开'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    // 底部四项
    expect(find.text('记事本'), findsWidgets);
    expect(find.text('分类管理'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    // 默认收起: 看不到条目
    expect(find.text('谷歌邮箱'), findsNothing);
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget);
    expect(find.text('a@gmail.com'), findsOneWidget);
    // 点行展开详情, 密码默认明文
    await tester.tap(find.text('谷歌邮箱'));
    await tester.pumpAndSettle();
    expect(find.text('secret123'), findsOneWidget);
    // 网页版展开详情: 编辑/删除两按钮, 不显示标签行
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    expect(find.text('备注'), findsOneWidget); // 备注始终显示一行, 空值也显示
  });

  testWidgets('详情备注长文本只显示三行', (tester) async {
    seedStore();
    store.categories.first.template.firstWhere((f) => f.name == '备注').type =
        'longtext';
    const longRemark = '第一行\n第二行\n第三行\n第四行\n第五行\n第六行';
    store.entries.first.values['备注'] = longRemark;
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('谷歌邮箱'));
    await tester.pumpAndSettle();
    expect(find.text('备注'), findsOneWidget);
    final w = tester.widget<Text>(find.text(longRemark));
    expect(w.maxLines, 3);
    expect(w.overflow, TextOverflow.ellipsis);
    // 三行高度上限 (14px 字, 容忍行高差异), 不能撑成六行
    expect(tester.getSize(find.text(longRemark)).height, lessThan(70));
  });

  testWidgets('加号添加账户, 账户必填, 返回自动保存', (tester) async {
    seedStore();
    store.entries = [];
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    // 单类别照样弹选类别弹窗 (网页版一样)
    expect(find.text('选择类别'), findsOneWidget);
    expect(find.text('点一个类别，直接进入它的添加界面。'), findsOneWidget);
    expect(find.text('0 条'), findsOneWidget);
    // 弹窗紧凑: 不被撑到屏幕86%高 (单类别约211)
    final sheetH =
        tester.getBottomLeft(find.text('取消')).dy -
        tester.getTopLeft(find.text('选择类别')).dy;
    expect(sheetH, lessThan(260));
    await tester.tap(find.text('默认').last);
    await tester.pumpAndSettle();
    // 全屏添加页: 标签/账户/密码/备注
    expect(find.text('添加到「默认」'), findsOneWidget);
    // 网页版紧凑: 标签左列与输入同行, 输入框高36
    expect(
      (tester.getCenter(find.text('标签')).dy -
              tester.getCenter(find.byType(TextField).at(0)).dy)
          .abs(),
      lessThan(2),
    );
    expect(
      tester.getSize(find.byType(TextField).at(1)).height,
      lessThanOrEqualTo(36),
    );
    final fields = find.byType(TextField);
    // 第一个是搜索框? 编辑页内: 标签,账户,密码,备注
    await tester.enterText(fields.at(0), '新标签');
    await tester.enterText(fields.at(1), 'new@x.com');
    await tester.enterText(fields.at(2), 'pw123');
    // 单个编辑无三个点, 右上角保存图标
    expect(find.byIcon(Icons.more_vert), findsNothing);
    expect(find.byIcon(Icons.save_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    // 未保存返回弹是否保存, 确认保存为默认
    expect(find.text('是否保存？'), findsOneWidget);
    // 三个按钮文字单行不换行 (大字体下曾挤成竖排)
    for (final label in ['不保存', '继续编辑', '确认保存']) {
      final w = tester.widget<Text>(find.text(label));
      expect(w.maxLines, 1, reason: label);
      expect(w.softWrap, isFalse, reason: label);
      expect(
        tester.getSize(find.text(label)).height,
        lessThan(30),
        reason: label,
      );
    }
    await tester.tap(find.text('确认保存'));
    await tester.pumpAndSettle();
    expect(store.liveOf(Kind.account).length, 1);
    expect(store.liveOf(Kind.account).first.label, '新标签');
    expect(find.text('账户(1)'), findsOneWidget);
  });

  testWidgets('没填账户返回不保存', (tester) async {
    seedStore();
    store.entries = [];
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('默认').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '只有标签');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('是否保存？'), findsOneWidget);
    await tester.tap(find.text('不保存'));
    await tester.pumpAndSettle();
    expect(store.liveOf(Kind.account), isEmpty);
  });

  testWidgets('记事本页点行进编辑, 工具栏与三点分享', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('记事本').last);
    await tester.pumpAndSettle();
    expect(find.text('记事本(1)'), findsOneWidget);
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试记事'));
    await tester.pumpAndSettle();
    // 编辑页: 工具栏
    expect(find.text('加粗'), findsOneWidget);
    expect(find.text('图片'), findsOneWidget);
    // 分享不在顶栏, 在三点菜单
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('复制全文'), findsOneWidget);
  });

  testWidgets('分类管理两块切换, 设置语言切换英文', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('分类管理'));
    await tester.pumpAndSettle();
    expect(find.text('账户类别'), findsOneWidget);
    expect(find.text('记事本类别'), findsOneWidget);
    await tester.tap(find.text('记事本类别'));
    await tester.pumpAndSettle();
    expect(find.text('默认  1'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    // 网页版五分组布局
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('显示设置'), findsOneWidget);
    expect(find.text('打开时展开类别列表'), findsOneWidget);
    expect(find.text('底部菜单'), findsOneWidget);
    expect(find.text('底部菜单顺序'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('密码可见'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('密码可见'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('语言'),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('语言'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    expect(store.settings.language, 'en');
  });

  testWidgets('空状态不显示暂无内容文字', (tester) async {
    seedStore();
    store.entries = [];
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.textContaining('暂无内容'), findsNothing);
    expect(find.text('账户(0)'), findsOneWidget);
    expect(find.text('默认  0'), findsWidgets);
    expect(find.text('回收站  0'), findsOneWidget);
    expect(find.textContaining('保险柜  0'), findsOneWidget);
  });

  testWidgets('底部菜单顺序单独页四项长按拖动调序', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('底部菜单顺序'));
    await tester.pumpAndSettle();
    // 单独页四项都在, 底部菜单不被盖住
    expect(find.byKey(const ValueKey('bottom-account')), findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-note')), findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-categories')), findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-settings')), findsOneWidget);
    expect(find.text('底部第1位'), findsOneWidget);
    expect(find.text('底部第4位'), findsOneWidget);
    // 普通按住直接拖: 不调序
    await tester.drag(
      find.byKey(const ValueKey('bottom-account')),
      const Offset(0, 90),
    );
    await tester.pumpAndSettle();
    expect(store.settings.bottomOrder.first, 'account');
    // 长按进入拖动态再向下拖: 松手换位
    final row = find.byKey(const ValueKey('bottom-account'));
    final gesture = await tester.startGesture(tester.getCenter(row));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 60));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(store.settings.bottomOrder.first, 'note');
    // 底部导航已换位: 记事本在账户左边
    final noteX = tester.getCenter(find.text('记事本').last).dx;
    final accountX = tester.getCenter(find.text('账户').last).dx;
    expect(noteX < accountX, isTrue);
  });
  testWidgets('列表样式设置默认卡片, 切表格后各列表连成整块', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    double topOf(String text) => tester
        .getTopLeft(
          find
              .ancestor(
                of: find.text(text).last,
                matching: find.byType(InkWell),
              )
              .first,
        )
        .dy;
    double bottomOf(String text) => tester
        .getBottomLeft(
          find
              .ancestor(
                of: find.text(text).last,
                matching: find.byType(InkWell),
              )
              .first,
        )
        .dy;
    // 标签文字顶距 = 行高+行间隙
    double cTopOf(String text) => tester.getTopLeft(find.text(text).last).dy;
    // 卡片默认: 类别标题与条目间有间隙8 (条目边框1px, InkWell量得9)
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    expect(topOf('谷歌邮箱') - bottomOf('默认  1'), 9);
    // 设置里切表格
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('列表样式'), findsOneWidget);
    expect(find.text('卡片样式'), findsOneWidget);
    // 卡片: 设置行间间隙8 (行高46, 相邻行顶距54)
    expect(cTopOf('列表样式') - cTopOf('显示设置'), closeTo(54, 1));
    await tester.tap(find.text('列表样式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('表格样式'));
    await tester.pumpAndSettle();
    expect(store.settings.listStyle, 'table');
    // 表格: 设置行连成整块无间隙 (相邻行顶距46), 板块标题仍在块外
    expect(find.text('通用'), findsOneWidget);
    expect(cTopOf('列表样式') - cTopOf('显示设置'), closeTo(46, 1));
    // 账户列表表格=平铺: 内容全部展开到一起, 无类别头/一键展开
    await tester.tap(find.text('账户').last);
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget);
    expect(find.text('一键展开'), findsNothing);
    // 分类管理表格: 类别行与下一行无间隙靠行高验证 (单行时顶距不适用, 查样式已生效)
    await tester.tap(find.text('分类管理'));
    await tester.pumpAndSettle();
    expect(find.text('默认  1'), findsOneWidget);
  });

  testWidgets('打开时展开类别列表开启后直接看条目', (tester) async {
    seedStore();
    store.settings.expandOnOpen = true;
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget);
  });

  testWidgets('行高按网页版: 类别46/条目42/分类管理46/设置46', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    double rowH(String text) => tester
        .getSize(
          find
              .ancestor(
                of: find.text(text).last,
                matching: find.byType(InkWell),
              )
              .first,
        )
        .height;
    // 账户类别标题行 (46 + 上间距8)
    expect(rowH('默认  1'), 54);
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    // 账户条目行 (网页版42)
    expect(rowH('谷歌邮箱'), 42);
    // 分类管理类别行
    await tester.tap(find.text('分类管理'));
    await tester.pumpAndSettle();
    expect(rowH('默认  1'), 46);
    // 设置每行 (含带副标题行)
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(rowH('显示设置'), 54);
    expect(rowH('打开时展开类别列表'), 54);
    expect(rowH('显示类别'), 54);
    expect(rowH('语言'), 54);
  });

  testWidgets('选类别弹窗取消不添加', (tester) async {
    seedStore();
    store.entries = [];
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('选择类别'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('选择类别'), findsNothing);
    expect(store.liveOf(Kind.account), isEmpty);
  });

  testWidgets('长文本字段类型多行输入', (tester) async {
    seedStore();
    final cat = store.categories.first;
    cat.template = [...defaultTemplate(), TField('说明', 'longtext', true)];
    await tester.pumpWidget(
      MaterialApp(
        home: AccountEditPage(
          entry: Entry(kind: Kind.account, categoryId: 1),
          category: cat,
          isNew: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('说明'), findsOneWidget);
    final longField = find.byType(TextField).last;
    expect(tester.getSize(longField).height, greaterThan(50)); // 框72=普通36一倍
    await tester.enterText(longField, '第一行\n第二行\n第三行');
    expect(find.textContaining('第二行'), findsOneWidget);
  });

  testWidgets('添加页加号连续添加同页上一个下面带标签', (tester) async {
    seedStore();
    store.entries = [];
    final cat = store.categories.first;
    await tester.pumpWidget(
      MaterialApp(
        home: AccountEditPage(
          entry: Entry(kind: Kind.account, categoryId: 1),
          category: cat,
          isNew: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '谷歌邮箱');
    await tester.enterText(find.byType(TextField).at(1), 'a@x.com');
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    // 同页: 上一个表单还在上面, 新表单在下面, 共8个输入框
    expect(find.byType(TextField), findsNWidgets(8));
    expect(find.text('a@x.com'), findsWidgets); // 表单头副行+输入框
    // 新表单带上一个标签, 账户空 (第6个框=新表单账户)
    await tester.enterText(find.byType(TextField).at(5), 'b@x.com');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认保存'));
    await tester.pumpAndSettle();
    expect(store.liveOf(Kind.account).length, 2);
    expect(store.liveOf(Kind.account).map((e) => e.accountValue).toSet(), {
      'a@x.com',
      'b@x.com',
    });
  });

  test('保险柜哈希只存哈希, 图案至少4点, 至少保留一种', () async {
    seedStore();
    expect(patternValid([0, 1, 2]), isFalse);
    expect(patternValid([0, 1, 2, 5]), isTrue);
    expect(patternValid([0, 1, 1, 2]), isFalse);
    await store.setVaultPattern([0, 1, 2, 5]);
    await store.setVaultPassword('secret-pw');
    await store.setVaultHint('问题', '答案');
    expect(store.vaultLock.patternHash, isNot(contains('0-1-2-5')));
    expect(store.vaultLock.passwordHash, isNot(contains('secret-pw')));
    expect(store.vaultLock.hintAnswerHash, isNot(contains('答案')));
    expect(store.checkVaultPattern([0, 1, 2, 5]), isTrue);
    expect(store.checkVaultPattern([0, 1, 2, 3]), isFalse);
    expect(store.checkVaultPassword('secret-pw'), isTrue);
    expect(store.checkVaultHintAnswer('答案'), isTrue);
    expect(store.vaultLock.configured, isTrue);
    expect(store.vaultLock.methodCount, 2); // 图案+密码, 指纹未设置
    await store.setVaultPattern(null);
    await store.setVaultPassword(null);
    expect(store.vaultLock.methodCount, 0); // 无解锁方式直接打开
    expect(store.vaultLock.configured, isFalse);
    expect(store.vaultLock.canRemoveMethod, isTrue);
  });

  test('移入移出保险柜, 导出不含保险柜', () async {
    seedStore();
    final e = store.liveOf(Kind.account).first;
    await store.moveToVault(e);
    expect(store.liveOf(Kind.account), isEmpty);
    expect(store.vaultOf(Kind.account).length, 1);
    expect(store.exportJson().contains('a@gmail.com'), isFalse);
    expect(store.exportText().contains('a@gmail.com'), isFalse);
    await store.moveOutVault(e);
    expect(store.liveOf(Kind.account).length, 1);
    expect(store.exportJson().contains('a@gmail.com'), isTrue);
  });

  test('导出三格式: JSON/Excel真xlsx/文本', () {
    seedStore();
    final json = store.exportJson();
    expect(json.contains('a@gmail.com'), isTrue);
    expect(json.contains('测试记事'), isTrue);
    final txt = store.exportText();
    expect(txt.contains('【账户】'), isTrue);
    expect(txt.contains('a@gmail.com'), isTrue);
    expect(txt.contains('正文内容'), isTrue);
    final xlsx = store.exportXlsx();
    expect(xlsx[0], 0x50); // PK zip
    expect(xlsx[1], 0x4b);
    final asText = utf8.decode(xlsx, allowMalformed: true);
    expect(asText.contains('xl/workbook.xml'), isTrue);
    expect(asText.contains('xl/worksheets/sheet1.xml'), isTrue);
    expect(asText.contains('a@gmail.com'), isTrue);
    expect(asText.contains('测试记事'), isTrue);
  });

  testWidgets('详情删除左编辑右, 保险柜锁定行', (tester) async {
    seedStore();
    // 已设解锁且未解锁: 保险柜行只留名称+数量, 不带锁定后缀 (2026-12-28)
    store.vaultLock = VaultLock()..fingerprint = true;
    store.vaultUnlocked = false;
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('谷歌邮箱'));
    await tester.pumpAndSettle();
    final delX = tester.getCenter(find.text('删除')).dx;
    final editX = tester.getCenter(find.text('编辑')).dx;
    expect(delX < editX, isTrue);
    expect(find.byIcon(Icons.lock_outline), findsWidgets);
    expect(find.byIcon(Icons.delete_outline), findsWidgets); // 回收站垃圾桶图标
    expect(find.textContaining('已锁定，点开解锁'), findsNothing);
    expect(find.textContaining('保险柜  0'), findsOneWidget); // 只留保险柜+数量
  });

  testWidgets('单个编辑减号加号并排, 第一个空表单减号直接返回', (tester) async {
    seedStore();
    store.entries = [];
    final cat = store.categories.first;
    await tester.pumpWidget(
      MaterialApp(
        home: AccountEditPage(
          entry: Entry(kind: Kind.account, categoryId: 1),
          category: cat,
          isNew: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.remove), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
    // 减号加号等宽
    final minusW = tester
        .getSize(
          find
              .ancestor(
                of: find.byIcon(Icons.remove),
                matching: find.byType(InkWell),
              )
              .first,
        )
        .width;
    final plusW = tester
        .getSize(
          find
              .ancestor(
                of: find.byIcon(Icons.add),
                matching: find.byType(InkWell),
              )
              .first,
        )
        .width;
    expect(minusW, plusW);
    await tester.tap(find.byIcon(Icons.remove));
    await tester.pumpAndSettle();
    expect(find.byType(AccountEditPage), findsNothing);
  });

  testWidgets('类别备注改长文本保存后生效, 空字段算未保存', (tester) async {
    seedStore();
    final cat = store.categories.first;
    await tester.pumpWidget(MaterialApp(home: CategoryEditPage(category: cat)));
    await tester.pumpAndSettle();
    // 备注行类型下拉改长文本 (第三个下拉)
    await tester.tap(find.byType(WebDropdown<String>).at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('长文本').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.save_outlined));
    await tester.pumpAndSettle();
    expect(cat.template.firstWhere((f) => f.name == '备注').type, 'longtext');
    // 新加空模板字段返回弹是否保存
    await tester.tap(find.text('添加字段'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('是否保存？'), findsOneWidget);
    await tester.tap(find.text('不保存'));
    await tester.pumpAndSettle();
  });

  testWidgets('导出二级菜单三格式与默认Download路径', (tester) async {
    seedStore();
    await tester.pumpWidget(const MaterialApp(home: ExportPage()));
    await tester.pumpAndSettle();
    expect(find.text('JSON'), findsOneWidget);
    expect(find.text('Excel (.xlsx)'), findsOneWidget);
    expect(find.text('文本 (.txt)'), findsOneWidget);
    expect(find.text('默认导出路径'), findsOneWidget);
    expect(find.text('Download/SuiXinNote'), findsOneWidget);
    expect(find.text('更改路径'), findsOneWidget);
    expect(find.text('飞牛 WebDAV（局域网）'), findsOneWidget);
  });

  testWidgets('保险箱管理页三方式与提示', (tester) async {
    seedStore();
    await tester.pumpWidget(const MaterialApp(home: VaultManagePage()));
    await tester.pumpAndSettle();
    expect(find.text('图案解锁'), findsOneWidget);
    expect(find.text('指纹解锁'), findsOneWidget);
    expect(find.text('保险柜密码'), findsOneWidget);
    expect(find.text('密码提示'), findsOneWidget);
  });

  test('备份恢复往返: 数据回收站保险柜设置全回来, 失败不破坏', () async {
    seedStore();
    final acct = store.liveOf(Kind.account).first;
    await store.moveToVault(acct);
    final note = store.liveOf(Kind.note).first;
    await store.trashEntry(note);
    store.settings.listStyle = 'table';
    store.settings.language = 'ja';
    store.settings.bottomOrder = ['note', 'account', 'settings', 'categories'];
    await store.setVaultPassword('pw1234');
    final backup = store.backupJson();
    expect(backup.contains('pw1234'), isFalse); // 只备份哈希
    // 清空并改设置后恢复
    store.entries = [];
    store.categories = [];
    store.settings.listStyle = 'card';
    store.settings.language = 'zh';
    await store.restoreBackup(backup);
    expect(store.vaultOf(Kind.account).length, 1);
    expect(store.trashOf(Kind.note).length, 1);
    expect(store.catsOf(Kind.account).first.template.length, 3);
    expect(store.settings.listStyle, 'table');
    expect(store.settings.language, 'ja');
    expect(store.settings.bottomOrder.first, 'note');
    expect(store.checkVaultPassword('pw1234'), isTrue);
    // 坏备份失败不破坏
    expect(
      () => store.restoreBackup('{"app":"other"}'),
      throwsA(isA<FormatException>()),
    );
    expect(store.vaultOf(Kind.account).length, 1);
  });

  testWidgets('备份与恢复二级页', (tester) async {
    seedStore();
    await tester.pumpWidget(const MaterialApp(home: BackupPage()));
    await tester.pumpAndSettle();
    expect(find.text('导出类别'), findsOneWidget);
    expect(find.text('全部设置'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('备份导出'), findsWidgets);
    expect(find.text('从备份恢复'), findsOneWidget);
  });

  test('导出加密往返+错密码+明文', () {
    seedStore();
    final plain = store.exportText();
    final enc = encryptExport(
      utf8.encode(plain),
      'pw1234',
      ext: 'txt',
      mime: 'text/plain',
    );
    expect(isEncryptedExport(enc), isTrue);
    expect(enc.contains('a@gmail.com'), isFalse);
    final dec = decryptExport(enc, 'pw1234');
    expect(dec.ext, 'txt');
    expect(utf8.decode(dec.bytes), plain);
    expect(() => decryptExport(enc, 'wrong'), throwsA(anything));
    // 明文导出仍可直接打开
    expect(isEncryptedExport(plain), isFalse);
    expect(store.exportJson().contains('a@gmail.com'), isTrue);
  });

  test('飞牛 WebDAV 地址规整与本地服务器上传', () async {
    expect(
      normalizeWebDavUrl('192.168.1.10').toString(),
      'http://192.168.1.10:5005',
    );
    expect(normalizeWebDavUrl('https://192.168.1.10').port, 5006);
    expect(isPrivateHost('192.168.1.10'), isTrue);
    expect(isPrivateHost('example.com'), isFalse);
    final auth = 'Basic ${base64Encode(utf8.encode('andy:pw123'))}';
    String? putPath;
    List<int>? putBody;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sub = server.listen((req) async {
      if (req.headers.value(HttpHeaders.authorizationHeader) != auth) {
        req.response.statusCode = 401;
      } else if (req.method == 'MKCOL') {
        req.response.statusCode = 201;
      } else if (req.method == 'PROPFIND') {
        req.response.statusCode = 207;
      } else if (req.method == 'PUT') {
        putPath = req.uri.path;
        putBody = await req.fold<List<int>>([], (a, b) => a..addAll(b));
        req.response.statusCode = 201;
      } else {
        req.response.statusCode = 405;
      }
      await req.response.close();
    });
    try {
      await HttpOverrides.runZoned(
        () async {
          final client = WebDavClient(
            url: 'http://127.0.0.1:${server.port}',
            user: 'andy',
            password: 'pw123',
            folder: 'SuiXinNote',
          );
          await client.test();
          final where = await client.upload(
            'data',
            'suixin-test.sxn',
            utf8.encode('hello'),
            'application/octet-stream',
          );
          expect(putPath, '/SuiXinNote/data/suixin-test.sxn');
          expect(utf8.decode(putBody!), 'hello');
          expect(where, contains('SuiXinNote/data/suixin-test.sxn'));
          final bad = WebDavClient(
            url: 'http://127.0.0.1:${server.port}',
            user: 'andy',
            password: 'wrong',
            folder: 'SuiXinNote',
          );
          await expectLater(bad.test(), throwsA(isA<WebDavException>()));
        },
        createHttpClient: (context) =>
            _RealHttpOverrides().createHttpClient(context),
      );
    } finally {
      await sub.cancel();
      await server.close(force: true);
    }
  });

  testWidgets('导出页加密开关默认开', (tester) async {
    seedStore();
    await tester.pumpWidget(const MaterialApp(home: ExportPage()));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('加密导出'), findsOneWidget);
    expect(find.text('导出密码'), findsOneWidget);
  });

  testWidgets('设置行精简: 无长汇总小字, 备份行只显导出类别', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    // 显示设置右侧四项汇总、底部顺序汇总、保险箱方法汇总都不再显示
    expect(find.textContaining('跟随系统 ·'), findsNothing);
    expect(find.text('账户 · 记事本 · 分类管理 · 设置'), findsNothing);
    expect(find.text('图案 · 指纹 · 密码'), findsNothing);
    expect(find.text('底部菜单顺序'), findsOneWidget);
    expect(find.text('卡片样式'), findsOneWidget); // 右侧只留单个简短值
    await tester.scrollUntilVisible(find.text('备份与恢复'), 200);
    await tester.pumpAndSettle();
    expect(find.text('全部设置'), findsOneWidget); // 默认导出类别
    expect(find.text('全部数据与设置完整备份，可恢复'), findsNothing);
    expect(find.text('JSON / Excel / 文本，含账户与记事，不含保险柜和回收站'), findsNothing);
    // 备份页切仅数据后, 设置行右侧同步显示仅数据
    await tester.tap(find.text('备份与恢复'));
    await tester.pumpAndSettle();
    expect(find.text('导出类别'), findsOneWidget);
    await tester.tap(find.text('仅数据'));
    await tester.pumpAndSettle();
    expect(store.settings.backupScope, 'data');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('仅数据'), findsOneWidget);
    expect(find.text('全部设置'), findsNothing);
  });

  test('备份导出类别: 仅数据不带设置, 恢复不动现有设置', () async {
    seedStore();
    store.settings.listStyle = 'table';
    store.settings.backupScope = 'data';
    final dataOnly = store.backupJson();
    final j = jsonDecode(dataOnly) as Map<String, dynamic>;
    expect(j['scope'], 'data');
    expect(j.containsKey('settings'), isFalse);
    expect(j.containsKey('vaultLock'), isFalse);
    store.entries = [];
    store.settings.listStyle = 'card';
    store.settings.language = 'en';
    await store.restoreBackup(dataOnly);
    expect(store.liveOf(Kind.account).length, 1); // 数据回来
    expect(store.settings.listStyle, 'card'); // 设置不动
    expect(store.settings.language, 'en');
    // 全部设置: 带设置与展开开关状态
    store.settings.backupScope = 'all';
    store.settings.expandOnOpen = true;
    final all = jsonDecode(store.backupJson()) as Map<String, dynamic>;
    expect(all['scope'], 'all');
    expect((all['settings'] as Map)['expandOnOpen'], isTrue);
    expect((all['settings'] as Map)['backupScope'], 'all');
  });

  testWidgets('打开时展开开关: 切页切类别生效, 关掉只看标题, 回收站保险柜收起', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsNothing); // 默认关
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final rowY = tester.getCenter(find.text('打开时展开类别列表')).dy;
    await tester.tapAt(Offset(747, rowY)); // 点开关
    await tester.pumpAndSettle();
    expect(store.settings.expandOnOpen, isTrue);
    await tester.tap(find.text('账户').last);
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget); // 类别直接展开露条目
    expect(find.text('回收站  0'), findsOneWidget); // 回收站仍收起
    expect(find.textContaining('已锁定'), findsNothing); // 未设解锁方式直接打开
    // 切类别按设置走
    await tester.tap(find.text('默认').first);
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget);
    // 记事本同样展开
    await tester.tap(find.text('记事本').last);
    await tester.pumpAndSettle();
    expect(find.text('测试记事'), findsOneWidget);
    // 关掉后只看类别标题
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final rowY2 = tester.getCenter(find.text('打开时展开类别列表')).dy;
    await tester.tapAt(Offset(747, rowY2));
    await tester.pumpAndSettle();
    expect(store.settings.expandOnOpen, isFalse);
    await tester.tap(find.text('账户').last);
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsNothing);
    expect(find.text('默认  1'), findsWidgets);
  });

  testWidgets('搜索框返回先失焦不退出, 点空白和切页移除焦点', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    bool searchFocused() => tester
        .widget<TextField>(find.byType(TextField, skipOffstage: false).first)
        .focusNode!
        .hasFocus;
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(searchFocused(), isTrue);
    // 点返回: 先失焦收键盘, 留在当前页不退出
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(searchFocused(), isFalse);
    expect(find.text('账户(1)'), findsOneWidget);
    // 点空白移除焦点
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(searchFocused(), isTrue);
    await tester.tapAt(const Offset(400, 520));
    await tester.pumpAndSettle();
    expect(searchFocused(), isFalse);
    // 切页移除焦点
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    expect(searchFocused(), isTrue);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(searchFocused(), isFalse);
  });

  testWidgets('列表左边统一对齐: 类别序号回收站保险柜同左线, 序号与标签平齐', (tester) async {
    seedStore();
    store.settings.expandOnOpen = true;
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    final catX = tester.getTopLeft(find.text('默认  1').last).dx;
    final seqX = tester.getTopLeft(find.text('1').last).dx;
    final trashX = tester.getTopLeft(find.byIcon(Icons.delete_outline)).dx;
    final vaultX = tester.getTopLeft(find.byIcon(Icons.lock_outline)).dx;
    expect(seqX, closeTo(catX, 0.5));
    expect(trashX, closeTo(catX, 0.5));
    expect(vaultX, closeTo(catX, 0.5));
    final seqY = tester.getCenter(find.text('1').last).dy;
    final labelY = tester.getCenter(find.text('谷歌邮箱')).dy;
    expect(seqY, closeTo(labelY, 2));
  });
  testWidgets('二级菜单返回回上一级不退出, 主界面第一次返回提示', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    // 主界面第一次返回: 提示再按一次, 不退出
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('再按一次返回退出'), findsOneWidget);
    expect(find.text('账户(1)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出'), findsNothing);
    // 设置 -> 底部菜单顺序 (页内二级页)
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('底部菜单顺序'), 120);
    await tester.pumpAndSettle();
    await tester.tap(find.text('底部菜单顺序'));
    await tester.pumpAndSettle();
    expect(find.textContaining('长按任意一项'), findsOneWidget);
    // 返回: 回设置主页, 不退出软件
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('长按任意一项'), findsNothing);
    expect(find.text('底部菜单顺序'), findsOneWidget);
    expect(find.text('再按一次返回退出'), findsNothing);
  });

  testWidgets('二级路由页返回回设置主页', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示设置'));
    await tester.pumpAndSettle();
    expect(find.text('主题'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('主题'), findsNothing);
    expect(find.text('显示设置'), findsOneWidget);
  });

  test('内置模板8个只读复制, 我的模板保存删除进备份', () async {
    seedStore();
    final builtins = builtinTemplates();
    expect(builtins.length, 8);
    expect(builtins.first.key, 'default');
    expect(builtins.first.fields.map((f) => f.name), ['账户', '密码', '备注']);
    final bank = builtins.firstWhere((e) => e.key == 'bank');
    expect(bank.fields.length, 6);
    // 复制后改当前类别不影响固定模板
    final copied = bank.fields.map((f) => f.copy()).toList();
    copied.add(TField('开户行', 'text', true));
    expect(
      builtinTemplates().firstWhere((e) => e.key == 'bank').fields.length,
      6,
    );
    expect(templateFieldsEqual(copied, bank.fields), isFalse);
    await store.saveMyTemplate('我的银行', copied);
    expect(store.myTemplates.length, 1);
    final backup = store.backupJson();
    store.myTemplates = [];
    await store.restoreBackup(backup);
    expect(store.myTemplates.single.name, '我的银行');
    expect(store.myTemplates.single.fields.length, 7);
    await store.deleteMyTemplate('我的银行');
    expect(store.myTemplates, isEmpty);
  });

  test('保险柜首次设置取消回滚不保留已设项', () async {
    seedStore();
    await store.setVaultPattern([0, 1, 2, 5]);
    expect(store.vaultLock.patternHash, isNotNull);
    await store.restoreVaultLockSnapshot(
      patternHash: null,
      passwordHash: null,
      fingerprint: true,
      salt: '',
    );
    expect(store.vaultLock.patternHash, isNull);
    expect(store.vaultLock.passwordHash, isNull);
    expect(store.vaultLock.fingerprint, isTrue);
    expect(store.vaultLock.configured, isTrue); // 指纹一种即需验证
  });

  testWidgets('新建类别模板下拉选银行卡自动套字段, 编辑已有无模板行', (tester) async {
    seedStore();
    await tester.pumpWidget(
      MaterialApp(
        home: CategoryEditPage(
          category: Category(
            kind: Kind.account,
            name: '',
            template: defaultTemplate(),
          ),
          isNew: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('账户模板'), findsOneWidget);
    expect(find.text('默认'), findsOneWidget);
    expect(find.text('添加的字段只用于当前类别，不会改固定模板'), findsOneWidget);
    // 搜索框同档: 模板下拉触发框36高
    expect(tester.getSize(find.byType(WebDropdown<String>).first).height, 36);
    await tester.tap(find.byType(WebDropdown<String>).first);
    await tester.pumpAndSettle();
    // 选项40高、14/400不加粗
    final bankText = tester.widget<Text>(find.text('银行卡'));
    expect(bankText.style!.fontSize, 14);
    expect(bankText.style!.fontWeight, FontWeight.w400);
    await tester.tap(find.text('银行卡'));
    await tester.pumpAndSettle();
    expect(find.text('银行卡号'), findsOneWidget);
    expect(find.text('持卡人'), findsOneWidget);
    expect(find.textContaining('模板字段(6'), findsOneWidget);
    // 字段类型下拉同档自有样式
    await tester.tap(find.byType(WebDropdown<String>).at(1));
    await tester.pumpAndSettle();
    final typeText = tester.widget<Text>(find.text('长文本'));
    expect(typeText.style!.fontWeight, FontWeight.w400);
    await tester.binding.handlePopRoute(); // 返回先收下拉, 不跳级
    await tester.pumpAndSettle();
    expect(find.text('添加类别'), findsOneWidget);
    // 编辑已有类别: 无模板行
    await tester.pumpWidget(
      MaterialApp(home: CategoryEditPage(category: store.categories.first)),
    );
    await tester.pumpAndSettle();
    expect(find.text('账户模板'), findsNothing);
    expect(find.text('添加的字段只用于当前类别，不会改固定模板'), findsOneWidget);
  });

  testWidgets('搜索框46高与类别按钮同高, 设置版本一致', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    final search = find.byType(TextField).first;
    expect(tester.getSize(search).height, 46);
    await tester.tap(find.text('分类管理'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('账户类别')).height, lessThan(46));
    // 类别按钮容器46: 用 InkWell 祖先尺寸核对
    final seg = find.ancestor(
      of: find.text('账户类别'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(seg.first).height, 46);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byIcon(Icons.info_outlined), 120);
    // 设置关于区: 板块标题+关于行两个「关于」, 版本号不在设置页
    expect(find.text('关于'), findsNWidgets(2));
    expect(find.text(appVersion), findsNothing);
  });

  testWidgets('记事内搜索顶栏返回先关搜索不退出编辑', (tester) async {
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('记事本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试记事'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    expect(find.text('在记事中搜索'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    // 还在编辑页, 搜索已关
    expect(find.text('在记事中搜索'), findsNothing);
    expect(find.byIcon(Icons.search), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('记事本(1)'), findsOneWidget);
  });

  testWidgets('模板字段表头四列左对齐同线, 关于区只留关于行点进版本页', (tester) async {
    seedStore();
    await tester.pumpWidget(
      MaterialApp(home: CategoryEditPage(category: store.categories.first)),
    );
    await tester.pumpAndSettle();
    // 表头左边缘与名称框/类型下拉/开关左边缘同线
    final nameBox = find.byType(TextField).at(1);
    expect(
      tester.getTopLeft(find.text('字段名称')).dx,
      closeTo(tester.getTopLeft(nameBox).dx, 0.1),
    );
    final typeDrop = find.byType(WebDropdown<String>).first;
    expect(
      tester.getTopLeft(find.text('类型')).dx,
      closeTo(tester.getTopLeft(typeDrop).dx, 0.1),
    );
    expect(tester.getSize(typeDrop).width, 84);
    // 开关50x30, 左边缘与启用表头同线 (开关为50宽Container)
    final switchFinder = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.constraints?.maxWidth == 50 &&
          w.constraints?.maxHeight == 30,
    );
    expect(switchFinder, findsWidgets);
    expect(
      tester.getTopLeft(find.text('启用')).dx,
      closeTo(tester.getTopLeft(switchFinder.first).dx, 0.1),
    );
    // 返回逐级: 编辑页返回回上一级不退出
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('字段名称'), findsNothing);
    // 关于区: 板块标题「关于」+一个关于行, 无 logo、无版本行、无单独检查更新行
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byIcon(Icons.info_outlined), 120);
    expect(find.byType(Image), findsNothing);
    expect(find.text('关于'), findsNWidgets(2));
    expect(find.byIcon(Icons.info_outlined), findsOneWidget);
    expect(find.text('版本'), findsNothing);
    expect(find.text(appVersion), findsNothing);
    expect(find.text('检查更新'), findsNothing);
    expect(find.byIcon(Icons.system_update_outlined), findsNothing);
    // 点关于进关于页 (照 IMChat): hero图标72+名称20/700+版本只在图标下一次,
    // 整卡介绍/检查更新/产品介绍/作者, 无卡内版本行, 无彩色图标
    await tester.ensureVisible(find.text('关于').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.getSize(find.byType(Image)), const Size(72, 72));
    expect(find.text('随心记事本'), findsOneWidget);
    final nameStyle = tester.widget<Text>(find.text('随心记事本')).style!;
    expect(nameStyle.fontSize, 20);
    expect(nameStyle.fontWeight, FontWeight.w700);
    expect(find.text('版本'), findsNothing); // 无卡内版本行
    expect(find.text(appVersion), findsNothing);
    expect(find.text('版本 $appVersion'), findsOneWidget); // 只在图标下一次
    expect(find.textContaining('把账户和记事放在一起管理'), findsOneWidget);
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.byIcon(Icons.language), findsNothing);
    expect(find.text('产品介绍'), findsOneWidget);
    expect(find.text('作者：andy'), findsOneWidget);
    // GitHub 地址已挪到产品介绍, 关于页不再有这一行
    expect(find.text('GitHub 地址'), findsNothing);
    expect(find.text('GitHub 开源'), findsNothing);
    expect(find.text('https://github.com/andyzf1001/SuiXinNote'), findsNothing);
    // 产品介绍点开功能介绍页, 返回回关于页
    await tester.tap(find.text('产品介绍'));
    await tester.pumpAndSettle();
    expect(find.text('产品介绍'), findsOneWidget); // 标题栏
    expect(find.text('账户管理'), findsOneWidget);
    expect(find.text('记事本'), findsWidgets);
    expect(find.text('保险柜'), findsOneWidget);
    expect(find.text('加密备份与恢复'), findsOneWidget);
    expect(find.text('GitHub 地址'), findsOneWidget);
    expect(find.text('https://github.com/andyzf1001/SuiXinNote'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('作者：andy'), findsOneWidget);
    // 检查更新行点进版本页: 当前版本+更新说明+检查更新按钮
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('版本更新'), findsOneWidget);
    expect(find.text('当前版本'), findsOneWidget);
    expect(find.text(appVersion), findsOneWidget);
    final curStyle = tester.widget<Text>(find.text(appVersion)).style!;
    expect(curStyle.fontSize, 16);
    expect(curStyle.fontWeight, FontWeight.w700);
    expect(find.text('更新说明'), findsOneWidget);
    expect(find.textContaining('GitHub 地址挪到产品介绍页'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    // 返回逐级: 版本页回关于页, 再回设置主页, 不退出
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('作者：andy'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsNWidgets(2));
  });

  testWidgets('1.0.16 加号永远显示, 长按多选返回先退多选', (tester) async {
    seedStore();
    store.entries = [];
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.add), findsWidgets); // 空数据加号在
    seedStore();
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('谷歌邮箱'));
    await tester.pumpAndSettle();
    expect(find.textContaining('全选'), findsOneWidget);
    expect(find.text('移动到'), findsOneWidget);
    expect(find.text('排序'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsWidgets); // 多选时加号也在
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('全选'), findsNothing); // 返回先退多选不退出
    expect(find.text('谷歌邮箱'), findsOneWidget);
  });

  testWidgets('1.0.16 表格平铺全部展开无类别头', (tester) async {
    seedStore();
    store.settings.listStyle = 'table';
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('谷歌邮箱'), findsOneWidget);
    expect(find.text('一键展开'), findsNothing);
    expect(find.text('全部'), findsNothing);
  });

  testWidgets('1.0.16 记事标题限100, 删选中撤销恢复, 标题正文分离', (tester) async {
    seedStore();
    final e = store.entries.last;
    e.label = '';
    e.body = '正文第一行\n第二行';
    await tester.pumpWidget(
      MaterialApp(
        home: NoteEditPage(entry: e, category: store.categories.last),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    // 标题为空不被正文填充
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, '');
    await tester.enterText(fields.at(0), '题' * 120);
    await tester.pump();
    expect(tester.widget<TextField>(fields.at(0)).controller!.text.length, 100);
    await tester.enterText(fields.at(0), '');
    // 选中正文第一行删除
    final bodyCtl = tester.widget<TextField>(fields.at(1)).controller!;
    bodyCtl.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    expect(bodyCtl.text.contains('正文第一行'), isFalse);
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pump();
    expect(bodyCtl.text.contains('正文第一行'), isTrue);
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, '');
  });

  testWidgets('1.0.18 添加账户引导提示齐全, 红星, 备注72单层蓝框', (tester) async {
    seedStore();
    final cat = store.categories.first;
    cat.name = '谷歌';
    cat.template = [
      TField('账户', 'text', true),
      TField('密码', 'password', true),
      TField('备注', 'longtext', true),
      TField('恢复邮箱', 'text', true),
    ];
    final e = Entry(kind: Kind.account, categoryId: 1, label: '', values: {});
    await tester.pumpWidget(
      MaterialApp(
        home: AccountEditPage(entry: e, category: cat, isNew: true),
      ),
    );
    await tester.pumpAndSettle();
    final hints = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((w) => w.decoration?.hintText)
        .toList();
    expect(hints, ['例如：谷歌主账号', '必填', '点这里输入', '点这里输入', '点这里输入']);
    expect(find.textContaining('*'), findsOneWidget);
    // 备注框 (第4个字段) 恢复原来 72 高, 不与密码框同高
    final fields = find.byType(TextField);
    final remarkBox = find
        .ancestor(of: fields.at(3), matching: find.byType(Container))
        .first;
    expect(tester.getSize(remarkBox).height, 72);
    // 内层输入框各状态无边框, 只留外层一层蓝框 (防双层)
    for (final w in tester.widgetList<TextField>(fields)) {
      expect(w.decoration?.focusedBorder, InputBorder.none);
      expect(w.decoration?.enabledBorder, InputBorder.none);
    }
    // 聚焦蓝色边框: 点标签框后外层容器边框变原蓝色
    await tester.tap(fields.at(0));
    await tester.pumpAndSettle();
    final borders = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.border?.top.color)
        .toList();
    expect(borders, contains(focusBlue));
    // 编辑保存后显示编辑时间: 列表时间用 updatedAt 不是 createdAt
    seedStore();
    final old = DateTime(2026, 1, 1, 10, 0).millisecondsSinceEpoch;
    final edited = DateTime(2026, 12, 27, 19, 45).millisecondsSinceEpoch;
    store.entries.first.createdAt = old;
    store.entries.first.updatedAt = edited;
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    await tester.tap(find.text('一键展开'));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-27 19:45'), findsOneWidget);
    expect(find.text('2026-01-01 10:00'), findsNothing);
  });

  testWidgets('1.0.19 搜索与类别标签固定顶部, 列表滚动不跟跑', (tester) async {
    seedStore();
    // 塞足够多条目让列表可滚动 (账户+记事各 30)
    store.entries = [
      for (var i = 0; i < 30; i++)
        Entry(
          id: 100 + i,
          kind: Kind.account,
          categoryId: 1,
          label: '账户$i',
          values: {'账户': 'a$i@gmail.com', '密码': 'x', '备注': ''},
        ),
      for (var i = 0; i < 30; i++)
        Entry(
          id: 200 + i,
          kind: Kind.note,
          categoryId: 2,
          label: '记事$i',
          body: '正文$i',
        ),
    ];
    store.settings.expandOnOpen = true;
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    // 账户页: 记录搜索框与「全部」标签位置, 拖列表后不变
    final searchBefore = tester.getTopLeft(find.byType(TextField).first);
    final tagBefore = tester.getTopLeft(find.text('全部').first);
    await tester.drag(find.text('账户0'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(TextField).first), searchBefore);
    expect(tester.getTopLeft(find.text('全部').first), tagBefore);
    expect(find.text('账户0'), findsNothing); // 列表确实滚走了
    // 记事本页同样固定
    await tester.tap(find.text('记事本').last);
    await tester.pumpAndSettle();
    final noteSearchBefore = tester.getTopLeft(find.byType(TextField).last);
    final noteTagBefore = tester.getTopLeft(find.text('全部').last);
    await tester.drag(find.text('记事0'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(TextField).last), noteSearchBefore);
    expect(tester.getTopLeft(find.text('全部').last), noteTagBefore);
  });

  testWidgets('1.0.21 全部标签带总数, 间距照抄网页版', (tester) async {
    seedStore();
    store.categories.addAll([
      Category(
        id: 3,
        kind: Kind.account,
        name: '谷歌',
        template: defaultTemplate(),
      ),
      Category(id: 4, kind: Kind.note, name: '工作'),
    ]);
    store.entries.addAll([
      Entry(
        id: 3,
        kind: Kind.account,
        categoryId: 3,
        label: '谷歌2',
        values: {'账户': 'b@gmail.com'},
      ),
      Entry(
        id: 4,
        kind: Kind.account,
        categoryId: 3,
        label: '谷歌3',
        values: {'账户': 'c@gmail.com'},
      ),
      // 回收站/保险柜不计入全部总数
      Entry(
        id: 5,
        kind: Kind.account,
        categoryId: 1,
        label: '已删',
        deletedAt: 1,
      ),
      Entry(
        id: 6,
        kind: Kind.account,
        categoryId: 1,
        label: '柜里',
        inVault: true,
      ),
      Entry(id: 7, kind: Kind.note, categoryId: 4, label: '工作记事', body: 'x'),
      Entry(
        id: 8,
        kind: Kind.note,
        categoryId: 2,
        label: '柜里记事',
        inVault: true,
      ),
    ]);
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();

    void checkPage(String totalText, String catText) {
      final all = find.text('全部').first;
      // 全部标签同行带总数 (账户3 / 记事2, 不含回收站保险柜)
      final tagRow = find.ancestor(of: all, matching: find.byType(Row)).first;
      expect(
        find.descendant(of: tagRow, matching: find.text(totalText)),
        findsOneWidget,
      );
      final searchRect = tester.getRect(find.byType(TextField).first);
      final tagCenter = tester.getCenter(all);
      // 照抄网页版: 标签高30行高36居中, 搜索底->全部标签顶 11
      expect(tagCenter.dy - 15 - searchRect.bottom, closeTo(11, 0.1));
      // 首个类别卡高46 (默认行): 全部标签底 -> 卡顶 11
      final cardCenter = tester.getCenter(find.textContaining('默认').at(1));
      expect(cardCenter.dy - 23 - (tagCenter.dy + 15), closeTo(11, 0.1));
      // 全部与类别标签同高30且顶/底同线: 文字中心同高 (2026-12-28 修1dp错位)
      final catCenter = tester.getCenter(find.text(catText).first);
      expect(catCenter.dy, closeTo(tagCenter.dy, 0.1));
    }

    checkPage('3', '谷歌'); // 账户页
    await tester.tap(find.text('记事本').last);
    await tester.pumpAndSettle();
    checkPage('2', '工作'); // 记事本页
  });
}
