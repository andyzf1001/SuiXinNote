import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'core.dart';
import 'l10n.dart';

final store = Store();

/// 设置页版本号与 pubspec 同步 (1.0.14+15), 不要写死旧版
const appVersion = '1.0.31';

/// GitHub 地址 (产品介绍页底部, 与网页版一致)
const githubUrl = 'https://github.com/andyzf1001/SuiXinNote';

/// 介绍页地址 (产品介绍页底部, 与网页版一致)
const introUrl = 'https://suixinnote.andyzf2018.ipv64.net/';

/// 检查更新走国内源 (主人定, 不走 GitHub 直连): Instabox 8003 端口
/// https://8003-...instabox.tech/version.json + 同目录 APK, 国内可开
const updateBaseUrl = 'https://8003-agq2wptml5xfnwp63fiqovdu6m.instabox.tech';
const updateApiUrl = '$updateBaseUrl/version.json';


/// 当前版本更新说明 (照 IMChat 版本页: 进页先看当前版本说明)
const currentReleaseNotes =
    '1. GitHub 地址挪到产品介绍页底部，点开直达仓库。\n'
    '2. 产品介绍页底部加上介绍页地址，点开直达网页介绍。\n'
    '3. 修复升级返回后停止：从安装权限或安装器返回后，自动继续安装已下载的更新包，不用再点。\n'
    '4. 修复回收站未展开时就显示「清空回收站」：点开回收站后，清空按钮才出现在条目下方。\n'
    '5. 顶部「全部」与类别标签上下对齐，同高同线。\n'
    '6. 保险柜行只显示名称和数量，去掉锁定提示文字。';

/// 版本号比较: 去掉 v 前缀与 -后缀/+构建号, 按段比数字 (1.0.23 > 1.0.22)
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split(RegExp(r'[-+]'))
      .first
      .split('.')
      .map((e) => int.tryParse(e) ?? 0)
      .toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < pa.length || i < pb.length; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// 解析国内源 version.json: {version, notes, apk, url}
/// url 可为绝对地址或相对文件名 (相对则拼 updateBaseUrl)
({String tag, String url, String notes, String assetName, bool isApk})?
parseLatestRelease(Object? json) {
  if (json is! Map) return null;
  final tag = ((json['version'] ?? json['tag_name']) as String?)?.trim() ?? '';
  if (tag.isEmpty) return null;
  final notes = ((json['notes'] ?? json['body']) as String?)?.trim() ?? '';
  var assetName = (json['apk'] as String?)?.trim() ?? '';
  var url = (json['url'] as String?)?.trim() ?? '';
  if (url.isEmpty && assetName.isNotEmpty) url = assetName;
  if (url.isEmpty) return null;
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = '$updateBaseUrl/${url.replaceFirst(RegExp(r'^/'), '')}';
  }
  if (assetName.isEmpty) assetName = url.split('/').last;
  final isApk = url.toLowerCase().endsWith('.apk');
  return (tag: tag, url: url, notes: notes, assetName: assetName, isApk: isApk);
}

/// 更新包落盘文件名: 用附件名 (只留文件名部分), 没有附件名按版本拼
String updateApkFileName(String tag, String assetName) {
  final base = assetName.split('/').last.split('\\').last.trim();
  if (base.toLowerCase().endsWith('.apk') && base.length > 4) return base;
  final v = tag.trim().replaceFirst(RegExp(r'^[vV]'), '');
  return 'SuiXinNote.Android.V$v.apk';
}

/// 聚焦边框原蓝色细线 (主题蓝, 与网页版一致): 选中文本框外层蓝边
const focusBlue = Color(0xFF0F56C2);

// 页内二级状态 (底部菜单顺序页/搜索焦点/排序模式) 的返回处理注册表:
// Home 收到系统返回时先问各页, 谁处理了谁返回 true, 都没处理才走双击退出。
// 这样二级菜单返回只回上一级, 不会直接退出软件。
final backHandlers = <bool Function()>[];

/// 长按 380ms (网页版), 微动容忍由 recognizer 默认 slop 处理
class FastLongPress extends StatelessWidget {
  final VoidCallback? onLongPress;
  final Widget child;
  const FastLongPress({
    super.key,
    required this.onLongPress,
    required this.child,
  });
  @override
  Widget build(BuildContext context) {
    if (onLongPress == null) return child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                duration: const Duration(milliseconds: 380),
              ),
              (r) => r.onLongPress = onLongPress,
            ),
      },
      child: child,
    );
  }
}

List<TextInputFormatter> maxLen(int n) => [LengthLimitingTextInputFormatter(n)];

S get s {
  var lang = store.settings.language;
  if (lang == 'system') {
    final sys = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    lang = ['zh', 'en', 'ja'].contains(sys) ? sys : 'zh';
  }
  return S(lang);
}

class Pal {
  final Color menuBg, menuTx, fabBg, bg, card, text, sub, border;
  const Pal(
    this.menuBg,
    this.menuTx,
    this.fabBg,
    this.bg,
    this.card,
    this.text,
    this.sub,
    this.border,
  );
}

Pal pal(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final st = store.settings;
  Color menuBg, menuTx, fabBg;
  if (st.menuKey == 'custom' && st.menuCustom != null) {
    menuBg = Color(st.menuCustom!);
    menuTx = menuBg.computeLuminance() > 0.5
        ? const Color(0xFF1A1D21)
        : Colors.white;
    fabBg = Color.lerp(menuBg, Colors.black, 0.35)!;
  } else {
    final p = menuPresets.firstWhere(
      (e) => e.key == st.menuKey,
      orElse: () => menuPresets.first,
    );
    menuBg = dark ? p.bgDark : p.bg;
    menuTx = dark ? p.txDark : p.tx;
    fabBg = dark ? p.fabBgDark : p.fabBg;
  }
  Color bg;
  if (st.bgKey == 'custom' && st.bgCustom != null) {
    bg = Color(st.bgCustom!);
    if (dark) bg = Color.lerp(bg, Colors.black, 0.75)!;
  } else {
    final pair = bgPresets[st.bgKey] ?? bgPresets['default']!;
    bg = dark ? pair.$2 : pair.$1;
  }
  return Pal(
    menuBg,
    menuTx,
    fabBg,
    bg,
    dark ? const Color(0xFF1E2126) : Colors.white,
    dark ? const Color(0xFFE8EAED) : const Color(0xFF1A1D21),
    dark ? const Color(0xFF9AA0A6) : const Color(0xFF6B7280),
    dark ? const Color(0xFF33373E) : const Color(0xFFE3E6EA),
  );
}

bool get tableList => store.settings.listStyle == 'table';

// 列表样式 (设置「列表样式」, 默认卡片): 卡片=每行独立边框圆角10、行间8;
// 表格=一行一行连成整块, 外边框+行间分隔线、无间隙, 只整块四角圆角10 (网页版整齐划一)。
// index/count 是该行在所属整块中的位置 (账户类别块含标题+条目, 设置分组只算行,
// 板块标题不参与)。表格首行保留上间距8, 其余行无间距。
EdgeInsets listRowMargin(int index) =>
    EdgeInsets.only(top: (!tableList || index == 0) ? 8 : 0);

BoxDecoration listRowDecoration(
  Pal p, {
  Color? color,
  int index = 0,
  int count = 1,
  List<BoxShadow>? boxShadow,
}) {
  final side = BorderSide(color: p.border);
  if (!tableList) {
    return BoxDecoration(
      color: color ?? p.card,
      border: Border.all(color: p.border),
      borderRadius: BorderRadius.circular(10),
      boxShadow: boxShadow,
    );
  }
  return BoxDecoration(
    color: color ?? p.card,
    border: Border(
      left: side,
      right: side,
      top: index == 0 ? side : BorderSide.none,
      bottom: side,
    ),
    borderRadius: BorderRadius.vertical(
      top: index == 0 ? const Radius.circular(10) : Radius.zero,
      bottom: index == count - 1 ? const Radius.circular(10) : Radius.zero,
    ),
    boxShadow: boxShadow,
  );
}

// 设置分组/显示设置行在整块中的位置, 由 _group 注入 (板块标题不参与)
class _RowPos extends InheritedWidget {
  final int index;
  final int count;
  const _RowPos({
    required this.index,
    required this.count,
    required super.child,
  });
  static (int, int) of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<_RowPos>();
    return w == null ? (0, 1) : (w.index, w.count);
  }

  @override
  bool updateShouldNotify(_RowPos old) =>
      index != old.index || count != old.count;
}

// 网页版展开箭头: 13x13 实心右三角, 展开旋转90度
// 名称 + 裸数字计数 (无括号, 数字小号灰字 600, 与网页版一致)
Widget countText(
  String name,
  int count, {
  required Color color,
  required Color countColor,
  double fontSize = 14,
  bool paren = false, // 左上角标题 名称(数字)
}) => Text.rich(
  TextSpan(
    children: [
      TextSpan(text: name),
      TextSpan(
        text: paren ? '($count)' : '  $count',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: countColor,
        ),
      ),
    ],
  ),
  style: TextStyle(fontSize: fontSize, color: color),
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
);

Widget chevIcon(bool expanded, Color color) => AnimatedRotation(
  turns: expanded ? 0.25 : 0,
  duration: const Duration(milliseconds: 150),
  child: Icon(Icons.play_arrow, size: 13, color: color),
);

/// 页面自有下拉 (网页版): 不用原生大字弹窗。触发框与同行输入框同高36、
/// 同字体14/400、同左内距10; 选项统一40高、14/400不加粗、选中对勾高亮、
/// 菜单上下内边距各4。点外/系统返回先收下拉 (PopupMenu 路由), 不跳级退出。
class WebDropdown<T> extends StatelessWidget {
  final Pal p;
  final T? value;
  final String label;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  const WebDropdown({
    super.key,
    required this.p,
    required this.value,
    required this.label,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final dark = p.card.computeLuminance() < 0.5;
    return PopupMenuButton<T>(
      padding: const EdgeInsets.symmetric(vertical: 4),
      color: p.card,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: p.border),
      ),
      constraints: const BoxConstraints(minWidth: 160),
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final o in options)
          PopupMenuItem<T>(
            value: o.$1,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: o.$1 == value
                      ? Icon(Icons.check, size: 18, color: p.menuTx)
                      : null,
                ),
                Expanded(
                  child: Text(
                    o.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.25,
                      fontWeight: FontWeight.w400,
                      color: o.$1 == value ? p.menuTx : p.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.only(left: 10, right: 6),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF212936) : const Color(0xFFF6F8FB),
          border: Border.all(color: p.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.25,
                  fontWeight: FontWeight.w400,
                  color: p.text,
                ),
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 20, color: p.sub),
          ],
        ),
      ),
    );
  }
}

/// 三点等弹出菜单项统一: 40高、14/400不加粗 (网页版菜单间距一致)
PopupMenuItem<String> webMenuItem(Pal p, String value, String label) =>
    PopupMenuItem<String>(
      value: value,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          height: 1.25,
          fontWeight: FontWeight.w400,
          color: p.text,
        ),
      ),
    );

// 网页版开关: 设置 50x30 钮24; 编辑页小一号 46x28 钮22
Widget webSwitch(
  Pal p,
  bool value,
  ValueChanged<bool> onChanged, {
  bool small = false,
}) {
  final dark = p.card.computeLuminance() < 0.5;
  final w = small ? 46.0 : 50.0, h = small ? 28.0 : 30.0;
  final knob = small ? 22.0 : 24.0;
  return GestureDetector(
    onTap: () => onChanged(!value),
    child: Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: value
            ? p.menuBg
            : (dark ? const Color(0xFF33373E) : const Color(0xFFE8ECF2)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: knob,
          height: knob,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: value ? p.menuTx : Colors.white,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 3,
                offset: const Offset(0, 1),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String fmtTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

Future<bool> confirmDlg(BuildContext context, String text) async {
  final p = pal(context);
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: p.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      content: Text(text, style: TextStyle(fontSize: 14, color: p.text)),
      actions: [
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(c, false),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: BorderSide(color: p.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    s.t('cancel'),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: p.text,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(c, true),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: BorderSide(color: p.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    s.t('confirm'),
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: Color(0xFFD32F2F),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  return r ?? false;
}

/// 是否保存弹窗 (网页版): 确认保存为默认按钮
Future<String?> savePromptDlg(BuildContext context, String hint) async {
  final p = pal(context);
  Widget btn(String label, String value, {bool primary = false}) => Expanded(
    child: SizedBox(
      height: 44,
      child: OutlinedButton(
        autofocus: primary,
        onPressed: () => Navigator.pop(context, value),
        style: OutlinedButton.styleFrom(
          // 默认左右内边距太大, 大字体下四字按钮被挤换行: 收紧+单行缩放
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(0, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: Colors.transparent,
          side: BorderSide(color: primary ? p.menuTx : p.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: primary ? p.menuTx : p.text,
            ),
          ),
        ),
      ),
    ),
  );
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: p.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      title: Text(
        s.t('saveQuestion'),
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: p.text,
        ),
      ),
      content: Text(hint, style: TextStyle(fontSize: 14, color: p.sub)),
      actions: [
        Row(
          children: [
            btn(s.t('discardSave'), 'discard'),
            const SizedBox(width: 8),
            btn(s.t('continueEdit'), 'continue'),
            const SizedBox(width: 8),
            btn(s.t('confirmSave'), 'save', primary: true),
          ],
        ),
      ],
    ),
  );
}

/// 右上角保存图标: 平时灰色, 有未保存修改菜单色高亮+红点
Widget saveIconBtn(Pal p, bool dirty, VoidCallback onTap) => Stack(
  clipBehavior: Clip.none,
  children: [
    IconButton(
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 42, height: 42),
      icon: Icon(
        Icons.save_outlined,
        size: 23,
        color: dirty ? p.menuTx : p.sub,
      ),
      onPressed: onTap,
    ),
    if (dirty)
      const Positioned(
        right: 7,
        top: 7,
        child: SizedBox(
          width: 7,
          height: 7,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color(0xFFD32F2F),
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
  ],
);

void toast(BuildContext context, String msg, {int seconds = 1}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(msg),
      duration: Duration(seconds: seconds),
    ),
  );
}

/// 用系统浏览器打开外部链接 (产品介绍页 GitHub 地址); 打不开则复制地址兜底
Future<void> openExternalUrl(BuildContext context, String url) async {
  try {
    await _exportChannel.invokeMethod<String>('openUrl', {'url': url});
  } catch (_) {
    if (context.mounted) await copyText(context, url);
  }
}

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, s.t('copied'));
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.init();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final st = store.settings;
        ThemeData theme(Brightness b) {
          final dark = b == Brightness.dark;
          final pair = bgPresets[st.bgKey] ?? bgPresets['default']!;
          var bg = dark ? pair.$2 : pair.$1;
          if (st.bgKey == 'custom' && st.bgCustom != null) {
            bg = Color(st.bgCustom!);
            if (dark) bg = Color.lerp(bg, Colors.black, 0.75)!;
          }
          return ThemeData(
            brightness: b,
            scaffoldBackgroundColor: bg,
            useMaterial3: true,
            // 整齐划一字档 (网页版): 标题16/700、正文14/400不加粗、
            // 副行11.5/400、字段名14/600; 行高列表1.25/字段名1.3/提示1.6
            textTheme: const TextTheme(
              titleMedium: TextStyle(
                fontSize: 16,
                height: 1.25,
                fontWeight: FontWeight.w700,
              ),
              bodyMedium: TextStyle(
                fontSize: 14,
                height: 1.25,
                fontWeight: FontWeight.w400,
              ),
              bodySmall: TextStyle(
                fontSize: 11.5,
                height: 1.25,
                fontWeight: FontWeight.w400,
              ),
              labelLarge: TextStyle(
                fontSize: 14,
                height: 1.3,
                fontWeight: FontWeight.w600,
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: focusBlue, width: 1),
              ),
            ),
            popupMenuTheme: const PopupMenuThemeData(
              textStyle: TextStyle(
                fontSize: 14,
                height: 1.25,
                fontWeight: FontWeight.w400,
              ),
            ),
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF0F56C2),
              brightness: b,
            ),
          );
        }

        return MaterialApp(
          title: s.t('appName'),
          debugShowCheckedModeBanner: false,
          theme: theme(Brightness.light),
          darkTheme: theme(Brightness.dark),
          themeMode: switch (st.themeMode) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(st.fontScale)),
            child: child!,
          ),
          home: const Home(),
        );
      },
    );
  }
}

typedef ActionItem = ({
  IconData icon,
  String label,
  VoidCallback onTap,
  bool? keepOpen,
  Color? color,
  Widget? iconWidget,
});

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  String tabKey = 'account'; // 按身份记选中页, 前两 tab 调序不串页

  @override
  void initState() {
    super.initState();
    // 底部顺序等设置变化要立即反映到导航 (此前 Home 不监听, 调序没反应)
    store.addListener(_onStore);
  }

  @override
  void dispose() {
    store.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  List<ActionItem>? actionBar;
  DateTime? _lastBackAt; // 主界面双击返回退出计时

  // 系统返回统一处理: 长按操作栏 -> 页内二级状态 (顺序页/搜索/排序)
  // -> 主界面第一次提示、2 秒内第二次才退出软件
  void _handleBack() {
    if (actionBar != null) {
      hideActions();
      return;
    }
    for (final h in List.of(backHandlers)) {
      if (h()) return;
    }
    final now = DateTime.now();
    if (_lastBackAt != null &&
        now.difference(_lastBackAt!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
    } else {
      _lastBackAt = now;
      toast(context, s.t('pressBackAgainExit'), seconds: 2);
    }
  }

  List<String> get order => store.settings.bottomOrder;

  void showActions(List<ActionItem> items) => setState(() => actionBar = items);
  void hideActions() {
    if (actionBar != null) setState(() => actionBar = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final pages = <String, Widget>{
      'account': KindPage(
        key: const ValueKey('account'),
        kind: Kind.account,
        active: tabKey == 'account',
        onActions: showActions,
        onHideActions: hideActions,
      ),
      'note': KindPage(
        key: const ValueKey('note'),
        kind: Kind.note,
        active: tabKey == 'note',
        onActions: showActions,
        onHideActions: hideActions,
      ),
      'categories': CategoriesPage(onActions: showActions),
      'settings': SettingsPage(active: tabKey == 'settings'),
    };
    final tabs = <String, (IconData, String)>{
      'account': (Icons.badge_outlined, s.t('accounts')),
      'note': (Icons.bookmark_border, s.t('notes')),
      'categories': (Icons.layers_outlined, s.t('categories')),
      'settings': (Icons.settings_outlined, s.t('settings')),
    };
    return PopScope(
      canPop: false, // 返回统一走 _handleBack, 不直接退出
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: IndexedStack(
            index: order.indexOf(tabKey),
            children: [for (final k in order) pages[k]!],
          ),
        ),
        bottomNavigationBar: actionBar != null
            ? Container(
                height: 54 + MediaQuery.of(context).padding.bottom,
                decoration: BoxDecoration(
                  color: p.card,
                  border: Border(top: BorderSide(color: p.border)),
                ),
                child: Row(
                  children: [
                    for (final a in actionBar!)
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            if (a.keepOpen != true) hideActions();
                            a.onTap();
                          },
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              a.iconWidget ??
                                  Icon(
                                    a.icon,
                                    size: 23,
                                    color: a.color ?? p.text,
                                  ),
                              const SizedBox(height: 2),
                              Text(
                                a.label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: a.color ?? p.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              )
            : Container(
                decoration: BoxDecoration(
                  color: p.card,
                  border: Border(top: BorderSide(color: p.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 54, // 网页版整栏55=顶线1+项46+上下margin4
                    child: Row(
                      children: [
                        for (var i = 0; i < order.length; i++)
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                // 切页移除搜索焦点收键盘
                                FocusManager.instance.primaryFocus?.unfocus();
                                setState(() {
                                  tabKey = order[i];
                                  store.vaultUnlocked = false; // 切页保险柜重新锁定
                                });
                              },
                              child: Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      tabs[order[i]]!.$1,
                                      size: 22,
                                      color: tabKey == order[i]
                                          ? (store.settings.menuKey == 'custom'
                                                ? p.fabBg
                                                : (menuPresets
                                                              .firstWhere(
                                                                (e) =>
                                                                    e.key ==
                                                                    store
                                                                        .settings
                                                                        .menuKey,
                                                                orElse: () =>
                                                                    menuPresets
                                                                        .first,
                                                              )
                                                              .tx ==
                                                          Colors.white
                                                      ? p.menuBg
                                                      : p.menuTx))
                                          : p.sub,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      tabs[order[i]]!.$2,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: tabKey == order[i]
                                            ? (menuPresets
                                                          .firstWhere(
                                                            (e) =>
                                                                e.key ==
                                                                store
                                                                    .settings
                                                                    .menuKey,
                                                            orElse: () =>
                                                                menuPresets
                                                                    .first,
                                                          )
                                                          .tx ==
                                                      Colors.white
                                                  ? p.menuBg
                                                  : p.menuTx)
                                            : p.sub,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

// 展开详情顶部虚线 (网页版)
class _DashedLine extends CustomPainter {
  final Color color;
  const _DashedLine(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    var x = 0.0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, 0), Offset(x + 4, 0), paint);
      x += 7;
    }
  }

  @override
  bool shouldRepaint(_DashedLine old) => old.color != color;
}

// ---------------- 账户 / 记事本列表页 ----------------
class KindPage extends StatefulWidget {
  final Kind kind;
  final bool active; // 当前底部页, 切回来时按「打开时展开」设置应用
  final void Function(List<ActionItem>) onActions;
  final VoidCallback onHideActions;
  const KindPage({
    super.key,
    required this.kind,
    this.active = true,
    required this.onActions,
    required this.onHideActions,
  });
  @override
  State<KindPage> createState() => _KindPageState();
}

class _KindPageState extends State<KindPage> {
  int? selectedCat; // null = 全部
  final expandedCats = <int>{};
  final expandedEntries = <int>{};
  final revealed = <int>{}; // 密码不可见时临时看
  String query = '';
  int? sortCat;
  bool sortCatsMode = false;
  int? multiCat;
  final multiSelected = <int>{};
  int? highlightId;
  final searchCtl = TextEditingController();
  final searchFocus = FocusNode();
  final searchKey = GlobalKey();
  bool? _lastExpandOnOpen; // 设置开关变化时重新应用展开/收起
  final _knownCatIds = <int>{}; // 已见类别, 新类别按设置决定展开

  @override
  void initState() {
    super.initState();
    searchFocus.addListener(_onSearchFocus);
    backHandlers.add(_handleBack);
    _applyExpandSetting();
  }

  // 页内二级状态返回: 搜索聚焦先失焦收键盘, 排序模式先退出排序, 都不退出软件
  bool _handleBack() {
    if (!widget.active) return false;
    if (searchFocus.hasFocus) {
      searchFocus.unfocus();
      return true;
    }
    if (multiCat != null) {
      _exitMulti();
      return true;
    }
    if (sortCat != null || sortCatsMode) {
      setState(() {
        sortCat = null;
        sortCatsMode = false;
      });
      return true;
    }
    return false;
  }

  @override
  void didUpdateWidget(KindPage old) {
    super.didUpdateWidget(old);
    // 切页回来按设置走: 开=类别展开, 关=只看类别标题
    if (widget.active && !old.active) _applyExpandSetting();
  }

  @override
  void dispose() {
    backHandlers.remove(_handleBack);
    searchFocus.removeListener(_onSearchFocus);
    searchFocus.dispose();
    searchCtl.dispose();
    super.dispose();
  }

  void _onSearchFocus() {
    if (mounted) setState(() {}); // 返回拦截随焦点状态更新
  }

  // 「打开时展开类别列表」: 开=类别标题展开露出条目 (回收站/保险柜仍收起,
  // 不绕过解锁); 关=全部收起只看类别标题。手动展开/收起在下次切页/切类别/
  // 开关变化前保留。
  void _applyExpandSetting() {
    _lastExpandOnOpen = store.settings.expandOnOpen;
    final cats = store.catsOf(kind);
    _knownCatIds
      ..clear()
      ..addAll(cats.map((c) => c.id).whereType<int>());
    expandedEntries.clear();
    if (store.settings.expandOnOpen) {
      expandedCats
        ..clear()
        ..addAll(_knownCatIds); // 不含回收站(-999)/保险柜(-998)
    } else {
      expandedCats.clear();
    }
  }

  Kind get kind => widget.kind;
  bool get isAccount => kind == Kind.account;

  void _swipeCategory(bool next) {
    final cats = store.catsOf(kind);
    final ids = <int?>[null, ...cats.map((c) => c.id)];
    final i = ids.indexOf(selectedCat);
    final j = next ? i + 1 : i - 1;
    if (j < 0 || j >= ids.length) return;
    setState(() {
      selectedCat = ids[j];
      sortCat = null;
      _applyExpandSetting(); // 切类别按设置走
    });
  }

  Future<void> _addFlow() async {
    final cats = store.catsOf(kind);
    if (cats.isEmpty) {
      toast(context, s.t(isAccount ? 'noCategory' : 'noNoteCategory'));
      return;
    }
    // 网页版: 只有一个类别 / 已选具体类别时照样弹选类别弹窗
    final chosen = await _chooseCategory(cats);
    if (chosen == null || !mounted) return;
    final e = Entry(
      kind: kind,
      categoryId: chosen.id,
      sortOrder: store.entriesIn(chosen.id, kind).length,
    );
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => isAccount
            ? AccountEditPage(entry: e, category: chosen, isNew: true)
            : NoteEditPage(entry: e, category: chosen, isNew: true),
      ),
    );
    setState(() {});
  }

  // 添加选类别弹窗, 与网页版一模一样: 贴底白卡上圆角18, 标题+说明,
  // 类别行48名称左/条数右无图标箭头, 行间分隔线, 整行取消按钮
  Future<Category?> _chooseCategory(
    List<Category> cats, {
    String? title,
    String? hint,
  }) {
    final p = pal(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.of(context).size;
    // 不用 Flexible: 否则贴底弹窗被撑到 maxHeight(86%)显得太高, 与网页版不符
    Widget content(BuildContext c) => SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          18,
          18,
          18 + MediaQuery.of(c).padding.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                title ?? s.t('chooseCategory'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: p.text,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                hint ??
                    s.t(
                      isAccount
                          ? 'chooseCategoryHintAccount'
                          : 'chooseCategoryHintNote',
                    ),
                style: TextStyle(fontSize: 14, height: 1.6, color: p.sub),
              ),
            ),
            const SizedBox(height: 14),
            Column(
              children: [
                for (var i = 0; i < cats.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.border),
                  InkWell(
                    onTap: () => Navigator.pop(c, cats[i]),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.catName(cats[i].name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: p.text,
                              ),
                            ),
                          ),
                          Text(
                            s
                                .t('itemsCount')
                                .replaceAll(
                                  '{n}',
                                  '${store.entriesIn(cats[i].id, kind).length}',
                                ),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: p.sub,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 20),
            InkWell(
              onTap: () => Navigator.pop(c),
              child: Container(
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xFF212936)
                      : const Color(0xFFF6F8FB),
                  border: Border.all(color: p.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  s.t('cancel'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final bg = dark ? const Color(0xFF1A2029) : Colors.white;
    if (size.width >= 700) {
      // 网页版宽屏居中对话框 480 宽四角圆角18
      return showDialog<Category>(
        context: context,
        barrierColor: const Color(0x730A101A),
        builder: (c) => Dialog(
          backgroundColor: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: SizedBox(
            width: 480,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.height * 0.86),
              child: content(c),
            ),
          ),
        ),
      );
    }
    return showModalBottomSheet<Category>(
      context: context,
      isScrollControlled: true,
      barrierColor: const Color(0x730A101A),
      backgroundColor: bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      constraints: BoxConstraints(maxHeight: size.height * 0.86),
      builder: content,
    );
  }

  void _exitMulti() {
    setState(() {
      multiCat = null;
      multiSelected.clear();
      highlightId = null;
    });
    widget.onHideActions();
  }

  void _showMultiBar() {
    final catId = multiCat!;
    final items = store.entriesIn(catId, kind);
    final allOn = items.isNotEmpty && multiSelected.length == items.length;
    final p = pal(context);
    widget.onActions([
      (
        icon: Icons.circle_outlined,
        label: '${s.t('selectAll')} ${multiSelected.length}',
        keepOpen: true,
        color: null,
        iconWidget: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: allOn ? Colors.black : Colors.transparent,
            border: Border.all(color: Colors.black, width: 1.6),
          ),
          child: allOn
              ? const Icon(Icons.check, size: 13, color: Colors.white)
              : null,
        ),
        onTap: () {
          setState(() {
            if (allOn) {
              multiSelected.clear();
            } else {
              multiSelected
                ..clear()
                ..addAll(items.map((e) => e.id!));
            }
          });
          _showMultiBar();
        },
      ),
      (
        icon: Icons.drive_file_move_outline,
        label: s.t('moveTo'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () async {
          if (multiSelected.isEmpty) return;
          final cats = store.catsOf(kind).where((c) => c.id != catId).toList();
          final chosen = await _chooseCategory(
            cats,
            title: s.t('moveTo'),
            hint: s.t('moveToHint'),
          );
          if (chosen == null) {
            if (mounted) _showMultiBar();
            return;
          }
          final sel = items.where((e) => multiSelected.contains(e.id)).toList();
          var base = store.entriesIn(chosen.id, kind).length;
          for (final e in sel) {
            e.categoryId = chosen.id;
            e.sortOrder = base++;
            await store.saveEntry(e);
          }
          _exitMulti();
        },
      ),
      (
        icon: Icons.swap_vert,
        label: s.t('sort'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () => setState(() {
          multiCat = null;
          multiSelected.clear();
          highlightId = null;
          sortCat = catId;
          expandedCats.add(catId);
          expandedEntries.removeWhere((id) => items.any((e) => e.id == id));
        }),
      ),
      (
        icon: Icons.lock_outline,
        label: s.t('moveToVault'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () async {
          final sel = items.where((e) => multiSelected.contains(e.id)).toList();
          for (final e in sel) {
            await store.moveToVault(e);
          }
          if (mounted) toast(context, s.t('movedToVault'));
          _exitMulti();
        },
      ),
      (
        icon: Icons.delete_outline,
        label: s.t('delete'),
        keepOpen: null,
        color: const Color(0xFFD32F2F),
        iconWidget: null,
        onTap: () async {
          if (multiSelected.isEmpty) return;
          if (!await confirmDlg(context, '${s.t('delete')}?')) {
            if (mounted) _showMultiBar();
            return;
          }
          final sel = items.where((e) => multiSelected.contains(e.id)).toList();
          for (final e in sel) {
            await store.trashEntry(e);
          }
          _exitMulti();
        },
      ),
    ]);
    // keep p referenced for future theming
    assert(p.text != Colors.transparent);
  }

  void _entryActions(Entry e) {
    if (!e.inVault) {
      // 长按行直接进多选 (本类别), 被长按行默认勾选, 详情收起
      setState(() {
        multiCat = e.categoryId;
        multiSelected
          ..clear()
          ..add(e.id!);
        highlightId = e.id;

        sortCat = null;
        if (e.categoryId != null) expandedCats.add(e.categoryId!);
        expandedEntries.removeWhere(
          (id) => store.entriesIn(e.categoryId, kind).any((x) => x.id == id),
        );
        if (query.isNotEmpty) {
          query = '';
          searchCtl.clear();
        }
      });
      _showMultiBar();
      return;
    }
    setState(() {
      highlightId = e.id;
    });
    widget.onActions([
      (
        icon: Icons.lock_open_outlined,
        label: s.t('moveOutVault'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () async {
          await store.moveOutVault(e);
          if (mounted) toast(context, s.t('movedOutVault'));
          setState(() {});
        },
      ),
      (
        icon: Icons.delete_outline,
        label: s.t('delete'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () async {
          if (await confirmDlg(context, '${s.t('delete')}?')) {
            await store.trashEntry(e);
            setState(() {});
          }
        },
      ),
    ]);
  }

  void _categoryActions(Category cat) {
    setState(() {
      highlightId = -cat.id!;

      // 类别长按时展开的详情自动收起
      expandedEntries.removeWhere(
        (id) => store.entriesIn(cat.id, kind).any((x) => x.id == id),
      );
    });
    widget.onActions([
      (
        icon: Icons.visibility_outlined,
        label: s.t('previewAll'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PreviewPage(category: cat)),
        ),
      ),
      (
        icon: Icons.edit_note_outlined,
        label: s.t('batchEdit'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => BatchPage(category: cat)),
        ).then((_) => setState(() {})),
      ),
      (
        icon: Icons.swap_vert,
        label: s.t('sort'),
        keepOpen: null,
        color: null,
        iconWidget: null,
        onTap: () => setState(() {
          // 长按类别排序只排类别本身, 类别收起成一行行
          sortCatsMode = true;
          sortCat = null;
          expandedCats.clear();
          expandedEntries.clear();
        }),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final cats = store.catsOf(kind);
        final live = store.liveOf(kind);
        final total = live.length;
        // 类别计数一次算好, 标签行不再每类全表过滤排序 (滑动流畅)
        final catCounts = <int?, int>{};
        for (final e in live) {
          catCounts[e.categoryId] = (catCounts[e.categoryId] ?? 0) + 1;
        }
        if (_lastExpandOnOpen != store.settings.expandOnOpen) {
          _applyExpandSetting(); // 开关刚切换, 立即生效
        } else if (store.settings.expandOnOpen) {
          // 新加类别进来也展开, 手动收起的已知类别不强行重开
          for (final c in cats) {
            if (c.id != null && _knownCatIds.add(c.id!)) {
              expandedCats.add(c.id!);
            }
          }
        } else {
          _knownCatIds.addAll(cats.map((c) => c.id).whereType<int>());
        }
        final showCats =
            store.settings.showCategories && !tableList; // 表格=平铺, 无类别头/标签/一键展开
        final allExpanded =
            cats.isNotEmpty &&
            cats.every((c) => expandedCats.contains(c.id)) &&
            expandedCats.contains(-999) &&
            (!store.vaultUnlocked || expandedCats.contains(-998));
        // 搜索框聚焦时点返回先失焦收键盘留在当前页, 不退出软件 (Home 统一处理);
        // 点搜索框以外 (空白/列表/标签) 移除搜索焦点
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (!searchFocus.hasFocus) return;
            final box =
                searchKey.currentContext?.findRenderObject() as RenderBox?;
            final rect = box == null
                ? null
                : box.localToGlobal(Offset.zero) & box.size;
            if (rect == null || !rect.contains(event.position)) {
              searchFocus.unfocus();
            }
          },
          child: Stack(
            children: [
              // 标题/搜索/类别标签固定顶部, 只有下面 Expanded 列表滚动 (1.0.19)
              Column(
                children: [
                  SizedBox(
                    height: 46,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: Row(
                        children: [
                          countText(
                            isAccount ? s.t('accounts') : s.t('notes'),
                            total,
                            color: p.text,
                            countColor: p.sub,
                            fontSize: 16,
                            paren: true,
                          ),
                          const Spacer(),
                          if (showCats)
                            InkWell(
                              onTap: () => setState(() {
                                if (allExpanded) {
                                  expandedCats.clear();
                                  store.vaultUnlocked = false; // 收起保险柜重新锁定
                                } else {
                                  expandedCats.addAll(cats.map((c) => c.id!));
                                  expandedCats.add(-999); // 回收站
                                  if (store.vaultUnlocked) {
                                    expandedCats.add(-998); // 保险柜 (未解锁不展开)
                                  }
                                }
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: p.menuBg,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Text(
                                  allExpanded
                                      ? s.t('collapseAll')
                                      : s.t('expandAll'),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: p.menuTx,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: SizedBox(
                      height: 46, // 与账户类别/记事本类别按钮同高 (网页版)
                      child: TextField(
                        key: searchKey,
                        controller: searchCtl,
                        focusNode: searchFocus,
                        inputFormatters: maxLen(100),
                        onChanged: (v) => setState(() => query = v.trim()),
                        style: TextStyle(fontSize: 14, color: p.text),
                        decoration: InputDecoration(
                          hintText: isAccount
                              ? s.t('searchAccount')
                              : s.t('searchNote'),
                          hintStyle: TextStyle(fontSize: 14, color: p.sub),
                          prefixIcon: Icon(
                            Icons.search,
                            size: 18,
                            color: p.sub,
                          ),
                          filled: true,
                          fillColor: p.card,
                          contentPadding: EdgeInsets.zero,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: p.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: p.border),
                          ),
                          focusedBorder: const OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                            borderSide: BorderSide(color: focusBlue, width: 1),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 间距: 搜索->标签行 8, 标签行高36, 行->首卡 8
                  // (首卡 margin top 8, 列表 top 0); 全部与类别标签同高30,
                  // 上下各3居中, 顶/底严格同线 (2026-12-28 修 1dp 错位)
                  if (showCats) const SizedBox(height: 8),
                  if (showCats)
                    SizedBox(
                      height: 36,
                      child: Row(
                        children: [
                          // 「全部」固定左带总数, 其余类别横向滚动 (网页版)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 3, 0, 3),
                            child: _tag(
                              p,
                              s.t('all'),
                              count: total,
                              selectedCat == null,
                              () => setState(() {
                                selectedCat = null;
                                _applyExpandSetting();
                              }),
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(0, 3, 2, 3),
                              children: [
                                for (final cat in cats)
                                  _tag(
                                    p,
                                    s.catName(cat.name),
                                    count: catCounts[cat.id] ?? 0,
                                    selectedCat == cat.id,
                                    () => setState(() {
                                      selectedCat = cat.id;
                                      _applyExpandSetting();
                                    }),
                                    onLongPress: () => _categoryActions(cat),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragEnd: showCats
                          ? (d) {
                              final v = d.primaryVelocity ?? 0;
                              if (v < -200) _swipeCategory(true);
                              if (v > 200) _swipeCategory(false);
                            }
                          : null,
                      onTap: () {
                        widget.onHideActions();
                        setState(() {
                          highlightId = null;

                          if (sortCat != null) sortCat = null;
                        });
                      },
                      // 懒构建: 只建可见行, 长列表滑动不卡 (原 ListView 全量建行)
                      child: Builder(
                        builder: (context) {
                          final rows = _listChildren(p, cats, showCats);
                          return ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
                            scrollCacheExtent: const ScrollCacheExtent.pixels(
                              800,
                            ),
                            addAutomaticKeepAlives: false,
                            itemCount: rows.length,
                            itemBuilder: (context, i) => rows[i],
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
              Positioned(
                right: 18,
                bottom: 15,
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: FloatingActionButton(
                    heroTag: 'fab-${kind.name}',
                    backgroundColor: p.fabBg,
                    foregroundColor: Colors.white,
                    shape: const CircleBorder(),
                    onPressed: _addFlow,
                    child: const Icon(Icons.add, size: 28),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tag(
    Pal p,
    String text,
    bool on,
    VoidCallback onTap, {
    int? count,
    VoidCallback? onLongPress,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: FastLongPress(
        onLongPress: onLongPress,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 30,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(
              color: on ? p.menuBg : p.card,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: on ? p.menuBg : p.border),
            ),
            child: count == null
                ? Text(
                    text,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: on ? p.menuTx : p.text,
                    ),
                  )
                : Row(
                    // 顶部类别标签: 格式不改, 数字与文本上下居中对齐
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        text,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1,
                          fontWeight: FontWeight.w600,
                          color: on ? p.menuTx : p.text,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '$count',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1,
                          fontWeight: FontWeight.w600,
                          color: on ? p.menuTx : p.text,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _sortBlock(Pal p, Category cat, List<Entry> items) {
    // 平铺排序范围圈: 主题色边框圈出所属类别, 只能圈内拖 (Reorderable 本类列表)
    final list = ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: (oldI, newI) async {
        final moved = items.removeAt(oldI);
        items.insert(newI, moved);
        await store.reorderEntries(items);
        setState(() {});
      },
      children: [
        for (var i = 0; i < items.length; i++)
          ReorderableDragStartListener(
            key: ValueKey(items[i].id),
            index: i,
            child: _entryRow(
              p,
              items[i],
              i + 1,
              inSort: true,
              index: i,
              count: items.length,
            ),
          ),
      ],
    );
    if (!tableList && store.settings.showCategories) return list;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        border: Border.all(color: p.menuTx, width: 2),
        borderRadius: BorderRadius.circular(12),
        color: p.menuBg.withValues(alpha: 0.25),
      ),
      child: list,
    );
  }

  List<Widget> _listChildren(Pal p, List<Category> cats, bool showCats) {
    final children = <Widget>[];
    if (query.isNotEmpty) {
      final hits = store.liveOf(kind).where((e) => e.matches(query)).toList();
      for (var i = 0; i < hits.length; i++) {
        children.add(
          _entryRow(p, hits[i], i + 1, index: i, count: hits.length),
        );
      }
      children.add(_trashSection(p, filterQuery: true));
      children.add(_vaultSection(p, filterQuery: true));
      return children;
    }
    // 表格=平铺: 每类别内容全部展开到一起; 关显示类别同样平铺
    if (!showCats) {
      final flatCats = selectedCat == null || tableList
          ? cats
          : cats.where((c) => c.id == selectedCat).toList();
      var idx = 0;
      final total = flatCats.fold<int>(
        0,
        (a, c) => a + store.entriesIn(c.id, kind).length,
      );
      for (final c in flatCats) {
        final items = store.entriesIn(c.id, kind);
        if (sortCat == c.id) {
          children.add(_sortBlock(p, c, items));
          idx += items.length;
        } else {
          for (var i = 0; i < items.length; i++) {
            children.add(
              _entryRow(p, items[i], i + 1, index: idx, count: total),
            );
            idx++;
          }
        }
      }
      children.add(_trashSection(p));
      children.add(_vaultSection(p));
      return children;
    }
    final visibleCats =
        (selectedCat == null ? cats : cats.where((c) => c.id == selectedCat))
            .toList();
    if (sortCatsMode) {
      // 只排类别本身, 一行行拖, 带拖动图标
      children.add(
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (oldI, newI) async {
            final all = store.catsOf(kind);
            final moved = visibleCats.removeAt(oldI);
            visibleCats.insert(newI, moved);
            // 以可见顺序写回全量 (筛选时其余保持)
            final ordered = selectedCat == null ? visibleCats : all;
            await store.reorderCategories(kind, ordered);
            setState(() {});
          },
          children: [
            for (var i = 0; i < visibleCats.length; i++)
              ReorderableDragStartListener(
                key: ValueKey(visibleCats[i].id),
                index: i,
                child: Container(
                  height: 46,
                  margin: listRowMargin(i),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: listRowDecoration(
                    p,
                    index: i,
                    count: visibleCats.length,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.drag_handle, size: 18, color: p.sub),
                      const SizedBox(width: 8),
                      Expanded(
                        child: countText(
                          s.catName(visibleCats[i].name),
                          store.entriesIn(visibleCats[i].id, kind).length,
                          color: p.text,
                          countColor: p.sub,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
      children.add(_trashSection(p));
      children.add(_vaultSection(p));
      return children;
    }
    for (final cat in visibleCats) {
      final items = store.entriesIn(cat.id, kind);
      final expanded = expandedCats.contains(cat.id);
      children.add(
        FastLongPress(
          onLongPress: () => _categoryActions(cat),
          child: InkWell(
            onTap: () => setState(() {
              expanded
                  ? expandedCats.remove(cat.id)
                  : expandedCats.add(cat.id!);
            }),
            child: Container(
              height: 46,
              margin: listRowMargin(0),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: listRowDecoration(
                p,
                color: highlightId == -cat.id!
                    ? p.menuBg.withValues(alpha: 0.5)
                    : p.card,
                index: 0,
                count: expanded ? items.length + 1 : 1,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: countText(
                      s.catName(cat.name),
                      items.length,
                      color: p.text,
                      countColor: p.sub,
                    ),
                  ),
                  chevIcon(expanded, p.sub),
                ],
              ),
            ),
          ),
        ),
      );
      if (expanded) {
        if (sortCat == cat.id) {
          children.add(_sortBlock(p, cat, items));
        } else {
          for (var i = 0; i < items.length; i++) {
            children.add(
              _entryRow(
                p,
                items[i],
                i + 1,
                index: i + 1,
                count: items.length + 1,
              ),
            );
          }
        }
      }
    }
    children.add(_trashSection(p));
    children.add(_vaultSection(p));
    return children;
  }

  // 保险柜: 回收站下面, 锁图标+数量, 默认锁定不能直接打开
  Widget _vaultSection(Pal p, {bool filterQuery = false}) {
    final all = store.vaultOf(kind);
    final locked = store.vaultLock.configured && !store.vaultUnlocked;
    final shown = locked
        ? <Entry>[]
        : (filterQuery ? all.where((e) => e.matches(query)).toList() : all);
    if (filterQuery && !locked && shown.isEmpty) return const SizedBox();
    final expanded = !locked && (filterQuery || expandedCats.contains(-998));
    return Column(
      children: [
        InkWell(
          onTap: () async {
            if (locked) {
              if (await ensureVaultUnlocked(context)) {
                expandedCats.add(-998);
                setState(() {});
              }
            } else {
              setState(() {
                if (expandedCats.contains(-998)) {
                  expandedCats.remove(-998);
                  store.vaultUnlocked = false; // 收起重新锁定
                } else {
                  expandedCats.add(-998);
                }
              });
            }
          },
          child: Container(
            height: 46,
            margin: listRowMargin(0),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: listRowDecoration(
              p,
              index: 0,
              count: expanded ? shown.length + 1 : 1,
            ),
            child: Row(
              children: [
                Icon(Icons.lock_outline, size: 16, color: p.menuTx),
                const SizedBox(width: 4),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: s.t('vault')),
                        TextSpan(
                          text: '  ${all.length}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: p.sub,
                          ),
                        ),
                      ],
                    ),
                    style: TextStyle(fontSize: 14, color: p.text),
                  ),
                ),
                chevIcon(expanded, p.sub),
              ],
            ),
          ),
        ),
        if (expanded && shown.isEmpty)
          Container(
            margin: listRowMargin(1),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: listRowDecoration(p, index: 1, count: 2),
            child: Text(
              s.t('vaultEmpty'),
              style: TextStyle(fontSize: 13, color: p.sub),
            ),
          ),
        if (expanded)
          for (var i = 0; i < shown.length; i++)
            _entryRow(
              p,
              shown[i],
              all.indexOf(shown[i]) + 1,
              inVault: true,
              index: i + 1,
              count: shown.length + 1,
            ),
      ],
    );
  }

  Widget _trashSection(Pal p, {bool filterQuery = false}) {
    final allTrash = store.trashOf(kind);
    final trash = filterQuery
        ? allTrash.where((e) => e.matches(query)).toList()
        : allTrash;
    if (filterQuery && trash.isEmpty) return const SizedBox();
    final expanded = filterQuery || expandedCats.contains(-999);
    return Column(
      children: [
        InkWell(
          onTap: () => setState(
            () => expanded ? expandedCats.remove(-999) : expandedCats.add(-999),
          ),
          child: Container(
            height: 46,
            margin: listRowMargin(0),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: listRowDecoration(
              p,
              index: 0,
              count: expanded ? trash.length + (allTrash.isNotEmpty && !filterQuery ? 2 : 1) : 1,
            ),
            child: Row(
              children: [
                Icon(Icons.delete_outline, size: 16, color: p.menuTx),
                const SizedBox(width: 4),
                Expanded(
                  child: countText(
                    s.t('trash'),
                    allTrash.length,
                    color: p.text,
                    countColor: p.sub,
                  ),
                ),
                const SizedBox(width: 8),
                chevIcon(expanded, p.sub),
              ],
            ),
          ),
        ),
        if (expanded)
          for (var i = 0; i < trash.length; i++)
            _entryRow(
              p,
              trash[i],
              allTrash.indexOf(trash[i]) + 1,
              inTrash: true,
              index: i + 1,
              count: trash.length + (allTrash.isNotEmpty && !filterQuery ? 2 : 1),
            ),
        if (expanded && allTrash.isNotEmpty && !filterQuery)
          Container(
            margin: listRowMargin(trash.length + 1),
            padding: const EdgeInsets.all(8),
            decoration: listRowDecoration(
              p,
              index: trash.length + 1,
              count: trash.length + 2,
            ),
            child: InkWell(
              onTap: () async {
                if (await confirmDlg(context, '${s.t('emptyTrash')}?')) {
                  await store.emptyTrash(kind);
                  setState(() {});
                }
              },
              child: Container(
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  border: Border.all(color: const Color(0xFFD32F2F)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  s.t('emptyTrash'),
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFFD32F2F),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _entryRow(
    Pal p,
    Entry e,
    int seq, {
    bool inTrash = false,
    bool inVault = false,
    bool inSort = false,
    int index = 0,
    int count = 1,
  }) {
    final expanded = expandedEntries.contains(e.id);
    String line1, line2;
    if (isAccount) {
      final lines = accountRowLines(e.label, e.accountValue);
      line1 = lines.$1;
      line2 = lines.$2;
    } else {
      line1 = e.label.isEmpty ? e.body.split('\n').firstOrNull ?? '' : e.label;
      line2 = e.body
          .replaceAll(RegExp(r'!\[.*?\]\(data:[^)]+\)'), '[图片]')
          .replaceAll('\n', ' ');
      if (line2 == line1) line2 = '';
    }
    final thumb = isAccount ? null : _firstImage(e.body);
    return Container(
      margin: listRowMargin(index),
      decoration: listRowDecoration(
        p,
        color: highlightId == e.id ? p.menuBg.withValues(alpha: 0.5) : p.card,
        index: index,
        count: count,
      ),
      child: Column(
        children: [
          FastLongPress(
            onLongPress: inTrash || inSort ? null : () => _entryActions(e),
            child: InkWell(
              onTap: () async {
                if (inSort) return;
                if (multiCat != null && !inTrash && !inVault) {
                  if (e.categoryId == multiCat) {
                    setState(
                      () => multiSelected.contains(e.id)
                          ? multiSelected.remove(e.id)
                          : multiSelected.add(e.id!),
                    );
                    _showMultiBar();
                  } else {
                    _exitMulti();
                  }
                  return;
                }
                if (!isAccount && !inTrash && !inVault) {
                  final cat = store.catById(e.categoryId);
                  if (cat != null) {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => NoteEditPage(entry: e, category: cat),
                      ),
                    );
                    setState(() {});
                  }
                  return;
                }
                setState(
                  () => expanded
                      ? expandedEntries.remove(e.id)
                      : expandedEntries.add(e.id!),
                );
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (multiCat != null &&
                        e.categoryId == multiCat &&
                        !inTrash &&
                        !inVault)
                      Padding(
                        padding: const EdgeInsets.only(
                          left: 10,
                          right: 2,
                          top: 1,
                        ),
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: multiSelected.contains(e.id)
                                ? p.menuBg
                                : Colors.transparent,
                            border: Border.all(
                              color: multiSelected.contains(e.id)
                                  ? p.menuTx
                                  : p.sub,
                              width: 1.6,
                            ),
                          ),
                          child: multiSelected.contains(e.id)
                              ? Icon(Icons.check, size: 13, color: p.menuTx)
                              : null,
                        ),
                      ),
                    // 左边统一对齐: 序号左缘与类别标题/回收站/保险柜图标同在 12,
                    // 标签从 30 开始; 高度与第一行同高, 上下平齐
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 3, 0, 3),
                      child: SizedBox(
                        width: 18,
                        height: 17.5,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '$seq',
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.25,
                              fontWeight: FontWeight.w600,
                              color: p.sub,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (e.pinned)
                      Icon(Icons.push_pin, size: 14, color: p.menuTx),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  line1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.25,
                                    color: p.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                fmtTime(e.updatedAt), // 显示最后编辑时间
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.25,
                                  color: p.sub,
                                ),
                              ),
                            ],
                          ),
                          if (line2.isNotEmpty)
                            Text(
                              line2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.25,
                                color: p.sub,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (thumb != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.memory(
                            thumb,
                            width: 44,
                            height: 44,
                            cacheWidth: 132, // 按显示尺寸解码, 不解原图
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    if (inSort)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(Icons.drag_handle, size: 18, color: p.sub),
                      )
                    else if (isAccount || inTrash || inVault)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: chevIcon(expanded, p.sub),
                      ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
          ),
          if (expanded && multiCat == null)
            _detail(p, e, inTrash: inTrash, inVault: inVault),
        ],
      ),
    );
  }

  Uint8List? _firstImage(String body) {
    final m = RegExp(r'data:image/[^;]+;base64,([A-Za-z0-9+/=]+)')
        .firstMatch(body);
    if (m == null) return null;
    try {
      return base64Decode(m.group(1)!);
    } catch (_) {
      return null;
    }
  }

  // 网页版展开详情: 浅灰蓝底 + 顶部虚线, 字段名加粗灰蓝左列, 值靠左,
  // 眼睛/复制右侧成列, 底部编辑/删除两等宽描边按钮 (回收站: 恢复/彻底删除)
  Widget _detail(Pal p, Entry e, {bool inTrash = false, bool inVault = false}) {
    final cat = store.catById(e.categoryId);
    final fields = <TField>[
      ...(cat?.template.where((f) => f.enabled) ??
          e.origTemplate?.where((f) => f.enabled) ??
          defaultTemplate()),
    ];
    // 备注有值但模板里没启用备注字段时也补一行, 不能藏掉已填备注
    if (isAccount &&
        !fields.any((f) => f.name == '备注') &&
        (e.values['备注'] ?? '').trim().isNotEmpty) {
      fields.add(TField('备注', 'text', true));
    }
    final dark = p.card.computeLuminance() < 0.5;
    Widget btn(IconData icon, String label, Color color, VoidCallback onTap) =>
        Expanded(
          child: SizedBox(
            height: 36,
            child: OutlinedButton.icon(
              onPressed: onTap,
              icon: Icon(icon, size: 17, color: color),
              label: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.transparent,
                side: BorderSide(color: color),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF1A2029) : const Color(0xFFF6F8FB),
        borderRadius: BorderRadius.vertical(
          bottom: tableList ? Radius.zero : const Radius.circular(9),
        ),
      ),
      child: Column(
        children: [
          CustomPaint(
            size: const Size(double.infinity, 1),
            painter: _DashedLine(p.border),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 备注始终显示一行 (空值也显示), 其他空字段仍隐藏;
                // else 必须对应 isAccount, 记事正文不能被空字段分支吞掉
                if (isAccount) ...[
                  for (final f in fields)
                    if (f.name == '备注' ||
                        f.type == 'bool' ||
                        (e.values[f.name] ?? '').trim().isNotEmpty)
                      _detailRow(
                        p,
                        s.fieldName(f.name),
                        e.values[f.name] ?? '',
                        f.type == 'password',
                        e,
                        isBool: f.type == 'bool',
                        isLong: f.type == 'longtext',
                      ),
                ] else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: SelectableText(
                      e.body.replaceAll(
                        RegExp(r'!\[.*?\]\(data:[^)]+\)'),
                        '[图片]',
                      ),
                      style: TextStyle(fontSize: 14, color: p.text),
                    ),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (inTrash) ...[
                      btn(
                        Icons.restore_outlined,
                        s.t('restore'),
                        p.menuTx,
                        () async {
                          await store.restoreEntry(e);
                          setState(() {});
                        },
                      ),
                      const SizedBox(width: 10),
                      btn(
                        Icons.delete_outline,
                        s.t('deleteForever'),
                        const Color(0xFFD32F2F),
                        () async {
                          if (await confirmDlg(
                            context,
                            '${s.t('deleteForever')}?',
                          )) {
                            await store.deleteForever(e);
                            setState(() {});
                          }
                        },
                      ),
                    ] else if (inVault) ...[
                      btn(
                        Icons.lock_open_outlined,
                        s.t('moveOutVault'),
                        p.menuTx,
                        () async {
                          expandedEntries.remove(e.id);
                          await store.moveOutVault(e);
                          if (mounted) toast(context, s.t('movedOutVault'));
                          setState(() {});
                        },
                      ),
                      const SizedBox(width: 10),
                      btn(
                        Icons.delete_outline,
                        s.t('delete'),
                        const Color(0xFFD32F2F),
                        () async {
                          if (await confirmDlg(context, '${s.t('delete')}?')) {
                            expandedEntries.remove(e.id);
                            await store.trashEntry(e);
                            setState(() {});
                          }
                        },
                      ),
                    ] else if (isAccount) ...[
                      // 删除在左、编辑在右 (网页版)
                      btn(
                        Icons.delete_outline,
                        s.t('delete'),
                        const Color(0xFFD32F2F),
                        () async {
                          if (await confirmDlg(context, '${s.t('delete')}?')) {
                            expandedEntries.remove(e.id);
                            await store.trashEntry(e);
                            setState(() {});
                          }
                        },
                      ),
                      const SizedBox(width: 10),
                      btn(Icons.edit_outlined, s.t('edit'), p.menuTx, () async {
                        final c = store.catById(e.categoryId);
                        if (c == null) return;
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                AccountEditPage(entry: e, category: c),
                          ),
                        );
                        setState(() {});
                      }),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(
    Pal p,
    String name,
    String value,
    bool isPassword,
    Entry e, {
    bool isBool = false,
    bool isLong = false,
  }) {
    // 眼睛常显 (网页版): 全局可见时眼闭, 点按临时隐藏/显示
    final showPlain =
        !isPassword ||
        (store.settings.passwordVisible != revealed.contains(e.id));
    final dark = p.card.computeLuminance() < 0.5;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 60,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: dark ? const Color(0xFF9FB0C3) : const Color(0xFF5B6B82),
              ),
            ),
          ),
          Expanded(
            child: isBool
                ? Row(
                    children: [
                      Icon(
                        value == '1' ? Icons.check : Icons.close,
                        size: 18,
                        color: value == '1' ? p.menuTx : p.sub,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        value == '1' ? s.t('yes') : s.t('no'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                    ],
                  )
                : Text(
                    isPassword && !showPlain ? '••••••••' : value,
                    // 长文本详情只显示三行, 超出省略 (复制图标仍复制全文);
                    // 其他字段一行, 详情高度整齐
                    maxLines: isLong ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: p.text),
                  ),
          ),
          // 眼睛/复制固定槽位成列 (网页版), 无眼睛留空占位
          SizedBox(
            width: 30,
            child: isPassword
                ? InkWell(
                    onTap: () => setState(
                      () => revealed.contains(e.id)
                          ? revealed.remove(e.id)
                          : revealed.add(e.id!),
                    ),
                    child: Icon(
                      showPlain
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 19,
                      color: p.sub,
                    ),
                  )
                : null,
          ),
          SizedBox(
            width: 30,
            child: value.isEmpty && !isBool
                ? null
                : InkWell(
                    onTap: () => copyText(
                      context,
                      isBool ? (value == '1' ? s.t('yes') : s.t('no')) : value,
                    ),
                    child: Icon(Icons.copy_outlined, size: 18, color: p.sub),
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------------- 账户全屏编辑 ----------------
class AccountEditPage extends StatefulWidget {
  final Entry entry;
  final Category category;
  final bool isNew;
  const AccountEditPage({
    super.key,
    required this.entry,
    required this.category,
    this.isNew = false,
  });
  @override
  State<AccountEditPage> createState() => _AccountEditPageState();
}

class _AcctForm {
  final Entry entry;
  final String carried; // 连续添加带过来的标签, 不算填了内容
  final TextEditingController labelCtl;
  final ctls = <String, TextEditingController>{};
  final bools = <String, bool>{};
  final accountFocus = FocusNode();
  _AcctForm(this.entry, List<TField> fields, {String? label})
    : carried = label ?? '',
      labelCtl = TextEditingController(text: label ?? entry.label) {
    for (final f in fields) {
      if (f.type == 'bool') {
        bools[f.name] = entry.values[f.name] == '1';
      } else {
        ctls[f.name] = TextEditingController(text: entry.values[f.name] ?? '');
      }
    }
  }
}

class _AccountEditPageState extends State<AccountEditPage> {
  // 连续添加同页: 上一个表单留在上面, 新表单加在下面 (网页版), 不跳新页
  final forms = <_AcctForm>[];
  final collapsed = <_AcctForm>{}; // 每条可折叠/展开 (同批量编辑)
  final undoStack = <List<Map<String, String>>>[];
  final redoStack = <List<Map<String, String>>>[];
  bool unsavedAdd = false; // 新加空表单也算未保存, 返回弹是否保存
  final showPw = <String>{};
  String? focusedFieldKey; // 聚焦蓝色边框
  final scrollCtl = ScrollController();

  List<TField> get fields =>
      widget.category.template.where((f) => f.enabled).toList();

  Map<String, String> _snapForm(_AcctForm form) => {
    '__label': form.labelCtl.text,
    '__id': '${form.entry.id ?? ''}',
    '__carried': form.carried,
    for (final f in fields)
      f.name: f.type == 'bool'
          ? (form.bools[f.name] == true ? '1' : '0')
          : form.ctls[f.name]!.text,
  };

  List<Map<String, String>> snapshot() => [
    for (final form in forms) _snapForm(form),
  ];

  void applySnap(List<Map<String, String>> snap) {
    if (snap.length != forms.length) {
      forms.clear();
      for (final m in snap) {
        final id = int.tryParse(m['__id'] ?? '');
        final entry =
            store.entries.where((e) => e.id == id).firstOrNull ??
            Entry(kind: Kind.account, categoryId: widget.category.id);
        final form = _AcctForm(entry, fields, label: m['__carried']);
        form.labelCtl.text = m['__label'] ?? '';
        for (final f in fields) {
          if (f.type == 'bool') {
            form.bools[f.name] = m[f.name] == '1';
          } else {
            form.ctls[f.name]!.text = m[f.name] ?? '';
          }
        }
        forms.add(form);
      }
      // 撤销把减号移除的新加条带回来: 重新算未保存
      unsavedAdd = forms.any((f) => f.entry.id == null);
    } else {
      for (var i = 0; i < forms.length; i++) {
        forms[i].labelCtl.text = snap[i]['__label'] ?? '';
        for (final f in fields) {
          if (f.type == 'bool') {
            forms[i].bools[f.name] = snap[i][f.name] == '1';
          } else {
            forms[i].ctls[f.name]!.text = snap[i][f.name] ?? '';
          }
        }
      }
    }
    setState(() {});
  }

  void pushUndo() {
    undoStack.add(snapshot());
    if (undoStack.length > 50) undoStack.removeAt(0);
    redoStack.clear();
    if (mounted) setState(() {}); // 保存红点/表单头跟随
  }

  @override
  void initState() {
    super.initState();
    forms.add(_AcctForm(widget.entry, fields));
    undoStack.add(snapshot());
  }

  Map<String, String> _valuesOf(_AcctForm form) => {
    ...form.entry.values,
    for (final f in fields)
      f.name: f.type == 'bool'
          ? (form.bools[f.name] == true ? '1' : '0')
          : form.ctls[f.name]!.text,
  };

  bool _blank(_AcctForm form) {
    final label = form.labelCtl.text.trim();
    if (label.isNotEmpty && label != form.carried.trim()) return false;
    return fields.every(
      (f) => f.type == 'bool'
          ? form.bools[f.name] != true
          : form.ctls[f.name]!.text.trim().isEmpty,
    );
  }

  bool _formDirty(_AcctForm form) {
    if (form.entry.id == null) return !_blank(form);
    if (form.labelCtl.text != form.entry.label) return true;
    final values = _valuesOf(form);
    return fields.any(
      (f) => (values[f.name] ?? '') != (form.entry.values[f.name] ?? ''),
    );
  }

  bool get dirty => unsavedAdd || forms.any(_formDirty);

  Future<bool> _saveForm(_AcctForm form) async {
    final values = _valuesOf(form);
    if (!accountSaveable(values)) return false;
    form.entry.label = form.labelCtl.text;
    form.entry.values = values;
    await store.saveEntry(form.entry);
    return true;
  }

  /// 保存图标/返回确认保存: 填好的全保存, 空表单忽略;
  /// 填了一半没填账户的提示并留在本页
  Future<bool> _saveAll() async {
    var saved = 0, skipped = 0;
    _AcctForm? bad;
    for (final form in forms) {
      if (await _saveForm(form)) {
        saved++;
      } else if (!_blank(form)) {
        skipped++;
        bad ??= form;
      }
    }
    if (skipped > 0 || saved == 0) {
      if (mounted) toast(context, s.t('accountRequired'));
      if (bad != null) {
        collapsed.remove(bad);
        bad.accountFocus.requestFocus();
      }
      setState(() {});
      return false;
    }
    // 新加空表单随保存丢弃, 返回不再弹窗
    forms.removeWhere((f) => f.entry.id == null && _blank(f));
    unsavedAdd = false;
    if (mounted) toast(context, s.t('savedToast'));
    setState(() {});
    return true;
  }

  Future<void> _back() async {
    if (!dirty) {
      Navigator.pop(context);
      return;
    }
    final choice = await savePromptDlg(context, s.t('unsavedAccount'));
    if (!mounted) return;
    if (choice == 'discard') {
      Navigator.pop(context);
    } else if (choice == 'save') {
      if (await _saveAll() && mounted) Navigator.pop(context);
    }
  }

  // 表单下面加号连续添加 (同页): 先保存已填的, 新表单加在上一个下面,
  // 带上一个标签, 光标落新表单账户框, 页面滚到底
  Future<void> _continuousAdd() async {
    for (final form in forms) {
      if (!accountSaveable(_valuesOf(form))) {
        toast(context, s.t('accountRequired'));
        collapsed.remove(form);
        form.accountFocus.requestFocus();
        setState(() {});
        return;
      }
    }
    for (final form in forms) {
      await _saveForm(form);
    }
    if (!mounted) return;
    final e = Entry(
      kind: Kind.account,
      categoryId: widget.category.id,
      sortOrder: store.entriesIn(widget.category.id, Kind.account).length,
    );
    final form = _AcctForm(e, fields, label: forms.last.labelCtl.text);
    setState(() {
      forms.add(form);
      unsavedAdd = true; // 哪怕还空着也算未保存
      undoStack
        ..clear()
        ..add(snapshot());
      redoStack.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scrollCtl.hasClients) {
        scrollCtl.animateTo(
          scrollCtl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
      form.accountFocus.requestFocus();
    });
  }

  // 减号: 与加号始终并排等宽。单个时第一个也能删; 多条移除最后一条
  Future<void> _removeLast() async {
    final form = forms.last;
    final n = forms.length;
    final isOnly = n == 1;
    final saved = form.entry.id != null;
    if (saved) {
      final ok = await confirmDlg(
        context,
        '${isOnly ? s.t('deleteThis') : s.t('removeLast')}? ${s.t('savedRemoveQ')}',
      );
      if (!mounted || !ok) return;
      await store.trashEntry(form.entry);
      if (!mounted) return;
      if (isOnly) {
        toast(context, s.t('movedToTrash'));
        Navigator.pop(context); // 返回不重复弹是否保存
        return;
      }
      setState(() {
        forms.removeLast();
        undoStack
          ..clear()
          ..add(snapshot());
        redoStack.clear();
      });
      toast(context, s.t('removedItem').replaceAll('{n}', '$n'));
      return;
    }
    if (isOnly) {
      if (!_blank(form)) {
        final ok = await confirmDlg(
          context,
          '${s.t('deleteThis')}? ${s.t('discardUnsavedQ')}',
        );
        if (!mounted || !ok) return;
      }
      if (mounted) Navigator.pop(context); // 空表单直接移除返回
      return;
    }
    pushUndo(); // 撤销可把移除的新加条带回来
    setState(() {
      forms.removeLast();
      unsavedAdd = false; // 减号移除后返回不重复弹
    });
    toast(context, s.t('removedItem').replaceAll('{n}', '$n'));
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final labels = [s.t('label'), for (final f in fields) s.fieldName(f.name)];
    var labelW = 0.0;
    for (final l in labels) {
      final tp = TextPainter(
        text: TextSpan(
          text: l,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (tp.width > labelW) labelW = tp.width;
    }
    labelW += 18; // 留必填红星位置, 不被裁掉
    Widget row(
      String label,
      Widget box, {
      bool required = false,
      bool last = false,
      bool top = false,
    }) => Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 6),
      child: Row(
        crossAxisAlignment: top
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: EdgeInsets.only(top: top ? 9 : 0),
            child: SizedBox(
              width: labelW,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: label),
                    if (required)
                      const TextSpan(
                        text: ' *',
                        style: TextStyle(
                          color: Color(0xFFD92D20),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.sub,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: box),
        ],
      ),
    );
    Widget formHead(_AcctForm form, int fi) {
      final account = form.ctls['账户']?.text.trim() ?? '';
      final label = form.labelCtl.text.trim();
      final title = label.isNotEmpty
          ? label
          : (account.isNotEmpty ? account : s.t('newAccount'));
      final sub = (label.isNotEmpty && account.isNotEmpty && account != label)
          ? account
          : '';
      final open = !collapsed.contains(form);
      return InkWell(
        onTap: () =>
            setState(() => open ? collapsed.add(form) : collapsed.remove(form)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center, // 序号/名称/时间/箭头上下居中
            children: [
              if (forms.length > 1)
                SizedBox(
                  width: 26,
                  height: 17.5, // 序号与第一行标题对齐
                  child: Center(
                    child: Text(
                      '${fi + 1}',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: p.sub,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.25,
                              color: p.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (sub.isNotEmpty)
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.25,
                          color: p.sub,
                        ),
                      ),
                  ],
                ),
              ),
              if (form.entry.id != null) ...[
                const SizedBox(width: 8),
                Text(
                  fmtTime(form.entry.updatedAt),
                  style: TextStyle(fontSize: 11.5, height: 1.25, color: p.sub),
                ),
              ],
              const SizedBox(width: 6),
              chevIcon(open, p.sub),
            ],
          ),
        ),
      );
    }

    final isNewTitle =
        widget.isNew && forms.length == 1 && forms.first.entry.id == null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: p.card,
        appBar: AppBar(
          backgroundColor: p.card,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: 58,
          leadingWidth: 52,
          titleSpacing: 4,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: p.border),
          ),
          leading: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 42, height: 42),
              icon: Icon(Icons.arrow_back, size: 24, color: p.text),
              onPressed: _back,
            ),
          ),
          title: Text(
            isNewTitle
                ? s
                      .t('addToCategory')
                      .replaceAll('{name}', s.catName(widget.category.name))
                : s.t('edit'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: p.text,
            ),
          ),
          actions: [
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 42, height: 42),
              icon: Icon(
                Icons.undo,
                size: 22,
                color: undoStack.length > 1 ? p.text : p.border,
              ),
              onPressed: undoStack.length > 1
                  ? () {
                      redoStack.add(undoStack.removeLast());
                      applySnap(undoStack.last);
                    }
                  : null,
            ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 42, height: 42),
              icon: Icon(
                Icons.redo,
                size: 22,
                color: redoStack.isNotEmpty ? p.text : p.border,
              ),
              onPressed: redoStack.isNotEmpty
                  ? () {
                      final snap = redoStack.removeLast();
                      undoStack.add(snap);
                      applySnap(snap);
                    }
                  : null,
            ),
            // 右上角保存图标 (无三个点, 删除用减号)
            saveIconBtn(p, dirty, () => _saveAll()),
            const SizedBox(width: 10),
          ],
        ),
        body: ListView(
          controller: scrollCtl,
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 28),
          children: [
            for (var fi = 0; fi < forms.length; fi++) ...[
              // 分隔线在第2条上方, 与上一条文本框留16、不重叠
              Container(
                margin: EdgeInsets.only(top: fi > 0 ? 16 : 0),
                decoration: fi > 0
                    ? BoxDecoration(
                        border: Border(top: BorderSide(color: p.border)),
                      )
                    : null,
                padding: EdgeInsets.only(top: fi > 0 ? 14 : 0),
                child: formHead(forms[fi], fi),
              ),
              if (!collapsed.contains(forms[fi])) ...[
                const SizedBox(height: 8),
                row(
                  s.t('label'),
                  _field(
                    p,
                    forms[fi].labelCtl,
                    formIndex: fi,
                    hint: s
                        .t('labelHint')
                        .replaceAll('{name}', s.catName(widget.category.name)),
                    onChanged: (_) => pushUndo(),
                  ),
                ),
                for (var i = 0; i < fields.length; i++)
                  if (fields[i].type == 'bool')
                    row(
                      s.fieldName(fields[i].name),
                      _boolBox(p, forms[fi], fields[i]),
                      last: i == fields.length - 1,
                    )
                  else
                    row(
                      s.fieldName(fields[i].name),
                      _field(
                        p,
                        forms[fi].ctls[fields[i].name]!,
                        field: fields[i],
                        formIndex: fi,
                        focusNode: fields[i].name == '账户'
                            ? forms[fi].accountFocus
                            : null,
                        autofocus:
                            fi == 0 && widget.isNew && fields[i].name == '账户',
                        hint: fields[i].name == '账户'
                            ? s.t('requiredHint')
                            : s.t('inputHint'),
                        onChanged: (_) => pushUndo(),
                      ),
                      required: fields[i].name == '账户',
                      top:
                          fields[i].type == 'longtext' &&
                          fields[i].name != '备注',
                      last: i == fields.length - 1,
                    ),
              ],
            ],
            // 减号加号始终并排等宽统一
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Row(
                children: [
                  Expanded(child: _addRemoveBtn(p, minus: true)),
                  const SizedBox(width: 8),
                  Expanded(child: _addRemoveBtn(p, minus: false)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _addRemoveBtn(Pal p, {required bool minus}) => InkWell(
    onTap: minus ? _removeLast : _continuousAdd,
    child: Container(
      height: 48,
      decoration: BoxDecoration(
        color: p.card, // 白底 (网页版一致), 深色模式跟卡片色
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: Container(
          width: 30,
          height: 30,
          decoration: minus
              ? BoxDecoration(
                  color: p.card,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFFD32F2F),
                    width: 1.5,
                  ),
                )
              : BoxDecoration(color: p.fabBg, shape: BoxShape.circle),
          child: Icon(
            minus ? Icons.remove : Icons.add,
            color: minus ? const Color(0xFFD32F2F) : Colors.white,
            size: 20,
          ),
        ),
      ),
    ),
  );

  Color _fboxBg(Pal p) => p.card.computeLuminance() < 0.5
      ? const Color(0xFF212936)
      : const Color(0xFFF6F8FB);

  // 布尔不套文本框边框底色, 只开关+是/否
  Widget _boolBox(Pal p, _AcctForm form, TField f) {
    final v = form.bools[f.name] ?? false;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          webSwitch(p, v, (nv) {
            form.bools[f.name] = nv;
            pushUndo();
            setState(() {});
          }, small: true),
          const SizedBox(width: 10),
          Text(
            v ? s.t('yes') : s.t('no'),
            style: TextStyle(fontSize: 14, color: p.sub),
          ),
        ],
      ),
    );
  }

  Widget _field(
    Pal p,
    TextEditingController ctl, {
    TField? field,
    String? hint,
    bool autofocus = false,
    int formIndex = 0,
    FocusNode? focusNode,
    ValueChanged<String>? onChanged,
  }) {
    final isPw = field?.type == 'password';
    // 备注框恢复原来 72 高 (主人定, 不要与其它字段同高)
    final isLong = field?.type == 'longtext' || field?.name == '备注';
    final pwKey = '$formIndex:${field?.name}';
    final obscure =
        isPw && (store.settings.passwordVisible == showPw.contains(pwKey));
    final focused = focusedFieldKey == pwKey;
    return Container(
      height: isLong ? 72 : 36,
      padding: EdgeInsets.only(
        left: 10,
        right: 2,
        top: isLong ? 8 : 0,
        bottom: isLong ? 8 : 0,
      ),
      decoration: BoxDecoration(
        color: _fboxBg(p),
        border: Border.all(
          color: focused ? focusBlue : p.border,
          width: 1, // 聚焦只换蓝色, 线宽不变细线
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Focus(
        onFocusChange: (has) => setState(() {
          if (has) {
            focusedFieldKey = pwKey;
          } else if (focusedFieldKey == pwKey) {
            focusedFieldKey = null;
          }
        }),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: ctl,
                inputFormatters: maxLen(
                  (field?.type == 'longtext')
                      ? 5000
                      : (field == null ? 100 : 200),
                ),
                focusNode: focusNode,
                autofocus: autofocus,
                obscureText: obscure,
                maxLines: isLong ? null : 1,
                expands: isLong,
                textAlignVertical: isLong
                    ? TextAlignVertical.top
                    : TextAlignVertical.center,
                onChanged: onChanged,
                style: TextStyle(fontSize: 14, height: 1.45, color: p.text),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: hint,
                  hintStyle: TextStyle(fontSize: 14, color: p.sub),
                  contentPadding: EdgeInsets.zero,
                  // 只留外层容器一层蓝框, 内层各状态无边框 (防主题聚焦框叠双层)
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                ),
              ),
            ),
            if (isPw)
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                icon: Icon(
                  obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 19,
                  color: p.sub,
                ),
                onPressed: () => setState(() {
                  if (showPw.contains(pwKey)) {
                    showPw.remove(pwKey);
                  } else {
                    showPw.add(pwKey);
                  }
                }),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------- 记事全屏编辑 ----------------
class NoteEditPage extends StatefulWidget {
  final Entry entry;
  final Category category;
  final bool isNew;
  const NoteEditPage({
    super.key,
    required this.entry,
    required this.category,
    this.isNew = false,
  });
  @override
  State<NoteEditPage> createState() => _NoteEditPageState();
}

class _NoteEditPageState extends State<NoteEditPage> {
  late final TextEditingController titleCtl;
  late final TextEditingController bodyCtl;
  final searchCtl = TextEditingController();
  final undoStack = <(String, String)>[];
  final redoStack = <(String, String)>[];
  bool searching = false;
  int matchIndex = 0;
  late bool pinned;
  final titleFocus = FocusNode();
  final bodyFocus = FocusNode();
  bool get _hasSelection =>
      (titleCtl.selection.isValid && !titleCtl.selection.isCollapsed) ||
      (bodyCtl.selection.isValid && !bodyCtl.selection.isCollapsed);
  void _deleteSelected() {
    final ctl = (bodyCtl.selection.isValid && !bodyCtl.selection.isCollapsed)
        ? bodyCtl
        : titleCtl;
    final sel = ctl.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    ctl.text = ctl.text.replaceRange(sel.start, sel.end, '');
    ctl.selection = TextSelection.collapsed(offset: sel.start);
    pushUndo();
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    titleCtl = TextEditingController(text: widget.entry.label);
    bodyCtl = TextEditingController(text: widget.entry.body);
    pinned = widget.entry.pinned;
    undoStack.add((titleCtl.text, bodyCtl.text));
    titleCtl.addListener(() {
      if (mounted) setState(() {});
    });
    bodyCtl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  void pushUndo() {
    undoStack.add((titleCtl.text, bodyCtl.text));
    if (undoStack.length > 50) undoStack.removeAt(0);
    redoStack.clear();
    _autoSave();
  }

  // 记事自动保存: 每一步输入即时写回, 不提示、不弹窗、无保存图标
  void _autoSave() {
    if (titleCtl.text.trim().isEmpty && bodyCtl.text.trim().isEmpty) return;
    widget.entry.label = titleCtl.text;
    widget.entry.body = bodyCtl.text;
    widget.entry.pinned = pinned;
    store.saveEntry(widget.entry);
  }

  Future<void> _saveAndPop() async {
    if (titleCtl.text.trim().isEmpty && bodyCtl.text.trim().isEmpty) {
      Navigator.pop(context);
      return;
    }
    widget.entry.label = titleCtl.text;
    widget.entry.body = bodyCtl.text;
    widget.entry.pinned = pinned;
    await store.saveEntry(widget.entry);
    if (mounted) Navigator.pop(context);
  }

  void _wrap(String before, String after) {
    final sel = bodyCtl.selection;
    final text = bodyCtl.text;
    final start = sel.start < 0 ? text.length : sel.start;
    final end = sel.end < 0 ? text.length : sel.end;
    final selected = text.substring(start, end);
    bodyCtl.text = text.replaceRange(start, end, '$before$selected$after');
    bodyCtl.selection = TextSelection.collapsed(
      offset: start + before.length + selected.length,
    );
    pushUndo();
    setState(() {});
  }

  void _linePrefix(String prefix) {
    final text = bodyCtl.text;
    var start = bodyCtl.selection.start;
    if (start < 0) start = text.length;
    final lineStart = text.lastIndexOf('\n', start - 1) + 1;
    bodyCtl.text = text.replaceRange(lineStart, lineStart, prefix);
    bodyCtl.selection = TextSelection.collapsed(offset: start + prefix.length);
    pushUndo();
    setState(() {});
  }

  Future<void> _insertImage() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty || files.first.path == null) return;
    final bytes = await File(files.first.path!).readAsBytes();
    final uri = 'data:image/jpeg;base64,${base64Encode(bytes)}';
    final sel = bodyCtl.selection;
    final pos = sel.start < 0 ? bodyCtl.text.length : sel.start;
    bodyCtl.text = bodyCtl.text.replaceRange(pos, pos, '\n![图片]($uri)\n');
    pushUndo();
    setState(() {});
  }

  List<int> get _matches {
    final q = searchCtl.text;
    if (q.isEmpty) return [];
    final result = <int>[];
    var i = bodyCtl.text.indexOf(q);
    while (i >= 0) {
      result.add(i);
      i = bodyCtl.text.indexOf(q, i + 1);
    }
    return result;
  }

  void _jumpMatch(int delta) {
    final m = _matches;
    if (m.isEmpty) return;
    matchIndex = (matchIndex + delta) % m.length;
    if (matchIndex < 0) matchIndex += m.length;
    bodyCtl.selection = TextSelection(
      baseOffset: m[matchIndex],
      extentOffset: m[matchIndex] + searchCtl.text.length,
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final matches = _matches;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (searching) {
          setState(() => searching = false); // 先关记事内搜索, 不退出编辑页
        } else {
          _saveAndPop();
        }
      },
      child: Scaffold(
        backgroundColor: p.card,
        appBar: AppBar(
          backgroundColor: p.card,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: 52,
          leadingWidth: 52,
          leading: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 42, height: 42),
              icon: Icon(Icons.arrow_back, size: 27, color: p.text),
              // 记事内搜索时顶栏返回先关搜索, 不退出编辑 (与系统返回一致)
              onPressed: () {
                if (searching) {
                  setState(() => searching = false);
                } else {
                  _saveAndPop();
                }
              },
            ),
          ),
          titleSpacing: 0,
          title: searching
              ? Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: searchCtl,
                        inputFormatters: maxLen(100),
                        autofocus: true,
                        onChanged: (_) => setState(() => matchIndex = 0),
                        decoration: InputDecoration(
                          hintText: s.t('searchInNote'),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                    ),
                    Text(
                      matches.isEmpty
                          ? '0/0'
                          : '${matchIndex + 1}/${matches.length}',
                    ),
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_up),
                      onPressed: () => _jumpMatch(-1),
                    ),
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down),
                      onPressed: () => _jumpMatch(1),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => searching = false),
                    ),
                  ],
                )
              : Row(
                  children: [
                    // 撤销/前进/放大镜三等分均分
                    for (final item in <(IconData, VoidCallback?, bool)>[
                      (
                        Icons.undo,
                        undoStack.length > 1
                            ? () {
                                redoStack.add(undoStack.removeLast());
                                final snap = undoStack.last;
                                titleCtl.text = snap.$1;
                                bodyCtl.text = snap.$2;
                                _autoSave();
                                setState(() {});
                              }
                            : null,
                        undoStack.length > 1,
                      ),
                      (
                        Icons.redo,
                        redoStack.isNotEmpty
                            ? () {
                                final snap = redoStack.removeLast();
                                undoStack.add(snap);
                                titleCtl.text = snap.$1;
                                bodyCtl.text = snap.$2;
                                _autoSave();
                                setState(() {});
                              }
                            : null,
                        redoStack.isNotEmpty,
                      ),
                      (
                        Icons.search,
                        () => setState(() => searching = true),
                        true,
                      ),
                    ])
                      Expanded(
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 42,
                            height: 42,
                          ),
                          icon: Icon(
                            item.$1,
                            size: 24,
                            color: item.$3 ? p.text : p.border,
                          ),
                          onPressed: item.$2,
                        ),
                      ),
                  ],
                ),
          actions: [
            if (!searching)
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 42,
                  height: 42,
                ),
                icon: Icon(
                  Icons.delete_outline,
                  size: 24,
                  color: _hasSelection ? p.text : p.border,
                ),
                onPressed: _hasSelection ? _deleteSelected : null,
              ),
            if (!searching)
              PopupMenuButton<String>(
                padding: const EdgeInsets.symmetric(vertical: 4),
                icon: Icon(Icons.more_vert, size: 24, color: p.text),
                onSelected: (v) async {
                  final full = '${titleCtl.text}\n${bodyCtl.text}';
                  switch (v) {
                    case 'share':
                      await SharePlus.instance.share(ShareParams(text: full));
                    case 'copy':
                      if (mounted) await copyText(context, full);
                    case 'move':
                      await _move();
                    case 'delete':
                      final ok = await confirmDlg(
                        context,
                        '${s.t('deleteNote')}?',
                      );
                      if (!mounted || !ok) return;
                      if (!widget.isNew) {
                        await store.trashEntry(widget.entry);
                      }
                      if (context.mounted) Navigator.pop(context);
                  }
                },
                itemBuilder: (_) => [
                  webMenuItem(p, 'share', s.t('share')),
                  webMenuItem(p, 'copy', s.t('copyFullText')),
                  webMenuItem(p, 'move', s.t('moveToCategory')),
                  webMenuItem(p, 'delete', s.t('deleteNote')),
                ],
              ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 10, 6),
              child: SizedBox(
                height: 38,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${fmtTime(widget.entry.createdAt)} | ${bodyCtl.text.length} ${s.t('chars')} | ${s.catName(widget.category.name)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, color: p.sub),
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 40,
                        height: 38,
                      ),
                      icon: Icon(
                        Icons.push_pin,
                        size: 22,
                        color: pinned ? p.menuTx : const Color(0xFFB6BFCC),
                      ),
                      onPressed: () => setState(() {
                        pinned = !pinned;
                        _autoSave();
                      }),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: SizedBox(
                height: 34,
                child: TextField(
                  controller: titleCtl,
                  focusNode: titleFocus,
                  inputFormatters: maxLen(100),
                  onChanged: (_) => pushUndo(),
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: Color.lerp(p.text, p.card, 0.28),
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.only(top: 2, bottom: 10),
                    hintText: s.t('titleHint'),
                    hintStyle: TextStyle(fontSize: 16, color: p.sub),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
            Divider(height: 1, indent: 12, endIndent: 12, color: p.border),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: TextField(
                  controller: bodyCtl,
                  focusNode: bodyFocus,
                  inputFormatters: maxLen(100000),
                  onChanged: (_) {
                    pushUndo();
                    setState(() {});
                  },
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(fontSize: 15, color: p.text, height: 1.7),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    hintText: s.t('bodyHint'),
                    hintStyle: TextStyle(fontSize: 15, color: p.sub),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
            _toolbar(p),
          ],
        ),
      ),
    );
  }

  Future<void> _move() async {
    final cats = store
        .catsOf(Kind.note)
        .where((c) => c.id != widget.entry.categoryId);
    final chosen = await showModalBottomSheet<Category>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final cat in cats)
              SizedBox(
                height: 40,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(
                    s.catName(cat.name),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  onTap: () => Navigator.pop(c, cat),
                ),
              ),
          ],
        ),
      ),
    );
    if (chosen != null) {
      widget.entry.categoryId = chosen.id;
      widget.entry.label = titleCtl.text;
      widget.entry.body = bodyCtl.text;
      await store.saveEntry(widget.entry);
      if (mounted) Navigator.pop(context);
    }
  }

  Widget _toolbar(Pal p) {
    final items = <(Widget, String, VoidCallback)>[
      (
        Text(
          'H',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.sub,
          ),
        ),
        s.t('heading'),
        () => _linePrefix('## '),
      ),
      (
        Text(
          'B',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: p.sub,
          ),
        ),
        s.t('bold'),
        () => _wrap('**', '**'),
      ),
      (
        Text(
          '/',
          style: TextStyle(
            fontSize: 16,
            fontStyle: FontStyle.italic,
            color: p.sub,
          ),
        ),
        s.t('italic'),
        () => _wrap('*', '*'),
      ),
      (
        Text(
          'U',
          style: TextStyle(
            fontSize: 16,
            decoration: TextDecoration.underline,
            color: p.sub,
          ),
        ),
        s.t('underline'),
        () => _wrap('<u>', '</u>'),
      ),
      (
        Icon(Icons.format_list_bulleted, size: 19, color: p.sub),
        s.t('list'),
        () => _linePrefix('- '),
      ),
      (
        Icon(Icons.format_list_numbered, size: 19, color: p.sub),
        s.t('numbered'),
        () => _linePrefix('1. '),
      ),
      (
        Icon(Icons.format_quote, size: 19, color: p.sub),
        s.t('quote'),
        () => _linePrefix('> '),
      ),
      (
        Icon(Icons.image_outlined, size: 19, color: p.sub),
        s.t('image'),
        _insertImage,
      ),
    ];
    return Container(
      decoration: BoxDecoration(
        color: p.card,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
          child: Row(
            children: [
              for (final item in items)
                Expanded(
                  child: InkWell(
                    onTap: item.$3,
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      height: 48,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(height: 19, child: Center(child: item.$1)),
                          const SizedBox(height: 2),
                          Text(
                            item.$2,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: p.sub,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- 预览全部 ----------------
class PreviewPage extends StatefulWidget {
  final Category category;
  const PreviewPage({super.key, required this.category});
  @override
  State<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<PreviewPage> {
  final expanded = <int>{};
  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final cat = widget.category;
    final items = store.entriesIn(cat.id, cat.kind);
    final allOpen = items.isNotEmpty && expanded.length >= items.length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: p.text),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          TextButton(
            onPressed: () => setState(() {
              if (allOpen) {
                expanded.clear();
              } else {
                expanded.addAll(items.map((e) => e.id!));
              }
            }),
            child: Text(
              allOpen ? s.t('collapseAllItems') : s.t('expandAllItems'),
            ),
          ),
          TextButton(
            onPressed: () => copyText(context, _allText(items)),
            child: Text(s.t('copyAll')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        children: [
          for (var i = 0; i < items.length; i++)
            _row(p, items[i], i + 1, index: i, count: items.length),
        ],
      ),
    );
  }

  String _allText(List<Entry> items) {
    final buf = StringBuffer();
    for (final e in items) {
      if (e.kind == Kind.account) {
        buf.writeln('${s.t('label')}: ${e.label}');
        for (final f in widget.category.template.where((f) => f.enabled)) {
          buf.writeln('${s.fieldName(f.name)}: ${e.values[f.name] ?? ''}');
        }
      } else {
        buf.writeln(e.label);
        buf.writeln(e.body);
      }
      buf.writeln();
    }
    return buf.toString();
  }

  Widget _row(Pal p, Entry e, int seq, {int index = 0, int count = 1}) {
    final open = expanded.contains(e.id);
    final title = e.kind == Kind.account
        ? accountRowLines(e.label, e.accountValue).$1
        : (e.label.isEmpty ? e.body.split('\n').firstOrNull ?? '' : e.label);
    return Container(
      margin: listRowMargin(index),
      decoration: listRowDecoration(p, index: index, count: count),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(
              () => open ? expanded.remove(e.id) : expanded.add(e.id!),
            ),
            child: SizedBox(
              height: 42,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 3, 0, 3),
                    child: SizedBox(
                      width: 18,
                      height: 42,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          '$seq',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                            color: p.sub,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          color: p.text,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: chevIcon(open, p.sub),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
          if (open)
            Container(
              decoration: BoxDecoration(
                color: p.card.computeLuminance() < 0.5
                    ? const Color(0xFF1A2029)
                    : const Color(0xFFF6F8FB),
                borderRadius: BorderRadius.vertical(
                  bottom: tableList ? Radius.zero : const Radius.circular(9),
                ),
              ),
              child: Column(
                children: [
                  CustomPaint(
                    size: const Size(double.infinity, 1),
                    painter: _DashedLine(p.border),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (e.kind == Kind.account)
                          for (final f in widget.category.template.where(
                            (f) =>
                                f.enabled &&
                                (f.name == '备注' ||
                                    f.type == 'bool' ||
                                    (e.values[f.name] ?? '').trim().isNotEmpty),
                          ))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 60,
                                    child: Text(
                                      s.fieldName(f.name),
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: p.card.computeLuminance() < 0.5
                                            ? const Color(0xFF9FB0C3)
                                            : const Color(0xFF5B6B82),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      f.type == 'bool'
                                          ? ((e.values[f.name] == '1')
                                                ? '✓ ${s.t('yes')}'
                                                : '✕ ${s.t('no')}')
                                          : (f.type == 'password' &&
                                                    !store
                                                        .settings
                                                        .passwordVisible
                                                ? '••••••••'
                                                : (e.values[f.name] ?? '')),
                                      maxLines: f.type == 'longtext' ? 3 : 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: p.text,
                                      ),
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () => copyText(
                                      context,
                                      e.values[f.name] ?? '',
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        3,
                                        0,
                                        3,
                                      ),
                                      child: Icon(
                                        Icons.copy_outlined,
                                        size: 18,
                                        color: p.sub,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            )
                        else
                          SelectableText(
                            e.body,
                            style: TextStyle(fontSize: 14, color: p.text),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------- 批量编辑 ----------------
class BatchPage extends StatefulWidget {
  final Category category;
  const BatchPage({super.key, required this.category});
  @override
  State<BatchPage> createState() => _BatchPageState();
}

class _BatchPageState extends State<BatchPage> {
  late List<Entry> items;
  final selected = <int>{};
  final expanded = <int>{};
  final ctls = <String, TextEditingController>{};
  int addedCount = 0; // 点加号加出一条后才出减号

  Category get cat => widget.category;
  bool get isAccount => cat.kind == Kind.account;
  List<TField> get fields => cat.template.where((f) => f.enabled).toList();

  @override
  void initState() {
    super.initState();
    items = store.entriesIn(cat.id, cat.kind);
  }

  TextEditingController ctlFor(Entry e, String field) {
    final key = '${e.id ?? identityHashCode(e)}:$field';
    return ctls.putIfAbsent(
      key,
      () => TextEditingController(
        text: field == '__label' ? e.label : (e.values[field] ?? ''),
      ),
    );
  }

  Future<void> _persist(Entry e) async {
    e.label = ctlFor(e, '__label').text;
    if (isAccount) {
      for (final f in fields) {
        if (f.type != 'bool') e.values[f.name] = ctlFor(e, f.name).text;
      }
      if (!accountSaveable(e.values)) return; // 没填账户不保存
    } else {
      e.body = ctlFor(e, '__body').text;
    }
    await store.saveEntry(e);
  }

  Future<void> _addRow() async {
    setState(() => selected.clear()); // 勾选了再点加号, 勾选去掉
    final lastLabel = items.isEmpty ? '' : ctlFor(items.last, '__label').text;
    final e = Entry(
      kind: cat.kind,
      categoryId: cat.id,
      label: lastLabel, // 新加默认带上一个标签
      sortOrder: items.length,
    );
    // 先给临时 id 占位展开, 保存时入库换真 id
    e.id = -DateTime.now().millisecondsSinceEpoch;
    setState(() {
      items.add(e);
      expanded.add(e.id!);
      addedCount++;
    });
  }

  // 批量减号: 移除刚加的最后一条, 减回没加过减号收起
  void _removeAdded() {
    if (addedCount <= 0 || items.isEmpty) return;
    setState(() {
      final removed = items.removeLast();
      expanded.remove(removed.id);
      selected.remove(removed.id);
      addedCount--;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final allOpen = items.isNotEmpty && expanded.length >= items.length;
    Future<void> saveAndPop() async {
      // 返回: 保存已填的, 丢弃没填账户的空行 (顶栏返回与系统返回一致)
      for (final e in items) {
        if (e.id != null && e.id! < 0) e.id = null;
        await _persist(e);
      }
      if (context.mounted) Navigator.pop(context);
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) saveAndPop();
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: p.bg,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: p.text),
            onPressed: saveAndPop,
          ),
          title: Text(
            '${s.catName(cat.name)} · ${s.t('batchEdit')}',
            style: TextStyle(fontSize: 16, color: p.text),
          ),
          actions: [
            TextButton(
              onPressed: () => setState(() {
                if (allOpen) {
                  expanded.clear();
                } else {
                  expanded.addAll(items.map((e) => e.id!));
                }
              }),
              child: Text(
                allOpen ? s.t('collapseAllItems') : s.t('expandAllItems'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ReorderableListView(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                buildDefaultDragHandles: false,
                onReorderItem: (oldI, newI) async {
                  setState(() {
                    final moved = items.removeAt(oldI);
                    items.insert(newI, moved);
                  });
                  final real = items
                      .where((e) => e.id != null && e.id! > 0)
                      .toList();
                  await store.reorderEntries(real);
                },
                footer: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      if (addedCount > 0) ...[
                        Expanded(child: _batchAddBtn(p, minus: true)),
                        const SizedBox(width: 8),
                      ],
                      Expanded(child: _batchAddBtn(p, minus: false)),
                    ],
                  ),
                ),
                children: [
                  for (var i = 0; i < items.length; i++)
                    ReorderableDelayedDragStartListener(
                      key: ValueKey(items[i].id),
                      index: i,
                      child: _row(
                        p,
                        items[i],
                        i + 1,
                        index: i,
                        count: items.length,
                      ),
                    ),
                ],
              ),
            ),
            Container(
              decoration: BoxDecoration(
                color: p.card,
                border: Border(top: BorderSide(color: p.border)),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        if (selected.length == items.length) {
                          selected.clear();
                        } else {
                          selected.addAll(items.map((e) => e.id!));
                        }
                      }),
                      child: Text('${s.t('selectAll')} (${selected.length})'),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: selected.isEmpty ? null : _batchMove,
                      child: Text(s.t('batchMove')),
                    ),
                    TextButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () async {
                              if (!await confirmDlg(
                                context,
                                '${s.t('batchDelete')}?',
                              )) {
                                return;
                              }
                              for (final e
                                  in items
                                      .where((e) => selected.contains(e.id))
                                      .toList()) {
                                if (e.id != null && e.id! > 0) {
                                  await store.trashEntry(e);
                                }
                                items.remove(e);
                              }
                              selected.clear();
                              setState(() {});
                            },
                      child: Text(
                        s.t('batchDelete'),
                        style: const TextStyle(color: Color(0xFFD32F2F)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _batchAddBtn(Pal p, {required bool minus}) => InkWell(
    onTap: minus ? _removeAdded : _addRow,
    child: Container(
      height: 48,
      decoration: BoxDecoration(
        color: p.card,
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: Container(
          width: 30,
          height: 30,
          decoration: minus
              ? BoxDecoration(
                  color: p.card,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFFD32F2F),
                    width: 1.5,
                  ),
                )
              : BoxDecoration(color: p.fabBg, shape: BoxShape.circle),
          child: Icon(
            minus ? Icons.remove : Icons.add,
            color: minus ? const Color(0xFFD32F2F) : Colors.white,
            size: 20,
          ),
        ),
      ),
    ),
  );

  Future<void> _batchMove() async {
    final cats = store.catsOf(cat.kind).where((c) => c.id != cat.id);
    final chosen = await showModalBottomSheet<Category>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final target in cats)
              SizedBox(
                height: 40,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(
                    s.catName(target.name),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  onTap: () => Navigator.pop(c, target),
                ),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    for (final e in items.where((e) => selected.contains(e.id)).toList()) {
      if (e.id != null && e.id! > 0) {
        e.categoryId = chosen.id;
        await store.saveEntry(e);
      }
      items.remove(e);
    }
    selected.clear();
    setState(() {});
  }

  Widget _row(Pal p, Entry e, int seq, {int index = 0, int count = 1}) {
    final open = expanded.contains(e.id);
    final title = isAccount
        ? accountRowLines(ctlFor(e, '__label').text, ctlFor(e, '账户').text).$1
        : ctlFor(e, '__label').text;
    return Container(
      margin: listRowMargin(index),
      decoration: listRowDecoration(p, index: index, count: count),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(
              () => open ? expanded.remove(e.id) : expanded.add(e.id!),
            ),
            child: SizedBox(
              height: 42,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: Checkbox(
                      value: selected.contains(e.id),
                      activeColor: p.menuBg,
                      checkColor: p.menuTx,
                      shape: const CircleBorder(),
                      onChanged: (v) => setState(
                        () => v == true
                            ? selected.add(e.id!)
                            : selected.remove(e.id),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 26,
                    height: 42,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        '$seq',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: p.sub,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          color: p.text,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: chevIcon(open, p.sub),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
          if (open)
            Container(
              decoration: BoxDecoration(
                color: p.card.computeLuminance() < 0.5
                    ? const Color(0xFF1A2029)
                    : const Color(0xFFF6F8FB),
                borderRadius: BorderRadius.vertical(
                  bottom: tableList ? Radius.zero : const Radius.circular(9),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Column(
                children: [
                  _miniField(p, s.t('label'), ctlFor(e, '__label')),
                  if (isAccount)
                    for (final f in fields)
                      if (f.type == 'bool')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 60,
                                child: Text(
                                  s.fieldName(f.name),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: p.card.computeLuminance() < 0.5
                                        ? const Color(0xFF9FB0C3)
                                        : const Color(0xFF5B6B82),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // 布尔不套文本框边框底色, 只开关+是/否
                              webSwitch(
                                p,
                                e.values[f.name] == '1',
                                (v) => setState(
                                  () => e.values[f.name] = v ? '1' : '0',
                                ),
                                small: true,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                e.values[f.name] == '1'
                                    ? s.t('yes')
                                    : s.t('no'),
                                style: TextStyle(fontSize: 14, color: p.sub),
                              ),
                            ],
                          ),
                        )
                      else
                        _miniField(
                          p,
                          s.fieldName(f.name),
                          ctlFor(e, f.name),
                          maxLines: (f.type == 'longtext' || f.name == '备注')
                              ? 4
                              : 1,
                          obscure:
                              f.type == 'password' &&
                              !store.settings.passwordVisible,
                          autofocus:
                              e.id != null && e.id! < 0 && f.name == '账户',
                        ),
                  if (!isAccount)
                    _miniField(
                      p,
                      s.t('bodyHint'),
                      ctlFor(e, '__body'),
                      maxLines: 4,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _miniField(
    Pal p,
    String label,
    TextEditingController ctl, {
    bool obscure = false,
    bool autofocus = false,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 60,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: p.card.computeLuminance() < 0.5
                    ? const Color(0xFF9FB0C3)
                    : const Color(0xFF5B6B82),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: ctl,
              inputFormatters: maxLen(maxLines > 1 ? 5000 : 200),
              obscureText: obscure,
              autofocus: autofocus,
              maxLines: maxLines,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 14, color: p.text),
              decoration: InputDecoration(
                filled: true,
                fillColor: p.card,
                isDense: true,
                hintText: s.t('inputHint'),
                hintStyle: TextStyle(fontSize: 14, color: p.sub),
                constraints: BoxConstraints(
                  minHeight: maxLines > 1 ? 72 : 36,
                  maxHeight: maxLines > 1 ? 120 : 36,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: p.border),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(10)),
                  borderSide: BorderSide(color: focusBlue, width: 1),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- 分类管理 ----------------
class CategoriesPage extends StatefulWidget {
  final void Function(List<ActionItem>) onActions;
  const CategoriesPage({super.key, required this.onActions});
  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  Kind kind = Kind.account;
  int? expandedId;
  bool dragging = false;

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final cats = store.catsOf(kind);
        final total = store.categories.length;
        return Stack(
          children: [
            Column(
              children: [
                SizedBox(
                  height: 46,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: countText(
                        s.t('categories'),
                        total,
                        color: p.text,
                        countColor: p.sub,
                        fontSize: 16,
                        paren: true,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      _segButton(
                        p,
                        Icons.badge_outlined,
                        s.t('accountCategories'),
                        kind == Kind.account,
                        () => setState(() => kind = Kind.account),
                      ),
                      const SizedBox(width: 8),
                      _segButton(
                        p,
                        Icons.bookmark_border,
                        s.t('noteCategories'),
                        kind == Kind.note,
                        () => setState(() => kind = Kind.note),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                    buildDefaultDragHandles: false,
                    onReorderStart: (_) => setState(() {
                      expandedId = null;
                      dragging = true;
                    }),
                    onReorderEnd: (_) => setState(() => dragging = false),
                    onReorderItem: (oldI, newI) async {
                      final moved = cats.removeAt(oldI);
                      cats.insert(newI, moved);
                      await store.reorderCategories(kind, cats);
                      setState(() {});
                    },
                    children: [
                      for (var i = 0; i < cats.length; i++)
                        ReorderableDelayedDragStartListener(
                          key: ValueKey(cats[i].id),
                          index: i,
                          child: _catRow(
                            p,
                            cats[i],
                            index: i,
                            count: cats.length,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            Positioned(
              right: 18,
              bottom: 15,
              child: SizedBox(
                width: 52,
                height: 52,
                child: FloatingActionButton(
                  heroTag: 'fab-categories',
                  backgroundColor: p.fabBg,
                  foregroundColor: Colors.white,
                  shape: const CircleBorder(),
                  onPressed: () async {
                    final c = Category(
                      kind: kind,
                      name: '',
                      template: kind == Kind.account ? defaultTemplate() : [],
                    );
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            CategoryEditPage(category: c, isNew: true),
                      ),
                    );
                    setState(() {});
                  },
                  child: const Icon(Icons.add, size: 28),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _segButton(
    Pal p,
    IconData icon,
    String label,
    bool on,
    VoidCallback onTap,
  ) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 46,
          decoration: BoxDecoration(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: on ? p.menuTx : p.border,
              width: on ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: on ? p.menuTx : p.sub),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: on ? FontWeight.w600 : FontWeight.normal,
                  color: on ? p.menuTx : p.sub,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _catRow(Pal p, Category cat, {int index = 0, int count = 1}) {
    final expanded = expandedId == cat.id;
    final entryCount = store.entriesIn(cat.id, cat.kind).length;
    return Container(
      margin: listRowMargin(index),
      decoration: listRowDecoration(p, index: index, count: count),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => expandedId = expanded ? null : cat.id),
            child: SizedBox(
              height: 46,
              child: Row(
                children: [
                  if (dragging) ...[
                    Icon(Icons.drag_handle, size: 18, color: p.sub),
                    const SizedBox(width: 8),
                  ] else
                    const SizedBox(width: 12),
                  Expanded(
                    child: countText(
                      s.catName(cat.name),
                      entryCount,
                      color: p.text,
                      countColor: p.sub,
                    ),
                  ),
                  chevIcon(expanded, p.sub),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
          if (expanded)
            Container(
              decoration: BoxDecoration(
                color: p.card.computeLuminance() < 0.5
                    ? const Color(0xFF1A2029)
                    : const Color(0xFFF6F8FB),
                borderRadius: BorderRadius.vertical(
                  bottom: tableList ? Radius.zero : const Radius.circular(9),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cat.kind == Kind.account) ...[
                    // 模板预览表头与编辑页同四列网格左对齐: 名称自适应/类型84/启用50/删除36, 列距8
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.t('fieldName'),
                              textAlign: TextAlign.left,
                              style: TextStyle(fontSize: 12.5, color: p.sub),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 84,
                            child: Text(
                              s.t('fieldType'),
                              textAlign: TextAlign.left,
                              style: TextStyle(fontSize: 12.5, color: p.sub),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 50,
                            child: Text(
                              s.t('enabled'),
                              textAlign: TextAlign.left,
                              style: TextStyle(fontSize: 12.5, color: p.sub),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const SizedBox(width: 36),
                        ],
                      ),
                    ),
                    for (final f in cat.template)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.fieldName(f.name),
                                textAlign: TextAlign.left,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: p.card.computeLuminance() < 0.5
                                      ? const Color(0xFF9FB0C3)
                                      : const Color(0xFF5B6B82),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 84,
                              child: Text(
                                switch (f.type) {
                                  'password' => s.t('typePassword'),
                                  'bool' => s.t('typeBool'),
                                  'longtext' => s.t('typeLongText'),
                                  _ => s.t('typeText'),
                                },
                                textAlign: TextAlign.left,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.25,
                                  fontWeight: FontWeight.w400,
                                  color: p.sub,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 50,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Icon(
                                  f.enabled ? Icons.check : Icons.close,
                                  size: 18,
                                  color: f.enabled ? p.menuTx : p.sub,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const SizedBox(width: 36),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 36,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CategoryEditPage(category: cat),
                          ),
                        );
                        setState(() {});
                      },
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 17,
                        color: p.menuTx,
                      ),
                      label: Text(
                        s.t('edit'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.text,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        side: BorderSide(color: p.menuTx),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------- 类别全屏编辑 ----------------
class CategoryEditPage extends StatefulWidget {
  final Category category;
  final bool isNew;
  const CategoryEditPage({
    super.key,
    required this.category,
    this.isNew = false,
  });
  @override
  State<CategoryEditPage> createState() => _CategoryEditPageState();
}

class _CategoryEditPageState extends State<CategoryEditPage> {
  late final TextEditingController nameCtl;
  late List<TField> fields;
  final fieldCtls = <TField, TextEditingController>{};
  bool unsavedAdd = false; // 新加空模板字段也算未保存
  bool savedOnce = false;
  String selectedTemplateKey = 'default'; // 新建类别选的模板; 改字段后变 custom

  List<TField> _snapshotFields() => [
    for (final f in fields)
      TField(fieldCtls[f]!.text.trim(), f.type, f.enabled),
  ];

  String _templateLabel(AccountTemplate tpl) =>
      tpl.isMine ? tpl.name : s.t('tpl_${tpl.key}');

  /// 当前字段与所选模板不一致时下拉显示「自定义」
  String get _effectiveTemplateKey {
    final all = [...builtinTemplates(), ...store.myTemplates];
    for (final tpl in all) {
      if (tpl.key == selectedTemplateKey &&
          templateFieldsEqual(_snapshotFields(), tpl.fields)) {
        return tpl.key;
      }
    }
    return 'custom';
  }

  void _applyTemplate(AccountTemplate tpl) {
    // 固定/我的模板只读: 复制字段到当前类别, 之后改字段不影响模板本身
    setState(() {
      selectedTemplateKey = tpl.key;
      fields = tpl.fields.map((f) => f.copy()).toList();
      fieldCtls.clear();
      for (final f in fields) {
        fieldCtls[f] = TextEditingController(text: f.name);
      }
      unsavedAdd = false;
    });
  }

  Future<void> _saveAsMyTemplate() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          s.t('saveAsMyTemplate'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: TextField(
          controller: ctl,
          inputFormatters: maxLen(50),
          autofocus: true,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
          decoration: InputDecoration(
            labelText: s.t('myTemplateName'),
            hintText: s.t('myTemplateNameHint'),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(s.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, ctl.text.trim()),
            child: Text(s.t('confirm')),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final builtinNames = {
      for (final tpl in builtinTemplates())
        for (final lang in ['zh', 'en', 'ja'])
          l10nTable[lang]!['tpl_${tpl.key}'],
    };
    if (builtinNames.contains(name) ||
        store.myTemplates.any((e) => e.name == name)) {
      toast(context, s.t('templateNameTaken'));
      return;
    }
    await store.saveMyTemplate(name, _snapshotFields());
    if (!mounted) return;
    setState(() => selectedTemplateKey = 'my:$name');
    toast(context, s.t('templateSaved'));
  }

  bool get dirty {
    if (unsavedAdd) return true;
    if (nameCtl.text.trim() != widget.category.name.trim()) return true;
    final orig = widget.category.template;
    // 新建类别: 填了名称/改了模板才算; 空名称不保存也不弹
    if (widget.isNew && !savedOnce) {
      if (nameCtl.text.trim().isEmpty) return false;
      return true;
    }
    if (fields.length != orig.length) return true;
    for (var i = 0; i < fields.length; i++) {
      if (fieldCtls[fields[i]]!.text.trim() != orig[i].name ||
          fields[i].type != orig[i].type ||
          fields[i].enabled != orig[i].enabled) {
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    nameCtl = TextEditingController(
      text: widget.category.name == '默认' ? '' : widget.category.name,
    );
    if (widget.category.name == '默认') nameCtl.text = '默认';
    fields = widget.category.template.map((f) => f.copy()).toList();
    for (final f in fields) {
      fieldCtls[f] = TextEditingController(text: f.name);
    }
  }

  /// 保存图标/返回确认保存: 模板类型变更真正生效 (如备注改长文本)
  Future<bool> _save() async {
    final name = nameCtl.text.trim();
    if (name.isEmpty) {
      toast(context, s.t('categoryName'));
      return false;
    }
    final cleaned = <TField>[];
    for (final f in fields) {
      final n = fieldCtls[f]!.text.trim();
      if (n.isNotEmpty) cleaned.add(TField(n, f.type, f.enabled));
    }
    if (widget.isNew && !savedOnce) {
      final c = await store.addCategory(widget.category.kind, name);
      c.template = cleaned;
      await store.saveCategory(c);
      // 保存后就是编辑已有类别, 三点删除随之出现
      widget.category.id = c.id;
      widget.category.name = name;
      widget.category.template = cleaned;
      savedOnce = true;
    } else {
      widget.category.name = name;
      widget.category.template = cleaned;
      await store.saveCategory(widget.category);
    }
    fields = widget.category.template.map((f) => f.copy()).toList();
    fieldCtls.clear();
    for (final f in fields) {
      fieldCtls[f] = TextEditingController(text: f.name);
    }
    unsavedAdd = false;
    if (mounted) toast(context, s.t('savedToast'));
    setState(() {});
    return true;
  }

  Future<void> _back() async {
    if (!dirty) {
      Navigator.pop(context);
      return;
    }
    final choice = await savePromptDlg(context, s.t('unsavedCategory'));
    if (!mounted) return;
    if (choice == 'discard') {
      Navigator.pop(context);
    } else if (choice == 'save') {
      if (await _save() && mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final enabledCount = fields.where((f) => f.enabled).length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: p.bg,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: p.text),
            onPressed: _back,
          ),
          title: Text(
            widget.isNew ? s.t('addCategory') : s.t('edit'),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: p.text,
            ),
          ),
          actions: [
            if (!widget.isNew || savedOnce)
              PopupMenuButton<String>(
                padding: const EdgeInsets.symmetric(vertical: 4),
                icon: Icon(Icons.more_vert, color: p.text),
                onSelected: (v) async {
                  if (v == 'delete') {
                    final ok = await confirmDlg(
                      context,
                      '${s.t('deleteCategory')}?',
                    );
                    if (!mounted || !ok) return;
                    await store.deleteCategory(widget.category);
                    if (context.mounted) Navigator.pop(context);
                  }
                },
                itemBuilder: (_) => [
                  webMenuItem(p, 'delete', s.t('deleteCategory')),
                ],
              ),
            saveIconBtn(p, dirty, () => _save()),
            const SizedBox(width: 10),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
          children: [
            Row(
              children: [
                SizedBox(
                  width: 60,
                  child: Text(
                    s.t('categoryName'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: p.sub,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 36,
                    child: TextField(
                      controller: nameCtl,
                      inputFormatters: maxLen(50),
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(fontSize: 14, color: p.text),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: p.card.computeLuminance() < 0.5
                            ? const Color(0xFF212936)
                            : const Color(0xFFF6F8FB),
                        hintText: s.t('inputHint'),
                        hintStyle: TextStyle(fontSize: 14, color: p.sub),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: p.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: p.border),
                        ),
                        focusedBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(10)),
                          borderSide: BorderSide(color: focusBlue, width: 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (widget.category.kind == Kind.account) ...[
              // 新建类别才有模板下拉; 已创建类别编辑整行去掉, 跟加模板之前一样,
              // 只能编辑自己的模板字段, 不能再选固定模板覆盖
              if (widget.isNew && !savedOnce) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    SizedBox(
                      width: 60,
                      child: Text(
                        s.t('accountTemplate'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: p.sub,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final all = [
                            ...builtinTemplates(),
                            ...store.myTemplates,
                          ];
                          final eff = _effectiveTemplateKey;
                          final label = eff == 'custom'
                              ? s.t('custom')
                              : _templateLabel(
                                  all.firstWhere((e) => e.key == eff),
                                );
                          return WebDropdown<String>(
                            p: p,
                            value: eff,
                            label: label,
                            options: [
                              for (final tpl in all)
                                (tpl.key, _templateLabel(tpl)),
                              if (eff == 'custom') ('custom', s.t('custom')),
                            ],
                            onChanged: (key) {
                              if (key == 'custom') return;
                              final tpl = all.firstWhere((e) => e.key == key);
                              _applyTemplate(tpl); // 选完下面自动变
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 68),
                    TextButton(
                      onPressed: _saveAsMyTemplate,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        s.t('saveAsMyTemplate'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: p.menuTx,
                        ),
                      ),
                    ),
                    if (_effectiveTemplateKey.startsWith('my:'))
                      TextButton(
                        onPressed: () async {
                          final name = _effectiveTemplateKey.substring(3);
                          final ok = await confirmDlg(
                            context,
                            '${s.t('deleteMyTemplate')}?',
                          );
                          if (!ok || !mounted) return;
                          await store.deleteMyTemplate(name);
                          if (mounted) setState(() {});
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          s.t('deleteMyTemplate'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                            color: Color(0xFFD32F2F),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              Text(
                '${s.t('templateFields')}(${fields.length}${s.t('fieldsCount')}$enabledCount)',
                style: TextStyle(fontSize: 14, color: p.text),
              ),
              const SizedBox(height: 8),
              // 表头与字段行同一套四列网格: 名称自适应/类型84/启用50/删除36, 列距8, 表头左对齐同线
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s.t('fieldName'),
                      textAlign: TextAlign.left,
                      style: TextStyle(fontSize: 12.5, color: p.sub),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: Text(
                      s.t('fieldType'),
                      textAlign: TextAlign.left,
                      style: TextStyle(fontSize: 12.5, color: p.sub),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 50,
                    child: Text(
                      s.t('enabled'),
                      textAlign: TextAlign.left,
                      style: TextStyle(fontSize: 12.5, color: p.sub),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const SizedBox(width: 36),
                ],
              ),
              for (final f in fields)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 36,
                          child: TextField(
                            controller: fieldCtls[f],
                            inputFormatters: maxLen(30),
                            onChanged: (_) => setState(() {}),
                            style: TextStyle(fontSize: 14, color: p.text),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: p.card.computeLuminance() < 0.5
                                  ? const Color(0xFF212936)
                                  : const Color(0xFFF6F8FB),
                              hintText: s.t('inputHint'),
                              hintStyle: TextStyle(fontSize: 14, color: p.sub),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.border),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.border),
                              ),
                              focusedBorder: const OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(10),
                                ),
                                borderSide: BorderSide(
                                  color: focusBlue,
                                  width: 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 84,
                        child: WebDropdown<String>(
                          p: p,
                          value: f.type,
                          label: switch (f.type) {
                            'password' => s.t('typePassword'),
                            'bool' => s.t('typeBool'),
                            'longtext' => s.t('typeLongText'),
                            _ => s.t('typeText'),
                          },
                          options: [
                            ('text', s.t('typeText')),
                            ('password', s.t('typePassword')),
                            ('bool', s.t('typeBool')),
                            ('longtext', s.t('typeLongText')),
                          ],
                          onChanged: (v) => setState(() => f.type = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 50,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: webSwitch(p, f.enabled, (v) {
                            if (!v && !canDisableField(fields, f)) {
                              toast(context, s.t('atLeastOneField'));
                              return;
                            }
                            setState(() => f.enabled = v);
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          icon: Icon(
                            Icons.delete_outline,
                            size: 19,
                            color: p.sub,
                          ),
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(36, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: () {
                            // 至少启用一个: 不能删掉最后一个启用字段
                            if (f.enabled && !canDisableField(fields, f)) {
                              toast(context, s.t('atLeastOneField'));
                              return;
                            }
                            setState(() => fields.remove(f));
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              TextButton.icon(
                onPressed: () => setState(() {
                  final f = TField('', 'text', true);
                  fields.add(f);
                  fieldCtls[f] = TextEditingController();
                  unsavedAdd = true; // 空模板字段也算未保存
                }),
                icon: const Icon(Icons.add),
                label: Text(
                  s.t('addField'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  s.t('addFieldOnlyCurrent'),
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.6,
                    fontWeight: FontWeight.w400,
                    color: p.sub,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------- 关于页 (照 IMChat, 只补产品介绍行) ----------------
// 标题栏白底+底边框+chevron 返回42; hero 图标72/名称20/版本只在图标下一次;
// 整卡: 介绍 + 检查更新 + 产品介绍 + 作者, 无卡内版本行, 图标样式不改。
BoxDecoration _aboutCardDecoration(Pal p) => BoxDecoration(
  color: p.card,
  border: Border.all(color: p.border),
  borderRadius: BorderRadius.circular(10),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.04),
      blurRadius: 8,
      offset: const Offset(0, 1),
    ),
  ],
);

AppBar _aboutAppBar(BuildContext context, Pal p, String title) => AppBar(
  backgroundColor: p.card,
  foregroundColor: p.text,
  elevation: 0,
  scrolledUnderElevation: 0,
  shape: Border(bottom: BorderSide(color: p.border)),
  leadingWidth: 42,
  titleSpacing: 0,
  leading: IconButton(
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 42, height: 42),
    icon: Icon(Icons.chevron_left, size: 24, color: p.text),
    onPressed: () => Navigator.pop(context),
  ),
  title: Text(
    title,
    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.text),
  ),
);

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    Widget cardRow({required Widget child, VoidCallback? onTap}) => InkWell(
      onTap: onTap,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: child,
      ),
    );
    Widget labelRow(String label, {VoidCallback? onTap}) => cardRow(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(fontSize: 14, color: p.text)),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 16, color: p.sub),
          ],
        ],
      ),
    );
    Widget divider() => Divider(height: 1, thickness: 1, color: p.border);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: _aboutAppBar(context, p, s.t('about')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 28),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 12, 16),
            child: Column(
              children: [
                SizedBox(
                  width: 72,
                  height: 72,
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/app_icon.png',
                          width: 72,
                          height: 72,
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: p.border, width: 1),
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  s.t('appName'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${s.t('version')} $appVersion',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: p.sub),
                ),
              ],
            ),
          ),
          Container(
            decoration: _aboutCardDecoration(p),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      s.t('aboutBlurb'),
                      style: TextStyle(fontSize: 14, height: 1.6, color: p.sub),
                    ),
                  ),
                  divider(),
                  labelRow(
                    s.t('checkUpdate'),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const VersionPage()),
                    ),
                  ),
                  divider(),
                  // 只补产品介绍行 (主人定): 图标颜色/样式不改, 与整卡其他行一致
                  labelRow(
                    s.t('productIntro'),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ProductIntroPage(),
                      ),
                    ),
                  ),
                  divider(),
                  labelRow(s.t('authorLine')),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- 产品介绍页 (功能介绍, 网页版同结构) ----------------
class ProductIntroPage extends StatelessWidget {
  const ProductIntroPage({super.key});
  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    final sections = <(String, String)>[
      (s.t('featureAccountsTitle'), s.t('featureAccountsBody')),
      (s.t('featureNotesTitle'), s.t('featureNotesBody')),
      (s.t('featureVaultTitle'), s.t('featureVaultBody')),
      (s.t('featureBackupTitle'), s.t('featureBackupBody')),
    ];
    return Scaffold(
      backgroundColor: p.bg,
      appBar: _aboutAppBar(context, p, s.t('productIntro')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 28),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: _aboutCardDecoration(p),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < sections.length; i++) ...[
                  if (i > 0) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, thickness: 1, color: p.border),
                    const SizedBox(height: 12),
                  ],
                  Text(
                    sections[i].$1,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sections[i].$2,
                    style: TextStyle(fontSize: 14, height: 1.6, color: p.sub),
                  ),
                ],
                const SizedBox(height: 12),
                Divider(height: 1, thickness: 1, color: p.border),
                const SizedBox(height: 12),
                Text(
                  s.t('webIntro'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 4),
                InkWell(
                  onTap: () => openExternalUrl(context, introUrl),
                  child: Text(
                    introUrl,
                    style: TextStyle(fontSize: 14, height: 1.6, color: p.menuTx),
                  ),
                ),
                const SizedBox(height: 12),
                Divider(height: 1, thickness: 1, color: p.border),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () => openExternalUrl(context, githubUrl),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        s.t('githubAddress'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.text,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            githubUrl,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.25,
                              color: p.menuTx,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- 版本页 (照 IMChat 版本更新页) ----------------
// 设置只留一个「关于」行点进来: 上卡当前版本+本版更新说明,
// 下卡检查更新流程: 检查中/已是最新/发现新版本(说明+确认更新/取消)/
// 下载进度/失败重试/继续安装。不再单独加检查更新行。
enum _UpdatePhase { idle, checking, upToDate, available, downloading, error }

// 检查更新失败带明确文案 (如仓库未建/无 release 的 404), 不能点完没反应
class _CheckFailed implements Exception {
  final String message;
  const _CheckFailed(this.message);
}

class VersionPage extends StatefulWidget {
  const VersionPage({super.key});
  @override
  State<VersionPage> createState() => _VersionPageState();
}

class _VersionPageState extends State<VersionPage>
    with WidgetsBindingObserver {
  _UpdatePhase _phase = _UpdatePhase.idle;
  ({String tag, String url, String notes, String assetName, bool isApk})? _rel;
  String? _error;
  double? _progress;
  String? _downloadedPath; // 已下载待安装 (没权限时继续安装不重下)
  bool _pendingAutoInstall = false; // 已跳安装权限/安装器, 返回后自动续装一次
  bool _leftApp = false; // 真的离开过 App (防刚跳出还没走就误触发)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftApp = true;
      return;
    }
    if (state != AppLifecycleState.resumed || !_leftApp) return;
    _leftApp = false;
    final path = _downloadedPath;
    if (!_pendingAutoInstall || path == null) return;
    if (_phase != _UpdatePhase.available) return;
    // 只自动续装一次: 续装再跳权限/安装器后返回不再自动跳, 防来回循环;
    // 没装成页内仍有「继续安装」可手动点。
    _pendingAutoInstall = false;
    _install(path, auto: true);
  }

  Future<void> _check() async {
    if (_phase == _UpdatePhase.checking || _phase == _UpdatePhase.downloading) {
      return;
    }
    setState(() {
      _phase = _UpdatePhase.checking;
      _error = null;
    });
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client
            .getUrl(Uri.parse(updateApiUrl))
            .timeout(const Duration(seconds: 15));
        req.headers.set(HttpHeaders.acceptHeader, 'application/json');
        req.headers.set(HttpHeaders.userAgentHeader, 'SuiXinNote/$appVersion');
        final resp = await req.close().timeout(const Duration(seconds: 15));
        final body = await resp.transform(utf8.decoder).join();
        if (resp.statusCode == 404) {
          throw _CheckFailed(s.t('updateNotPublished'));
        }
        if (resp.statusCode != 200) {
          throw HttpException('HTTP ${resp.statusCode}');
        }
        final rel = parseLatestRelease(jsonDecode(body));
        if (rel == null) throw const FormatException('bad release json');
        if (!mounted) return;
        setState(() {
          _rel = rel;
          _phase = compareVersions(rel.tag, appVersion) > 0
              ? _UpdatePhase.available
              : _UpdatePhase.upToDate;
        });
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = e is _CheckFailed ? e.message : s.t('updateCheckFailed');
      });
    }
  }

  Future<void> _download() async {
    final rel = _rel;
    if (rel == null || _phase == _UpdatePhase.downloading) return;
    if (!rel.isApk) {
      await SharePlus.instance.share(
        ShareParams(text: rel.url, subject: s.t('updateAvailable')),
      );
      return;
    }
    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = null;
      _error = null;
    });
    try {
      final dir =
          await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
      final updateDir = Directory('${dir.path}/update');
      await updateDir.create(recursive: true);
      final file = File(
        '${updateDir.path}/${updateApkFileName(rel.tag, rel.assetName)}',
      );
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client
            .getUrl(Uri.parse(rel.url))
            .timeout(const Duration(seconds: 15));
        req.headers.set(HttpHeaders.userAgentHeader, 'SuiXinNote/$appVersion');
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode != 200) {
          throw HttpException('HTTP ${resp.statusCode}');
        }
        final total = resp.contentLength;
        var received = 0;
        final sink = file.openWrite();
        try {
          await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
            sink.add(chunk);
            received += chunk.length;
            if (total > 0 && mounted) {
              setState(() => _progress = received / total);
            }
          }
        } finally {
          await sink.close();
        }
        if (total > 0 && received != total) {
          throw const HttpException('incomplete download');
        }
      } finally {
        client.close(force: true);
      }
      _downloadedPath = file.path;
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.available);
      await _install(file.path);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _error = s.t('downloadFailed');
      });
    }
  }

  Future<void> _install(String path, {bool auto = false}) async {
    String? r;
    try {
      r = await _exportChannel.invokeMethod<String>('installApk', {
        'path': path,
      });
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    if (r == 'installing' || r == 'permission') {
      // 已跳到安装器/安装权限页: 返回 App 后自动续装, 不用再点。
      // auto 续装本身不再挂待办, 只自动一次防循环。
      if (!auto) _pendingAutoInstall = true;
      if (r == 'installing') toast(context, s.t('installingUpdate'));
      if (r == 'permission') {
        setState(() => _error = s.t('installPermissionHint'));
      } else if (_error != null) {
        setState(() => _error = null);
      }
    } else {
      _pendingAutoInstall = false;
      // 打开失败: 页内留「继续安装」手动重试
      setState(() => _error = s.t('installPermissionHint'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    Widget card(List<Widget> children) => Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: _aboutCardDecoration(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
    // 整宽44: 主按钮菜单色实心, 次按钮白底边框, 字号14
    Widget btn(String label, VoidCallback? onPressed, {bool primary = false}) =>
        SizedBox(
          width: double.infinity,
          height: 44,
          child: primary
              ? ElevatedButton(
                  onPressed: onPressed,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.menuBg,
                    foregroundColor: p.menuTx,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(label, style: const TextStyle(fontSize: 14)),
                )
              : OutlinedButton(
                  onPressed: onPressed,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: p.card,
                    foregroundColor: p.text,
                    side: BorderSide(color: p.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(label, style: const TextStyle(fontSize: 14)),
                ),
        );
    Widget status(String text, {Color? color, FontWeight? weight}) => Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 14,
        height: 1.6,
        fontWeight: weight,
        color: color ?? p.text,
      ),
    );
    final rel = _rel;
    final newTag = rel?.tag.replaceFirst(RegExp(r'^[vV]'), '') ?? '';
    return Scaffold(
      backgroundColor: p.bg,
      appBar: _aboutAppBar(context, p, s.t('versionUpdate')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 28),
        children: [
          card([
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.t('currentVersionLabel'),
                    style: TextStyle(fontSize: 14, color: p.sub),
                  ),
                ),
                Text(
                  appVersion,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
              ],
            ),
          ]),
          const SizedBox(height: 8),
          card([
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                s.t('releaseNotes'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.text,
                ),
              ),
            ),
            Text(
              currentReleaseNotes,
              style: TextStyle(fontSize: 14, height: 1.6, color: p.text),
            ),
          ]),
          const SizedBox(height: 12),
          switch (_phase) {
            _UpdatePhase.idle => btn(s.t('checkUpdate'), _check, primary: true),
            _UpdatePhase.checking => Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.menuBg,
                  ),
                ),
                const SizedBox(width: 8),
                status(s.t('checkingUpdate')),
              ],
            ),
            _UpdatePhase.upToDate => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status(s.t('upToDate')),
                const SizedBox(height: 12),
                btn(s.t('checkUpdate'), _check, primary: true),
              ],
            ),
            _UpdatePhase.available => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status(
                  s
                      .t('updateAvailableBody')
                      .replaceAll('{v}', newTag)
                      .replaceAll('{cur}', appVersion),
                  weight: FontWeight.w600,
                ),
                const SizedBox(height: 8),
                Text(
                  '${s.t('releaseNotes')}\n${rel == null || rel.notes.isEmpty ? s.t('noReleaseNotes') : rel.notes}',
                  style: TextStyle(fontSize: 14, height: 1.6, color: p.sub),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  status(_error!, color: const Color(0xFFD64545)),
                ],
                const SizedBox(height: 12),
                btn(
                  _downloadedPath != null
                      ? s.t('continueInstall')
                      : s.t('confirmUpdate'),
                  () => _downloadedPath != null
                      ? _install(_downloadedPath!)
                      : _download(),
                  primary: true,
                ),
                const SizedBox(height: 8),
                btn(
                  s.t('cancel'),
                  () => setState(() {
                    _pendingAutoInstall = false;
                    _phase = _UpdatePhase.idle;
                  }),
                ),
              ],
            ),
            _UpdatePhase.downloading => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status(s.t('downloadingUpdate')),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: _progress,
                    minHeight: 8,
                    color: p.menuBg,
                    backgroundColor: p.border,
                  ),
                ),
                const SizedBox(height: 8),
                status(
                  _progress == null
                      ? '…'
                      : '${(_progress! * 100).toStringAsFixed(0)}%',
                  color: p.sub,
                ),
              ],
            ),
            _UpdatePhase.error => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                status(
                  _error ?? s.t('updateCheckFailed'),
                  color: const Color(0xFFD64545),
                ),
                const SizedBox(height: 12),
                btn(
                  _rel == null ? s.t('retry') : s.t('retryDownload'),
                  _rel == null ? _check : _download,
                  primary: true,
                ),
                const SizedBox(height: 8),
                btn(
                  s.t('cancel'),
                  () => setState(() => _phase = _UpdatePhase.idle),
                ),
              ],
            ),
          },
        ],
      ),
    );
  }
}

// ---------------- 设置 (按网页版布局: 五分组卡片) ----------------
class SettingsPage extends StatefulWidget {
  final bool active; // 当前底部页, 顺序页返回只在设置页生效
  const SettingsPage({super.key, this.active = true});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _showOrder = false;

  @override
  void initState() {
    super.initState();
    backHandlers.add(_handleBack);
  }

  @override
  void dispose() {
    backHandlers.remove(_handleBack);
    super.dispose();
  }

  @override
  void didUpdateWidget(SettingsPage old) {
    super.didUpdateWidget(old);
    // 点底部任意项离开排序页, 回来是设置主页
    if (!widget.active && _showOrder) _showOrder = false;
  }

  // 二级菜单返回: 顺序页先回设置主页, 不退出软件
  bool _handleBack() {
    if (!widget.active || !_showOrder) return false;
    setState(() => _showOrder = false);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final st = store.settings;
        if (_showOrder) return _orderView(p);
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 0, 0, 4),
              child: Text(
                s.t('settings'),
                style: TextStyle(fontSize: 16, color: p.text),
              ),
            ),
            _group(p, s.t('general'), [
              _row(
                p,
                Icons.monitor_outlined,
                s.t('displaySettings'),
                sub: s.t('displaySub'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DisplayPage()),
                ),
              ),
              _row(
                p,
                Icons.view_agenda_outlined,
                s.t('listStyle'),
                sub: s.t('listStyleSub'),
                trailing: Text(
                  s.t(
                    st.listStyle == 'table'
                        ? 'listStyleTable'
                        : 'listStyleCard',
                  ),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 14, color: p.sub),
                ),
                onTap: () => _choose(
                  context,
                  s.t('listStyle'),
                  [
                    ('card', s.t('listStyleCard')),
                    ('table', s.t('listStyleTable')),
                  ],
                  st.listStyle,
                  (v) async {
                    st.listStyle = v;
                    await store.saveSetting('listStyle', v);
                  },
                ),
              ),
              _switchRow(
                p,
                Icons.list,
                s.t('expandOnOpen'),
                s.t('expandOnOpenSub'),
                st.expandOnOpen,
                (v) async {
                  st.expandOnOpen = v;
                  setState(() {}); // 开关即时反馈, 不等落库
                  await store.saveSetting('expandOnOpen', v ? '1' : '0');
                },
              ),
              _switchRow(
                p,
                Icons.layers_outlined,
                s.t('showCategories'),
                s.t('showCategoriesSub'),
                st.showCategories,
                (v) async {
                  st.showCategories = v;
                  setState(() {}); // 开关即时反馈, 不等落库
                  await store.saveSetting('showCategories', v ? '1' : '0');
                },
              ),
              _row(
                p,
                Icons.language_outlined,
                s.t('language'),
                trailing: Text(
                  _langName(st.language),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 14, color: p.sub),
                ),
                onTap: () => _choose(
                  context,
                  s.t('language'),
                  [
                    ('system', s.t('followSystem')),
                    ('zh', '简体中文'),
                    ('en', 'English'),
                    ('ja', '日本語'),
                  ],
                  st.language,
                  (v) async {
                    st.language = v;
                    await store.saveSetting('language', v);
                  },
                ),
              ),
            ]),
            _group(p, s.t('bottomMenu'), [
              _row(
                p,
                Icons.swap_vert_outlined,
                s.t('bottomOrder'),
                onTap: () => setState(() => _showOrder = true),
              ),
            ]),
            _group(p, s.t('security'), [
              _switchRow(
                p,
                Icons.visibility_outlined,
                s.t('passwordVisible'),
                s.t('passwordVisibleSub'),
                st.passwordVisible,
                (v) async {
                  st.passwordVisible = v;
                  setState(() {}); // 开关即时反馈, 不等落库
                  await store.saveSetting('passwordVisible', v ? '1' : '0');
                },
              ),
              // 保险箱管理: 移除自动锁定/修改口令, 图案+指纹+密码+提示
              _row(
                p,
                Icons.lock_outlined,
                s.t('vaultManage'),
                sub: s.t('vaultManageSub'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const VaultManagePage()),
                ),
              ),
            ]),
            _group(p, s.t('dataGroup'), [
              _row(
                p,
                Icons.download_outlined,
                s.t('exportData'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ExportPage()),
                ),
              ),
              _row(
                p,
                Icons.backup_outlined,
                s.t('backupRestore'),
                trailing: Text(
                  s.t(
                    st.backupScope == 'data'
                        ? 'backupScopeData'
                        : 'backupScopeAll',
                  ),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 14, color: p.sub),
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const BackupPage()),
                ),
              ),
              _row(
                p,
                Icons.upload_outlined,
                s.t('importData'),
                sub: s.t('importSub'),
                onTap: () async {
                  final files = await FilePicker.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: ['json', 'sxn'],
                  );
                  if (files.isEmpty || files.first.path == null) return;
                  var text = await File(files.first.path!).readAsString();
                  if (isEncryptedExport(text)) {
                    if (!context.mounted) return;
                    final pw = await promptPasswordDlg(context);
                    if (pw == null) return;
                    try {
                      text = utf8.decode(decryptExport(text, pw).bytes);
                    } catch (_) {
                      if (context.mounted) {
                        toast(context, s.t('wrongPassword'));
                      }
                      return;
                    }
                  }
                  final n = await store.importJson(text);
                  if (context.mounted) {
                    toast(context, '${s.t('importDone')}: $n');
                  }
                },
              ),
            ]),
            // 关于区 (照网页版): 板块标题「关于」+ 一个关于行, 点进关于页;
            // 版本说明/检查更新/下载都在关于/版本页里, 不再单独加行
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
              child: Text(
                s.t('about'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: p.sub,
                ),
              ),
            ),
            InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AboutPage()),
              ),
              child: Container(
                height: 46,
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: _aboutCardDecoration(p),
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: Icon(Icons.info_outlined, size: 18, color: p.sub),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.t('about'),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          height: 1.25,
                          color: p.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.chevron_right, size: 16, color: p.sub),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _langName(String v) => switch (v) {
    'zh' => '简体中文',
    'en' => 'English',
    'ja' => '日本語',
    _ => s.t('followSystem'),
  };

  Widget _groupTitle(Pal p, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 11.5,
        height: 1.25,
        fontWeight: FontWeight.w400,
        color: p.sub,
      ),
    ),
  );

  // 列表样式统一: 卡片每行独立间隙8; 表格行连成整块。板块标题不用规则,
  // 两种样式下都是块外普通小字, 只有标题下面的行切换。
  Widget _group(Pal p, String title, List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title.isNotEmpty) _groupTitle(p, title),
      for (var i = 0; i < rows.length; i++)
        _RowPos(index: i, count: rows.length, child: rows[i]),
    ],
  );

  String _tabName(String k) => switch (k) {
    'note' => s.t('notes'),
    'categories' => s.t('categories'),
    'settings' => s.t('settings'),
    _ => s.t('accounts'),
  };

  IconData _tabIcon(String k) => switch (k) {
    'note' => Icons.bookmark_border,
    'categories' => Icons.layers_outlined,
    'settings' => Icons.settings_outlined,
    _ => Icons.badge_outlined,
  };

  // 底部菜单顺序单独页 (网页版): 四项都能长按拖动, 松手立即生效,
  // 页面在设置内打开不盖底部菜单, 拖动时下面同步换位看得见
  Widget _orderView(Pal p) {
    final order = store.settings.bottomOrder;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      children: [
        Row(
          children: [
            InkWell(
              onTap: () => setState(() => _showOrder = false),
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(Icons.arrow_back, size: 22, color: p.text),
              ),
            ),
            Text(
              s.t('bottomOrder'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 2),
          child: Text(
            s.t('bottomOrderHint'),
            style: TextStyle(fontSize: 11.5, color: p.sub),
          ),
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (oldI, newI) async {
            final moved = order.removeAt(oldI);
            order.insert(newI, moved);
            setState(() {});
            await store.saveSetting('bottomOrder', order.join(','));
          },
          children: [
            for (var i = 0; i < order.length; i++)
              ReorderableDelayedDragStartListener(
                key: ValueKey('bottom-${order[i]}'),
                index: i,
                child: Container(
                  height: 46,
                  margin: listRowMargin(i),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: listRowDecoration(
                    p,
                    index: i,
                    count: order.length,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(_tabIcon(order[i]), size: 18, color: p.sub),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _tabName(order[i]),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ),
                      Text(
                        s.t('bottomPos').replaceAll('{n}', '${i + 1}'),
                        style: TextStyle(fontSize: 11.5, color: p.sub),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.drag_handle, size: 18, color: p.sub),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _row(
    Pal p,
    IconData icon,
    String label, {
    String? sub,
    Widget? trailing,
    VoidCallback? onTap,
    bool chevron = true,
  }) {
    return Builder(
      builder: (context) {
        final (index, count) = _RowPos.of(context);
        return InkWell(
          onTap: onTap,
          child: Container(
            height: 46,
            margin: listRowMargin(index),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: listRowDecoration(p, index: index, count: count),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(icon, size: 18, color: p.sub),
                ), // 灰色线条, 无背景
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.15,
                          color: p.text,
                        ),
                      ),
                      if (sub != null)
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.15,
                            color: p.sub,
                          ),
                        ),
                    ],
                  ),
                ),
                ?trailing,
                if (chevron && onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 16, color: p.sub),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _switchRow(
    Pal p,
    IconData icon,
    String label,
    String sub,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return _row(
      p,
      icon,
      label,
      sub: sub,
      chevron: false,
      trailing: _webSwitch(p, value, onChanged),
    );
  }

  Widget _webSwitch(Pal p, bool value, ValueChanged<bool> onChanged) =>
      webSwitch(p, value, onChanged);
}

Future<void> _choose(
  BuildContext context,
  String title,
  List<(String, String)> options,
  String current,
  ValueChanged<String> onPick,
) async {
  final p = pal(context);
  final dark = Theme.of(context).brightness == Brightness.dark;
  final chosen = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: dark ? const Color(0xFF1A2029) : Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: p.text,
                ),
              ),
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) Divider(height: 1, color: p.border),
              InkWell(
                onTap: () => Navigator.pop(c, options[i].$1),
                child: SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          options[i].$2,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                            color: options[i].$1 == current ? p.menuTx : p.text,
                          ),
                        ),
                      ),
                      if (options[i].$1 == current)
                        Icon(Icons.check, size: 18, color: p.menuTx),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            InkWell(
              onTap: () => Navigator.pop(c),
              child: Container(
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xFF212936)
                      : const Color(0xFFF6F8FB),
                  border: Border.all(color: p.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  s.t('cancel'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (chosen != null) onPick(chosen);
}

// ---------------- 显示设置 ----------------
class DisplayPage extends StatelessWidget {
  const DisplayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final st = store.settings;
        final rows = <Widget>[
          _item(
            p,
            Icons.wb_sunny_outlined,
            s.t('theme'),
            switch (st.themeMode) {
              'light' => s.t('themeLight'),
              'dark' => s.t('themeDark'),
              _ => s.t('themeSystem'),
            },
            () => _choose(
              context,
              s.t('theme'),
              [
                ('system', s.t('themeSystem')),
                ('light', s.t('themeLight')),
                ('dark', s.t('themeDark')),
              ],
              st.themeMode,
              (v) async {
                st.themeMode = v;
                await store.saveSetting('themeMode', v);
              },
            ),
          ),
          _item(
            p,
            Icons.palette_outlined,
            s.t('bgColor'),
            st.bgKey == 'custom'
                ? s.t('custom')
                : s.t('bg${st.bgKey[0].toUpperCase()}${st.bgKey.substring(1)}'),
            () => _colorSheet(context, isMenu: false),
            dot: p.bg,
          ),
          _item(
            p,
            Icons.view_module_outlined,
            s.t('menuColor'),
            st.menuKey == 'custom'
                ? s.t('custom')
                : s.t(
                    'menu${st.menuKey[0].toUpperCase()}${st.menuKey.substring(1)}',
                  ),
            () => _colorSheet(context, isMenu: true),
            sub: s.t('menuColorSub'),
            dot: p.menuBg,
          ),
          _item(
            p,
            Icons.text_fields_outlined,
            s.t('fontSize'),
            switch (st.fontSize) {
              'small' => s.t('fontSmall'),
              'large' => s.t('fontLarge'),
              'xlarge' => s.t('fontXLarge'),
              _ => s.t('fontStandard'),
            },
            () => _choose(
              context,
              s.t('fontSize'),
              [
                ('small', s.t('fontSmall')),
                ('standard', s.t('fontStandard')),
                ('large', s.t('fontLarge')),
                ('xlarge', s.t('fontXLarge')),
              ],
              st.fontSize,
              (v) async {
                st.fontSize = v;
                await store.saveSetting('fontSize', v);
              },
            ),
          ),
        ];
        return Scaffold(
          appBar: AppBar(
            backgroundColor: p.card,
            elevation: 0,
            shape: Border(bottom: BorderSide(color: p.border)),
            leading: IconButton(
              icon: Icon(Icons.arrow_back, color: p.text),
              onPressed: () => Navigator.pop(context),
            ),
            title: Text(
              s.t('displaySettings'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
            children: [
              for (var i = 0; i < rows.length; i++)
                _RowPos(index: i, count: rows.length, child: rows[i]),
            ],
          ),
        );
      },
    );
  }

  Widget _item(
    Pal p,
    IconData icon,
    String label,
    String value,
    VoidCallback onTap, {
    String? sub,
    Color? dot,
  }) {
    return Builder(
      builder: (context) {
        final (index, count) = _RowPos.of(context);
        return InkWell(
          onTap: onTap,
          child: Container(
            height: 46,
            margin: listRowMargin(index),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: listRowDecoration(p, index: index, count: count),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(icon, size: 18, color: p.sub),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.15,
                          color: p.text,
                        ),
                      ),
                      if (sub != null)
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.15,
                            color: p.sub,
                          ),
                        ),
                    ],
                  ),
                ),
                if (dot != null) ...[
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: dot,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.border),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(value, style: TextStyle(fontSize: 14, color: p.sub)),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 16, color: p.sub),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _colorSheet(BuildContext context, {required bool isMenu}) async {
    final st = store.settings;
    final oldKey = isMenu ? st.menuKey : st.bgKey;
    final oldCustom = isMenu ? st.menuCustom : st.bgCustom;
    var tempKey = oldKey;
    int? tempCustom = oldCustom;
    var confirmed = false;
    final dark = Theme.of(context).brightness == Brightness.dark;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) {
          void applyTemp() {
            // 只预览不落库: 点完成才保存, 取消/系统返回/下滑关闭恢复原色
            if (isMenu) {
              st.menuKey = tempKey;
              st.menuCustom = tempCustom;
            } else {
              st.bgKey = tempKey;
              st.bgCustom = tempCustom;
            }
            store.notifyPreview();
          }

          final entries = isMenu
              ? [
                  for (final preset in menuPresets)
                    (
                      preset.key,
                      s.t(
                        'menu${preset.key[0].toUpperCase()}${preset.key.substring(1)}',
                      ),
                      dark ? preset.bgDark : preset.bg,
                      dark ? preset.txDark : preset.tx,
                    ),
                ]
              : [
                  for (final e in bgPresets.entries)
                    (
                      e.key,
                      s.t('bg${e.key[0].toUpperCase()}${e.key.substring(1)}'),
                      dark ? e.value.$2 : e.value.$1,
                      pal(c).text,
                    ),
                ];
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isMenu ? s.t('menuColor') : s.t('bgColor'),
                    style: const TextStyle(fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  if (isMenu)
                    // 底部菜单预览条
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        border: Border.all(color: pal(c).border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          for (final (icon, label, on) in [
                            (
                              Icons.account_circle_outlined,
                              s.t('accounts'),
                              true,
                            ),
                            (Icons.note_alt_outlined, s.t('notes'), false),
                            (Icons.folder_outlined, s.t('categories'), false),
                            (Icons.settings_outlined, s.t('settings'), false),
                          ])
                            Column(
                              children: [
                                Icon(
                                  icon,
                                  size: 22,
                                  color: on
                                      ? (pal(c).menuTx == Colors.white
                                            ? pal(c).menuBg
                                            : pal(c).menuTx)
                                      : pal(c).sub,
                                ),
                                Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: on
                                        ? (pal(c).menuTx == Colors.white
                                              ? pal(c).menuBg
                                              : pal(c).menuTx)
                                        : pal(c).sub,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final e in entries)
                        InkWell(
                          onTap: () {
                            tempKey = e.$1;
                            applyTemp();
                            setSheet(() {});
                          },
                          child: Column(
                            children: [
                              Container(
                                width: 52,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: e.$3,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: tempKey == e.$1
                                        ? e.$4
                                        : pal(c).border,
                                    width: tempKey == e.$1 ? 2 : 1,
                                  ),
                                ),
                                child: tempKey == e.$1
                                    ? Icon(Icons.check, color: e.$4, size: 20)
                                    : null,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                e.$2,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ],
                          ),
                        ),
                      InkWell(
                        onTap: () async {
                          final color = await _pickCustomColor(
                            c,
                            Color(
                              tempCustom ??
                                  (isMenu
                                      ? pal(c).menuBg.toARGB32()
                                      : pal(c).bg.toARGB32()),
                            ),
                          );
                          if (color != null) {
                            tempKey = 'custom';
                            tempCustom = color.toARGB32();
                            applyTemp();
                            setSheet(() {});
                          }
                        },
                        child: Column(
                          children: [
                            Container(
                              width: 52,
                              height: 40,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Colors.red,
                                    Colors.orange,
                                    Colors.green,
                                    Colors.blue,
                                    Colors.purple,
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: tempKey == 'custom'
                                      ? pal(c).text
                                      : pal(c).border,
                                  width: tempKey == 'custom' ? 2 : 1,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              s.t('custom'),
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          // 取消恢复原色 (关闭后统一回滚)
                          onPressed: () => Navigator.pop(c),
                          child: Text(s.t('cancel')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: pal(c).fabBg,
                          ),
                          onPressed: () {
                            confirmed = true;
                            Navigator.pop(c);
                          },
                          child: Text(s.t('done')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (confirmed) {
      await store.saveSetting(isMenu ? 'menuKey' : 'bgKey', tempKey);
      await store.saveSetting(
        isMenu ? 'menuCustom' : 'bgCustom',
        '${tempCustom ?? ''}',
      );
    } else {
      // 返回/取消/下滑关闭: 恢复原色, 不保留预览
      if (isMenu) {
        st.menuKey = oldKey;
        st.menuCustom = oldCustom;
      } else {
        st.bgKey = oldKey;
        st.bgCustom = oldCustom;
      }
      store.notifyPreview();
    }
  }

  Future<Color?> _pickCustomColor(BuildContext context, Color initial) async {
    var r = (initial.r * 255).round().toDouble();
    var g = (initial.g * 255).round().toDouble();
    var b = (initial.b * 255).round().toDouble();
    return showDialog<Color>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDlg) {
          final color = Color.fromARGB(255, r.round(), g.round(), b.round());
          Widget slider(String label, double v, ValueChanged<double> f) => Row(
            children: [
              SizedBox(width: 24, child: Text(label)),
              Expanded(
                child: Slider(
                  value: v,
                  min: 0,
                  max: 255,
                  onChanged: (x) {
                    f(x);
                    setDlg(() {});
                  },
                ),
              ),
              SizedBox(width: 36, child: Text('${v.round()}')),
            ],
          );
          return AlertDialog(
            title: Text(s.t('custom')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                slider('R', r, (v) => r = v),
                slider('G', g, (v) => g = v),
                slider('B', b, (v) => b = v),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(s.t('cancel')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, color),
                child: Text(s.t('done')),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------- 保险柜 ----------------
/// 九宫格图案: 按住滑动连接至少4点, 也可逐个点选
class PatternGrid extends StatefulWidget {
  final ValueChanged<List<int>> onDone;
  const PatternGrid({super.key, required this.onDone});
  @override
  State<PatternGrid> createState() => _PatternGridState();
}

class _PatternGridState extends State<PatternGrid> {
  final points = <int>[];
  Offset? current;
  static const size = 216.0;
  Offset center(int i) => Offset(36 + (i % 3) * 72.0, 36 + (i ~/ 3) * 72.0);
  void _hit(Offset pos) {
    for (var i = 0; i < 9; i++) {
      if ((pos - center(i)).distance < 30 && !points.contains(i)) {
        setState(() => points.add(i));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onPanStart: (d) => _hit(d.localPosition),
          onPanUpdate: (d) {
            current = d.localPosition;
            _hit(d.localPosition);
            setState(() {});
          },
          onPanEnd: (_) {
            current = null;
            if (points.isNotEmpty) widget.onDone(List.of(points));
            setState(() => points.clear());
          },
          onTapUp: (d) => _hit(d.localPosition),
          child: SizedBox(
            width: size,
            height: size,
            child: CustomPaint(
              painter: _PatternPainter(points, current, p),
              child: Stack(
                children: [
                  for (var i = 0; i < 9; i++)
                    Positioned(
                      left: center(i).dx - 28,
                      top: center(i).dy - 28,
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Center(
                          child: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: points.contains(i) ? p.menuTx : p.card,
                              border: Border.all(
                                color: points.contains(i) ? p.menuTx : p.sub,
                                width: 2,
                              ),
                              boxShadow: points.contains(i)
                                  ? [
                                      BoxShadow(
                                        color: p.menuBg,
                                        spreadRadius: 7,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: () => setState(() => points.clear()),
              child: Text(s.t('clearPattern')),
            ),
            TextButton(
              onPressed: points.isEmpty
                  ? null
                  : () {
                      widget.onDone(List.of(points));
                      setState(() => points.clear());
                    },
              child: Text(s.t('done')),
            ),
          ],
        ),
      ],
    );
  }
}

class _PatternPainter extends CustomPainter {
  final List<int> points;
  final Offset? current;
  final Pal p;
  _PatternPainter(this.points, this.current, this.p);
  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = p.menuTx.withValues(alpha: 0.75)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    Offset center(int i) => Offset(36 + (i % 3) * 72.0, 36 + (i ~/ 3) * 72.0);
    for (var i = 0; i + 1 < points.length; i++) {
      canvas.drawLine(center(points[i]), center(points[i + 1]), paint);
    }
    if (current != null) {
      canvas.drawLine(center(points.last), current!, paint);
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) => true;
}

/// 返回 (是否解锁, 失败原因文案); 失败原因要在弹窗内显示,
/// 不能用 toast (SnackBar 被底部弹窗挡住, 点了像没反应)
Future<(bool, String?)> _fingerprintUnlock(BuildContext context) async {
  try {
    final auth = LocalAuthentication();
    final available = await auth.getAvailableBiometrics();
    if (available.isEmpty) {
      return (false, s.t('fingerprintNotEnrolled'));
    }
    final ok = await auth.authenticate(
      localizedReason: s.t('fingerprintReason'),
      biometricOnly: true,
      persistAcrossBackgrounding: true,
    );
    return (ok, ok ? null : s.t('fingerprintFailed'));
  } catch (e) {
    return (false, '${s.t('fingerprintUnavailable')} ($e)');
  }
}

/// 打开保险柜必须先解锁; 首次先设置图案和密码 (指纹默认开启)
Future<bool> ensureVaultUnlocked(BuildContext context) async {
  if (store.vaultUnlocked) return true;
  if (!store.vaultLock.configured) return true; // 没设任何解锁方式直接进
  if (!context.mounted) return false;
  final ok = await _vaultUnlockSheet(context);
  if (ok) {
    store.vaultUnlocked = true;
    if (context.mounted) toast(context, s.t('vaultUnlockedToast'));
  }
  return ok;
}

Widget _sheetShell(
  BuildContext context,
  String title,
  String hint,
  List<Widget> children,
) {
  final p = pal(context);
  return SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        18,
        18,
        18,
        18 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              hint,
              style: TextStyle(fontSize: 14, height: 1.6, color: p.sub),
            ),
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    ),
  );
}

Future<bool> _vaultUnlockSheet(BuildContext context) async {
  final lock = store.vaultLock;
  final pwCtl = TextEditingController();
  final hintCtl = TextEditingController();
  var showHint = false;
  String? fpError;
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setSheet) {
        final p = pal(c);
        return _sheetShell(c, s.t('unlockVault'), s.t('unlockVaultSub'), [
          if (lock.patternHash != null) ...[
            Text(
              s.t('drawPattern'),
              style: TextStyle(fontSize: 13, color: p.sub),
            ),
            PatternGrid(
              onDone: (points) {
                if (!patternValid(points)) {
                  toast(c, s.t('patternTooShort'));
                } else if (store.checkVaultPattern(points)) {
                  Navigator.pop(c, true);
                } else {
                  toast(c, s.t('patternWrong'));
                }
              },
            ),
          ],
          if (lock.fingerprint) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final (ok, err) = await _fingerprintUnlock(c);
                  if (ok) {
                    if (c.mounted) Navigator.pop(c, true);
                  } else if (c.mounted) {
                    setSheet(() => fpError = err);
                  }
                },
                icon: Icon(Icons.fingerprint, size: 26, color: p.menuTx),
                label: Text(s.t('fingerprintUnlock')),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
          if (fpError != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                fpError!,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: Color(0xFFD32F2F),
                ),
              ),
            ),
          ],
          if (lock.passwordHash != null) ...[
            const SizedBox(height: 14),
            TextField(
              controller: pwCtl,
              inputFormatters: maxLen(500),
              obscureText: true,
              decoration: InputDecoration(
                labelText: s.t('vaultPassword'),
                hintText: s.t('enterVaultPassword'),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onSubmitted: (_) {
                if (store.checkVaultPassword(pwCtl.text)) {
                  Navigator.pop(c, true);
                } else {
                  toast(c, s.t('passwordWrong'));
                }
              },
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  side: BorderSide(color: p.menuTx),
                  foregroundColor: p.menuTx,
                ),
                onPressed: () {
                  if (store.checkVaultPassword(pwCtl.text)) {
                    Navigator.pop(c, true);
                  } else {
                    toast(c, s.t('passwordWrong'));
                  }
                },
                child: Text(s.t('confirm')),
              ),
            ),
            if (lock.hintAnswerHash != null)
              TextButton(
                onPressed: () => setSheet(() => showHint = !showHint),
                child: Text(s.t('forgotUseHint')),
              ),
            if (showHint) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  lock.hintQuestion,
                  style: TextStyle(fontSize: 14, color: p.text),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: hintCtl,
                inputFormatters: maxLen(500),
                decoration: InputDecoration(
                  hintText: s.t('answerHint'),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton(
                  onPressed: () {
                    if (store.checkVaultHintAnswer(hintCtl.text)) {
                      Navigator.pop(c, true);
                    } else {
                      toast(c, s.t('hintWrong'));
                    }
                  },
                  child: Text(s.t('confirm')),
                ),
              ),
            ],
          ],
        ]);
      },
    ),
  );
  return result ?? false;
}

/// 设置/修改图案: 两遍确认, 至少4点
Future<void> _setPatternSheet(BuildContext context) async {
  List<int>? first;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setSheet) {
        final p = pal(c);
        return _sheetShell(
          c,
          store.vaultLock.patternHash == null
              ? s.t('setPattern')
              : s.t('changePattern'),
          first == null ? s.t('drawPattern') : s.t('patternAgain'),
          [
            PatternGrid(
              onDone: (points) async {
                if (!patternValid(points)) {
                  toast(c, s.t('patternTooShort'));
                  return;
                }
                if (first == null) {
                  first = points;
                  setSheet(() {});
                } else if (first!.join('-') == points.join('-')) {
                  await store.setVaultPattern(points);
                  if (c.mounted) Navigator.pop(c);
                } else {
                  first = null;
                  toast(c, s.t('patternMismatch'));
                  setSheet(() {});
                }
              },
            ),
            if (store.vaultLock.patternHash != null)
              TextButton(
                onPressed: () async {
                  if (!store.vaultLock.canRemoveMethod) {
                    toast(c, s.t('keepOneMethod'));
                    return;
                  }
                  await store.setVaultPattern(null);
                  if (c.mounted) Navigator.pop(c);
                },
                child: Text(
                  s.t('removePattern'),
                  style: const TextStyle(color: Color(0xFFD32F2F)),
                ),
              ),
            Text(
              '${s.t('patternUnlock')} · ${p.menuTx == Colors.white ? '' : ''}',
              style: const TextStyle(fontSize: 0),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> _setPasswordSheet(BuildContext context) async {
  final ctl = TextEditingController();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => _sheetShell(
      c,
      store.vaultLock.passwordHash == null
          ? s.t('setPassword')
          : s.t('changePassword'),
      s.t('passwordHint4'),
      [
        TextField(
          controller: ctl,
          inputFormatters: maxLen(200),
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            hintText: s.t('enterVaultPassword'),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.transparent,
              side: BorderSide(color: pal(c).menuTx),
              foregroundColor: pal(c).menuTx,
            ),
            onPressed: () async {
              if (ctl.text.length < 4) {
                toast(c, s.t('passwordTooShort'));
                return;
              }
              await store.setVaultPassword(ctl.text);
              if (c.mounted) Navigator.pop(c);
            },
            child: Text(s.t('done')),
          ),
        ),
        if (store.vaultLock.passwordHash != null)
          TextButton(
            onPressed: () async {
              if (!store.vaultLock.canRemoveMethod) {
                toast(c, s.t('keepOneMethod'));
                return;
              }
              await store.setVaultPassword(null);
              if (c.mounted) Navigator.pop(c);
            },
            child: Text(
              s.t('removePassword'),
              style: const TextStyle(color: Color(0xFFD32F2F)),
            ),
          ),
      ],
    ),
  );
}

Future<void> _setHintSheet(BuildContext context) async {
  final qCtl = TextEditingController(text: store.vaultLock.hintQuestion);
  final aCtl = TextEditingController();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => _sheetShell(c, s.t('vaultHint'), s.t('hintSheetSub'), [
      TextField(
        controller: qCtl,
        inputFormatters: maxLen(100),
        decoration: InputDecoration(
          labelText: s.t('hintQuestion'),
          hintText: s.t('inputHint'),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: aCtl,
        inputFormatters: maxLen(100),
        decoration: InputDecoration(
          labelText: s.t('hintAnswer'),
          hintText: s.t('inputHint'),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      const SizedBox(height: 14),
      SizedBox(
        width: double.infinity,
        height: 46,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            backgroundColor: Colors.transparent,
            side: BorderSide(color: pal(c).menuTx),
            foregroundColor: pal(c).menuTx,
          ),
          onPressed: () async {
            await store.setVaultHint(
              qCtl.text.trim(),
              aCtl.text.trim().isEmpty ? null : aCtl.text,
            );
            if (c.mounted) Navigator.pop(c);
          },
          child: Text(s.t('done')),
        ),
      ),
      if (store.vaultLock.hintAnswerHash != null)
        TextButton(
          onPressed: () async {
            await store.setVaultHint('', null);
            if (c.mounted) Navigator.pop(c);
          },
          child: Text(
            s.t('clearHint'),
            style: const TextStyle(color: Color(0xFFD32F2F)),
          ),
        ),
    ]),
  );
}

/// 设置-安全-保险箱管理子页面
class VaultManagePage extends StatelessWidget {
  const VaultManagePage({super.key});
  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final lock = store.vaultLock;
        Widget row(
          IconData icon,
          String title,
          String sub,
          Widget trailing,
          VoidCallback? onTap, {
          bool chevron = true,
        }) => InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            margin: listRowMargin(0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: listRowDecoration(p),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(icon, size: 18, color: p.sub),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.15,
                          color: p.text,
                        ),
                      ),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.15,
                          color: p.sub,
                        ),
                      ),
                    ],
                  ),
                ),
                trailing,
                if (onTap != null && chevron) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 16, color: p.sub),
                ],
              ],
            ),
          ),
        );
        Widget val(bool set) => Text(
          set ? s.t('isSet') : s.t('notSet'),
          style: TextStyle(fontSize: 14, color: p.sub),
        );
        return Scaffold(
          appBar: AppBar(
            backgroundColor: p.card,
            elevation: 0,
            shape: Border(bottom: BorderSide(color: p.border)),
            leading: IconButton(
              icon: Icon(Icons.arrow_back, color: p.text),
              onPressed: () => Navigator.pop(context),
            ),
            title: Text(
              s.t('vaultManage'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
            children: [
              row(
                Icons.pattern_outlined,
                s.t('patternUnlock'),
                s.t('patternSub'),
                val(lock.patternHash != null),
                () => _setPatternSheet(context),
              ),
              row(
                Icons.fingerprint,
                s.t('fingerprintUnlock'),
                s.t('fingerprintSub'),
                webSwitch(p, lock.fingerprint, (v) async {
                  if (!v && !lock.canRemoveMethod) {
                    toast(context, s.t('keepOneMethod'));
                    return;
                  }
                  {
                    // 开/关都先调系统指纹验证, 成功才切换
                    final (ok, err) = await _fingerprintUnlock(context);
                    if (!ok) {
                      if (context.mounted && err != null) toast(context, err);
                      return;
                    }
                  }
                  await store.setVaultFingerprint(v);
                }),
                () async {
                  final v = !lock.fingerprint;
                  if (!v && !lock.canRemoveMethod) {
                    toast(context, s.t('keepOneMethod'));
                    return;
                  }
                  {
                    final (ok, err) = await _fingerprintUnlock(context);
                    if (!ok) {
                      if (context.mounted && err != null) toast(context, err);
                      return;
                    }
                  }
                  await store.setVaultFingerprint(v);
                },
                chevron: false,
              ),
              row(
                Icons.password_outlined,
                s.t('vaultPassword'),
                s.t('vaultPasswordSub'),
                val(lock.passwordHash != null),
                () => _setPasswordSheet(context),
              ),
              row(
                Icons.help_outline,
                s.t('vaultHint'),
                s.t('vaultHintSub'),
                val(lock.hintAnswerHash != null),
                () => _setHintSheet(context),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------- 导出二级菜单 ----------------
const _exportChannel = MethodChannel('suixin/export');

Future<String?> promptPasswordDlg(BuildContext context) async {
  final ctl = TextEditingController();
  final p = pal(context);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: p.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        s.t('enterDecryptPassword'),
        style: TextStyle(fontSize: 16, color: p.text),
      ),
      content: TextField(
        controller: ctl,
        inputFormatters: maxLen(500),
        obscureText: true,
        autofocus: true,
        decoration: InputDecoration(
          labelText: s.t('decryptPassword'),
          hintText: s.t('inputHint'),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(s.t('cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, ctl.text),
          child: Text(s.t('confirm')),
        ),
      ],
    ),
  );
}

/// 加密开关+密码字段 (导出/备份共用, 默认开)
class EncryptFields extends StatelessWidget {
  final bool encrypt;
  final ValueChanged<bool> onToggle;
  final TextEditingController pwCtl;
  final TextEditingController confirmCtl;
  const EncryptFields({
    super.key,
    required this.encrypt,
    required this.onToggle,
    required this.pwCtl,
    required this.confirmCtl,
  });
  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return Column(
      children: [
        SizedBox(
          height: 46,
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 18, color: p.sub),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      s.t('encryptExport'),
                      style: TextStyle(fontSize: 14, color: p.text),
                    ),
                    Text(
                      s.t('encryptExportSub'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.sub),
                    ),
                  ],
                ),
              ),
              webSwitch(p, encrypt, onToggle),
            ],
          ),
        ),
        if (encrypt) ...[
          const SizedBox(height: 8),
          TextField(
            controller: pwCtl,
            inputFormatters: maxLen(200),
            obscureText: true,
            decoration: InputDecoration(
              labelText: s.t('exportPassword'),
              hintText: s.t('inputHint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: confirmCtl,
            inputFormatters: maxLen(200),
            obscureText: true,
            decoration: InputDecoration(
              labelText: s.t('confirmExportPassword'),
              hintText: s.t('inputHint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

/// 导出位置: 本机文件夹 / 飞牛局域网 WebDAV
class DestSelector extends StatelessWidget {
  final String value; // local | webdav
  final ValueChanged<String> onChanged;
  const DestSelector({super.key, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    Widget row(String v, IconData icon, String label) => InkWell(
      onTap: () => onChanged(v),
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            Icon(
              value == v
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 20,
              color: value == v ? p.menuTx : p.sub,
            ),
            const SizedBox(width: 10),
            Icon(icon, size: 18, color: p.sub),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(fontSize: 14, color: p.text)),
          ],
        ),
      ),
    );
    return Column(
      children: [
        row('local', Icons.folder_outlined, s.t('destLocal')),
        Divider(height: 1, color: p.border),
        row('webdav', Icons.storage_outlined, s.t('destWebdav')),
      ],
    );
  }
}

/// 飞牛 WebDAV 配置字段: 地址/账号/密码/文件夹 + 测试连接 (配置加密存本机)
class WebDavFields extends StatefulWidget {
  final TextEditingController urlCtl;
  final TextEditingController userCtl;
  final TextEditingController pwCtl;
  final TextEditingController folderCtl;
  const WebDavFields({
    super.key,
    required this.urlCtl,
    required this.userCtl,
    required this.pwCtl,
    required this.folderCtl,
  });
  @override
  State<WebDavFields> createState() => _WebDavFieldsState();
}

class _WebDavFieldsState extends State<WebDavFields> {
  bool busy = false;

  WebDavClient? _client() {
    if (widget.urlCtl.text.trim().isEmpty ||
        widget.userCtl.text.trim().isEmpty ||
        widget.pwCtl.text.isEmpty) {
      toast(context, s.t('webdavIncomplete'));
      return null;
    }
    return WebDavClient(
      url: widget.urlCtl.text,
      user: widget.userCtl.text,
      password: widget.pwCtl.text,
      folder: widget.folderCtl.text,
    );
  }

  Future<void> _save() => store.setWebDav(
    widget.urlCtl.text,
    widget.userCtl.text,
    widget.pwCtl.text,
    widget.folderCtl.text,
  );

  Future<void> _test() async {
    final c = _client();
    if (c == null) return;
    setState(() => busy = true);
    try {
      await _save();
      await c.test();
      if (mounted) toast(context, s.t('webdavTestOk'));
    } catch (e) {
      if (mounted) toast(context, '${s.t('webdavTestFail')} $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    Widget field(
      TextEditingController ctl,
      String label, {
      String? hint,
      bool obscure = false,
      TextInputType? kb,
    }) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: TextField(
        controller: ctl,
        obscureText: obscure,
        keyboardType: kb,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint ?? s.t('inputHint'),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field(
          widget.urlCtl,
          s.t('webdavServer'),
          hint: s.t('webdavServerHint'),
          kb: TextInputType.url,
        ),
        field(widget.userCtl, s.t('webdavUser')),
        field(widget.pwCtl, s.t('webdavPassword'), obscure: true),
        field(widget.folderCtl, s.t('webdavFolder')),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            s.t('webdavNote'),
            style: TextStyle(fontSize: 11.5, height: 1.5, color: p.sub),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: busy ? null : _test,
            icon: const Icon(Icons.wifi_tethering_outlined, size: 18),
            label: Text(s.t('webdavTest')),
          ),
        ),
      ],
    );
  }
}

class ExportPage extends StatefulWidget {
  const ExportPage({super.key});
  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  String format = 'json'; // json | excel | text
  String dest = 'local'; // local | webdav (飞牛局域网)
  String? dirUri;
  String? dirName;
  bool encrypt = true; // 导出默认加密
  bool busy = false;
  final pwCtl = TextEditingController();
  final confirmCtl = TextEditingController();
  final davUrlCtl = TextEditingController(text: store.webdavUrl);
  final davUserCtl = TextEditingController(text: store.webdavUser);
  final davPwCtl = TextEditingController(text: store.webdavPassword);
  final davFolderCtl = TextEditingController(text: store.webdavFolder);

  @override
  void dispose() {
    for (final c in [
      pwCtl,
      confirmCtl,
      davUrlCtl,
      davUserCtl,
      davPwCtl,
      davFolderCtl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadPath();
  }

  Future<void> _loadPath() async {
    // 路径设置存 kv, 改后记住
    final uri = store.exportDirUri;
    final name = store.exportDirName;
    setState(() {
      dirUri = uri;
      dirName = name;
    });
  }

  (String, List<int>, String) _payload() {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    return switch (format) {
      'excel' => (
        'suixin-$stamp.xlsx',
        store.exportXlsx(),
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
      'text' => (
        'suixin-$stamp.txt',
        utf8.encode(store.exportText()),
        'text/plain',
      ),
      _ => (
        'suixin-$stamp.json',
        utf8.encode(store.exportJson()),
        'application/json',
      ),
    };
  }

  Future<void> _export() async {
    var (name, bytes, mime) = _payload();
    if (encrypt) {
      if (pwCtl.text.length < 4) {
        toast(context, s.t('passwordTooShort'));
        return;
      }
      if (pwCtl.text != confirmCtl.text) {
        toast(context, s.t('passwordMismatch'));
        return;
      }
      final ext = name.split('.').last;
      bytes = utf8.encode(
        encryptExport(bytes, pwCtl.text, ext: ext, mime: mime),
      );
      name = '${name.substring(0, name.length - ext.length)}sxn';
      mime = 'application/octet-stream';
    } else {
      // 关掉加密才明文, 提示风险
      if (!await confirmDlg(context, s.t('plainExportWarn'))) return;
    }
    if (dest == 'webdav') {
      if (davUrlCtl.text.trim().isEmpty ||
          davUserCtl.text.trim().isEmpty ||
          davPwCtl.text.isEmpty) {
        if (mounted) toast(context, s.t('webdavIncomplete'));
        return;
      }
      setState(() => busy = true);
      try {
        await store.setWebDav(
          davUrlCtl.text,
          davUserCtl.text,
          davPwCtl.text,
          davFolderCtl.text,
        );
        final where = await WebDavClient(
          url: davUrlCtl.text,
          user: davUserCtl.text,
          password: davPwCtl.text,
          folder: davFolderCtl.text,
        ).upload('data', name, bytes, mime);
        if (mounted) toast(context, '${s.t('exportDone')}: $where');
      } catch (e) {
        if (mounted) toast(context, '${s.t('exportFailed')} $e');
      } finally {
        if (mounted) setState(() => busy = false);
      }
      return;
    }
    try {
      final where = await _exportChannel.invokeMethod<String>(
        dirUri == null ? 'saveToDownloads' : 'saveToTree',
        {
          'name': name,
          'bytes': Uint8List.fromList(bytes),
          'mime': mime,
          'uri': dirUri,
          'subdir': 'data', // 普通导出进 data/ 子目录
        },
      );
      if (mounted) toast(context, '${s.t('exportDone')}: ${where ?? name}');
    } catch (_) {
      // 原生保存不可用时走系统分享兜底, 不假装已存
      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                Uint8List.fromList(bytes),
                name: name,
                mimeType: mime,
              ),
            ],
            fileNameOverrides: [name],
          ),
        );
      } catch (_) {
        if (mounted) toast(context, s.t('exportFailed'));
      }
    }
  }

  Future<void> _pickDir() async {
    try {
      final r = await _exportChannel.invokeMapMethod<String, String>(
        'pickDirectory',
      );
      if (r != null && r['uri'] != null) {
        await store.setExportDir(r['uri'], r['name']);
        setState(() {
          dirUri = r['uri'];
          dirName = r['name'];
        });
      }
    } catch (_) {
      if (mounted) toast(context, s.t('exportFailed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    Widget card(Widget child) => Container(
      margin: listRowMargin(0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: listRowDecoration(p),
      child: child,
    );
    Widget formatRow(String value, String label) => InkWell(
      onTap: () => setState(() => format = value),
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            Icon(
              format == value
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 20,
              color: format == value ? p.menuTx : p.sub,
            ),
            const SizedBox(width: 10),
            Text(label, style: TextStyle(fontSize: 14, color: p.text)),
          ],
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.card,
        elevation: 0,
        shape: Border(bottom: BorderSide(color: p.border)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: p.text),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          s.t('exportData'),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: p.text,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 28),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Text(
              s.t('exportFormat'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: p.sub,
              ),
            ),
          ),
          card(
            Column(
              children: [
                formatRow('json', s.t('exportJson')),
                Divider(height: 1, color: p.border),
                formatRow('excel', s.t('exportExcel')),
                Divider(height: 1, color: p.border),
                formatRow('text', s.t('exportText')),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Text(
              s.t('exportDest'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: p.sub,
              ),
            ),
          ),
          card(
            DestSelector(
              value: dest,
              onChanged: (v) => setState(() => dest = v),
            ),
          ),
          if (dest == 'webdav') ...[
            const SizedBox(height: 8),
            card(
              WebDavFields(
                urlCtl: davUrlCtl,
                userCtl: davUserCtl,
                pwCtl: davPwCtl,
                folderCtl: davFolderCtl,
              ),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
              child: Text(
                s.t('exportPath'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: p.sub,
                ),
              ),
            ),
            card(
              Column(
                children: [
                  SizedBox(
                    height: 46,
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 18, color: p.sub),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            dirName ?? s.t('exportPathDefault'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, color: p.text),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: p.border),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: _pickDir,
                          child: Text(s.t('changePath')),
                        ),
                      ),
                      Expanded(
                        child: TextButton(
                          onPressed: dirUri == null
                              ? null
                              : () async {
                                  await store.setExportDir(null, null);
                                  setState(() {
                                    dirUri = null;
                                    dirName = null;
                                  });
                                },
                          child: Text(s.t('resetPath')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 2),
              child: Text(
                '${s.t('exportSub2')}。${s.t('pathRemembered')}',
                style: TextStyle(fontSize: 11.5, height: 1.5, color: p.sub),
              ),
            ),
          ],
          const SizedBox(height: 14),
          card(
            EncryptFields(
              encrypt: encrypt,
              onToggle: (v) => setState(() => encrypt = v),
              pwCtl: pwCtl,
              confirmCtl: confirmCtl,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 48,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.fabBg),
              onPressed: busy ? null : _export,
              child: Text(s.t('exportNow')),
            ),
          ),
        ],
      ),
    );
  }
}

/// 设置-数据-备份与恢复二级页: 完整包可恢复, 与普通三格式导出区分
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  String dest = 'local'; // local | webdav (飞牛局域网)
  bool encrypt = true; // 备份默认加密
  bool busy = false;
  final pwCtl = TextEditingController();
  final confirmCtl = TextEditingController();
  final davUrlCtl = TextEditingController(text: store.webdavUrl);
  final davUserCtl = TextEditingController(text: store.webdavUser);
  final davPwCtl = TextEditingController(text: store.webdavPassword);
  final davFolderCtl = TextEditingController(text: store.webdavFolder);

  @override
  void dispose() {
    for (final c in [
      pwCtl,
      confirmCtl,
      davUrlCtl,
      davUserCtl,
      davPwCtl,
      davFolderCtl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _backup(BuildContext context) async {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '-')
        .substring(0, 19);
    var name = 'suixin-backup-$stamp.json';
    var bytes = utf8.encode(store.backupJson());
    var mime = 'application/json';
    if (encrypt) {
      if (pwCtl.text.length < 4) {
        toast(context, s.t('passwordTooShort'));
        return;
      }
      if (pwCtl.text != confirmCtl.text) {
        toast(context, s.t('passwordMismatch'));
        return;
      }
      bytes = utf8.encode(
        encryptExport(bytes, pwCtl.text, ext: 'json', mime: mime),
      );
      name = 'suixin-backup-$stamp.sxn';
      mime = 'application/octet-stream';
    } else {
      if (!await confirmDlg(context, s.t('plainExportWarn'))) return;
    }
    if (dest == 'webdav') {
      if (davUrlCtl.text.trim().isEmpty ||
          davUserCtl.text.trim().isEmpty ||
          davPwCtl.text.isEmpty) {
        if (context.mounted) toast(context, s.t('webdavIncomplete'));
        return;
      }
      setState(() => busy = true);
      try {
        await store.setWebDav(
          davUrlCtl.text,
          davUserCtl.text,
          davPwCtl.text,
          davFolderCtl.text,
        );
        final where = await WebDavClient(
          url: davUrlCtl.text,
          user: davUserCtl.text,
          password: davPwCtl.text,
          folder: davFolderCtl.text,
        ).upload('setting', name, bytes, mime);
        if (context.mounted) toast(context, '${s.t('backupDone')}: $where');
      } catch (e) {
        if (context.mounted) toast(context, '${s.t('exportFailed')} $e');
      } finally {
        if (mounted) setState(() => busy = false);
      }
      return;
    }
    try {
      final where = await _exportChannel.invokeMethod<String>(
        store.exportDirUri == null ? 'saveToDownloads' : 'saveToTree',
        {
          'name': name,
          'bytes': Uint8List.fromList(bytes),
          'mime': mime,
          'uri': store.exportDirUri,
          'subdir': 'setting', // 备份进 setting/ 子目录
        },
      );
      if (context.mounted) {
        toast(context, '${s.t('backupDone')}: ${where ?? name}');
      }
    } catch (_) {
      try {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                Uint8List.fromList(bytes),
                name: name,
                mimeType: mime,
              ),
            ],
            fileNameOverrides: [name],
          ),
        );
      } catch (_) {
        if (context.mounted) toast(context, s.t('exportFailed'));
      }
    }
  }

  Future<void> _restore(BuildContext context) async {
    String? text;
    try {
      // 默认从 setting/ 找备份 (原生 SAF 打开并定位)
      final r = await _exportChannel.invokeMapMethod<String, dynamic>(
        'pickBackupFile',
        {'uri': store.exportDirUri},
      );
      if (r == null) return;
      text = utf8.decode((r['bytes'] as Uint8List).toList());
    } catch (_) {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty || files.first.path == null) return;
      text = await File(files.first.path!).readAsString();
    }
    if (!context.mounted) return;
    // 加密备份先输密码解密, 错密码不破坏现有数据
    if (isEncryptedExport(text)) {
      final pw = await promptPasswordDlg(context);
      if (pw == null || !context.mounted) return;
      try {
        text = utf8.decode(decryptExport(text, pw).bytes);
      } catch (_) {
        if (context.mounted) toast(context, s.t('wrongPassword'));
        return;
      }
    }
    if (!context.mounted) return;
    if (!await confirmDlg(context, s.t('restoreConfirm'))) return;
    try {
      await store.restoreBackup(text);
      if (context.mounted) toast(context, s.t('restoreDone'));
    } catch (_) {
      // 失败不破坏现有数据 (校验在落库前完成)
      if (context.mounted) toast(context, s.t('restoreFailed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = pal(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.card,
        elevation: 0,
        shape: Border(bottom: BorderSide(color: p.border)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: p.text),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          s.t('backupRestore'),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: p.text,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 28),
        children: [
          Text(
            s.t('backupNote'),
            style: TextStyle(fontSize: 13, height: 1.6, color: p.sub),
          ),
          const SizedBox(height: 14),
          // 导出类别: 全部设置(含数据) / 仅数据, 选择记住并反映到设置行右侧
          Container(
            margin: listRowMargin(0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: listRowDecoration(p),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Text(
                    s.t('backupScope'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: p.sub,
                    ),
                  ),
                ),
                for (final scope in ['all', 'data'])
                  InkWell(
                    onTap: () async {
                      store.settings.backupScope = scope;
                      setState(() {});
                      await store.saveSetting('backupScope', scope);
                    },
                    child: SizedBox(
                      height: 46,
                      child: Row(
                        children: [
                          Icon(
                            store.settings.backupScope == scope
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            size: 20,
                            color: store.settings.backupScope == scope
                                ? p.menuTx
                                : p.sub,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.t(
                                    scope == 'data'
                                        ? 'backupScopeData'
                                        : 'backupScopeAll',
                                  ),
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.15,
                                    color: p.text,
                                  ),
                                ),
                                Text(
                                  s.t(
                                    scope == 'data'
                                        ? 'backupScopeDataSub'
                                        : 'backupScopeAllSub',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.15,
                                    color: p.sub,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            margin: listRowMargin(0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: listRowDecoration(p),
            child: DestSelector(
              value: dest,
              onChanged: (v) => setState(() => dest = v),
            ),
          ),
          if (dest == 'webdav') ...[
            const SizedBox(height: 8),
            Container(
              margin: listRowMargin(0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: listRowDecoration(p),
              child: WebDavFields(
                urlCtl: davUrlCtl,
                userCtl: davUserCtl,
                pwCtl: davPwCtl,
                folderCtl: davFolderCtl,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: listRowDecoration(p),
            child: EncryptFields(
              encrypt: encrypt,
              onToggle: (v) => setState(() => encrypt = v),
              pwCtl: pwCtl,
              confirmCtl: confirmCtl,
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: p.fabBg),
              onPressed: busy ? null : () => _backup(context),
              icon: const Icon(Icons.backup_outlined),
              label: Text(s.t('backupNow')),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              onPressed: () => _restore(context),
              icon: const Icon(Icons.restore_outlined),
              label: Text(s.t('restoreNow')),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
