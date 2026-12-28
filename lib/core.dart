import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

enum Kind { account, note }

class TField {
  String name;
  String type; // text | password | bool
  bool enabled;
  TField(this.name, this.type, this.enabled);
  Map<String, dynamic> toJson() => {
    'name': name,
    'type': type,
    'enabled': enabled,
  };
  factory TField.fromJson(Map<String, dynamic> j) => TField(
    j['name'] as String,
    (j['type'] ?? 'text') as String,
    (j['enabled'] ?? true) as bool,
  );
  TField copy() => TField(name, type, enabled);
}

List<TField> defaultTemplate() => [
  TField('账户', 'text', true),
  TField('密码', 'password', true),
  TField('备注', 'text', true),
];

/// 内置账户模板 (网页版): 固定模板只读, 新建类别选模板只是复制字段到当前类别,
/// 之后添加/改名/改类型/停用只影响当前类别, 不改固定模板。
class AccountTemplate {
  final String key; // 内置 key 或 my:<名称>
  final String name; // 我的模板名称; 内置为空, 显示名走语言表 tpl_<key>
  final List<TField> fields;
  const AccountTemplate(this.key, this.name, this.fields);
  bool get isMine => key.startsWith('my:');
  AccountTemplate copyFields() =>
      AccountTemplate(key, name, fields.map((f) => f.copy()).toList());
  Map<String, dynamic> toJson() => {
    'name': name,
    'fields': fields.map((f) => f.toJson()).toList(),
  };
  factory AccountTemplate.fromJson(Map<String, dynamic> j) => AccountTemplate(
    'my:${j['name']}',
    (j['name'] ?? '') as String,
    ((j['fields'] ?? []) as List)
        .map((e) => TField.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
  );
}

List<AccountTemplate> builtinTemplates() => [
  AccountTemplate('default', '', defaultTemplate()),
  AccountTemplate('email', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('绑定手机', 'text', true),
    TField('恢复邮箱', 'text', true),
    TField('备注', 'text', true),
  ]),
  AccountTemplate('bank', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('银行卡号', 'text', true),
    TField('持卡人', 'text', true),
    TField('有效期', 'text', true),
    TField('备注', 'text', true),
  ]),
  AccountTemplate('social', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('绑定邮箱', 'text', true),
    TField('绑定手机', 'text', true),
    TField('备注', 'text', true),
  ]),
  AccountTemplate('game', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('区服', 'text', true),
    TField('绑定邮箱', 'text', true),
    TField('备注', 'text', true),
  ]),
  AccountTemplate('server', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('地址', 'text', true),
    TField('端口', 'text', true),
    TField('备注', 'text', true),
  ]),
  AccountTemplate('website', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('网址', 'text', true),
    TField('API Key', 'password', true),
    TField('备注', 'text', true),
  ]),
  AccountTemplate('idcard', '', [
    TField('账户', 'text', true),
    TField('密码', 'password', true),
    TField('证件号', 'text', true),
    TField('有效期', 'text', true),
    TField('备注', 'text', true),
  ]),
];

/// 两套字段是否完全一致 (名称/类型/启用), 用于下拉显示当前模板还是「自定义」
bool templateFieldsEqual(List<TField> a, List<TField> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].name != b[i].name ||
        a[i].type != b[i].type ||
        a[i].enabled != b[i].enabled) {
      return false;
    }
  }
  return true;
}

class Category {
  int? id;
  Kind kind;
  String name;
  int sortOrder;
  List<TField> template;
  Category({
    this.id,
    required this.kind,
    required this.name,
    this.sortOrder = 0,
    List<TField>? template,
  }) : template = template ?? [];
}

class Entry {
  int? id;
  Kind kind;
  int? categoryId;
  String label; // account label / note title
  Map<String, String> values; // account fields
  String body; // note body
  bool pinned;
  int sortOrder;
  int createdAt;
  int updatedAt;
  int? deletedAt;
  bool inVault; // 保险柜条目: 不在原列表显示, 解锁后才看
  int? vaultAt;
  String? origCategoryName;
  List<TField>? origTemplate;
  Entry({
    this.id,
    required this.kind,
    this.categoryId,
    this.label = '',
    Map<String, String>? values,
    this.body = '',
    this.pinned = false,
    this.sortOrder = 0,
    int? createdAt,
    int? updatedAt,
    this.deletedAt,
    this.inVault = false,
    this.vaultAt,
    this.origCategoryName,
    this.origTemplate,
  }) : values = values ?? {},
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
       updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  String get accountValue => values['账户'] ?? '';
  Map<String, dynamic> payload() => {
    'label': label,
    'values': values,
    'body': body,
  };
  void applyPayload(Map<String, dynamic> j) {
    label = (j['label'] ?? '') as String;
    values = ((j['values'] ?? {}) as Map).map((k, v) => MapEntry('$k', '$v'));
    body = (j['body'] ?? '') as String;
  }

  // 搜索范围 (网页版): 账户搜标签/账户/备注, 记事搜标题/正文, 不搜密码
  bool matches(String q) {
    final s = q.toLowerCase();
    if (label.toLowerCase().contains(s)) return true;
    if (body.toLowerCase().contains(s)) return true;
    return [
      values['账户'] ?? '',
      values['备注'] ?? '',
    ].any((v) => v.toLowerCase().contains(s));
  }
}

/// 列表第一行/第二行: 标签在账号上面; 标签空或与账号相同则第一行账号、第二行空
(String, String) accountRowLines(String label, String account) {
  final l = label.trim();
  if (l.isEmpty || l == account.trim()) return (account, '');
  return (l, account);
}

/// 账户必填: 没填账户整条不保存
bool accountSaveable(Map<String, String> values) =>
    (values['账户'] ?? '').trim().isNotEmpty;

/// 模板至少启用一个: 只剩一个启用时不能再停
bool canDisableField(List<TField> fields, TField f) =>
    !f.enabled || fields.where((e) => e.enabled).length > 1;

/// 九宫格图案至少连接 4 个不重复点
bool patternValid(List<int> points) =>
    points.length >= 4 && points.toSet().length == points.length;

/// 保险柜秘密只存加盐 SHA-256 哈希, 不存明文
String vaultHash(String salt, String secret) =>
    crypto.sha256.convert(utf8.encode('$salt:$secret')).toString();

/// 保险箱解锁配置: 默认图案+指纹+密码三种, 首次打开先设置图案和密码
class VaultLock {
  String? patternHash;
  String? passwordHash;
  String hintQuestion = '';
  String? hintAnswerHash;
  bool fingerprint = false; // 未设置任何解锁方式时保险柜直接打开
  bool get configured =>
      patternHash != null || passwordHash != null || fingerprint;
  int get methodCount =>
      (patternHash != null ? 1 : 0) +
      (passwordHash != null ? 1 : 0) +
      (fingerprint ? 1 : 0);
  // 至少保留一种解锁方式, 不能直接打开
  bool get canRemoveMethod => true; // 移除最后一种后保险柜直接打开
}

class CryptoBox {
  final Uint8List keyBytes;
  CryptoBox(this.keyBytes);
  enc.Encrypter get _e =>
      enc.Encrypter(enc.AES(enc.Key(keyBytes), mode: enc.AESMode.gcm));
  String encryptText(String plain) {
    final iv = enc.IV.fromSecureRandom(12);
    final c = _e.encrypt(plain, iv: iv);
    return '${base64Encode(iv.bytes)}.${c.base64}';
  }

  String decryptText(String stored) {
    final parts = stored.split('.');
    final iv = enc.IV(base64Decode(parts[0]));
    return _e.decrypt(enc.Encrypted.fromBase64(parts[1]), iv: iv);
  }
}

/// 菜单底色预设: 雾蓝默认第一, 微信绿第二
class MenuPreset {
  final String key;
  final Color bg, tx, fabBg;
  final Color bgDark, txDark, fabBgDark;
  const MenuPreset(
    this.key,
    this.bg,
    this.tx,
    this.fabBg,
    this.bgDark,
    this.txDark,
    this.fabBgDark,
  );
}

const menuPresets = <MenuPreset>[
  MenuPreset(
    'blue',
    Color(0xFFC3DAF8),
    Color(0xFF0F56C2),
    Color(0xFF1F5293),
    Color(0xFF1D2F4D),
    Color(0xFF8DB4F5),
    Color(0xFF192841),
  ),
  MenuPreset(
    'green',
    Color(0xFF2E9B3D),
    Colors.white,
    Color(0xFF2E9B3D),
    Color(0xFF1E5C28),
    Colors.white,
    Color(0xFF1E5C28),
  ),
  MenuPreset(
    'pink',
    Color(0xFFF6D3DE),
    Color(0xFFB03060),
    Color(0xFFB03060),
    Color(0xFF3D2230),
    Color(0xFFF0A8C0),
    Color(0xFFB03060),
  ),
  MenuPreset(
    'purple',
    Color(0xFFE0D6F5),
    Color(0xFF5E3FA8),
    Color(0xFF5E3FA8),
    Color(0xFF2C2445),
    Color(0xFFBFA8F0),
    Color(0xFF5E3FA8),
  ),
  MenuPreset(
    'apricot',
    Color(0xFFF7E3C3),
    Color(0xFF9A6212),
    Color(0xFF9A6212),
    Color(0xFF3D2F1A),
    Color(0xFFF0C888),
    Color(0xFF9A6212),
  ),
  MenuPreset(
    'peach',
    Color(0xFFFAD9C8),
    Color(0xFFB0521F),
    Color(0xFFB0521F),
    Color(0xFF3D281C),
    Color(0xFFF5B58F),
    Color(0xFFB0521F),
  ),
  MenuPreset(
    'teal',
    Color(0xFFC9DEDC),
    Color(0xFF22605C),
    Color(0xFF22605C),
    Color(0xFF1C3331),
    Color(0xFF8FC4C0),
    Color(0xFF22605C),
  ),
  MenuPreset(
    'gray',
    Color(0xFFE2E4E8),
    Color(0xFF3C4450),
    Color(0xFF3C4450),
    Color(0xFF2A2E35),
    Color(0xFFB8BFC9),
    Color(0xFF3C4450),
  ),
  MenuPreset(
    'lightgreen',
    Color(0xFFD7ECD9),
    Color(0xFF157233),
    Color(0xFF157233),
    Color(0xFF1E3324),
    Color(0xFF7FC98F),
    Color(0xFF157233),
  ),
];

/// 背景色预设 (浅, 深)
const bgPresets = <String, (Color, Color)>{
  'default': (Color(0xFFF5F6F8), Color(0xFF14161A)),
  'minimal': (Colors.white, Color(0xFF000000)),
  'blue': (Color(0xFFEDF3FC), Color(0xFF101722)),
  'mint': (Color(0xFFEBF7F0), Color(0xFF101A14)),
  'pink': (Color(0xFFFDF0F4), Color(0xFF1C1216)),
  'purple': (Color(0xFFF3EFFC), Color(0xFF16121F)),
  'apricot': (Color(0xFFFDF6EA), Color(0xFF1C1710)),
  'teal': (Color(0xFFEEF5F4), Color(0xFF101A19)),
};

class Settings {
  String themeMode = 'system'; // system|light|dark
  String fontSize = 'standard'; // small|standard|large|xlarge
  String bgKey = 'default';
  int? bgCustom;
  String menuKey = 'blue';
  int? menuCustom;
  String language = 'system'; // system|zh|en|ja
  bool passwordVisible = true;
  bool showCategories = true;
  bool expandOnOpen = false; // 打开时展开类别列表, 默认关
  String backupScope = 'all'; // all=全部设置(含数据) | data=仅数据, 默认全部设置
  String listStyle = 'card'; // card|table, 默认卡片样式
  bool noteFirst = false; // 旧版底部记事本排账户前面 (迁移用)
  // 底部四项顺序 (网页版: 账户/记事本/分类管理/设置都能调, 单独页排序)
  List<String> bottomOrder = ['account', 'note', 'categories', 'settings'];
  double get fontScale => switch (fontSize) {
    'small' => 0.92,
    'large' => 1.12,
    'xlarge' => 1.25,
    _ => 1.0,
  };
}

class Store extends ChangeNotifier {
  Database? _db;
  CryptoBox? _crypto;
  final _secure = const FlutterSecureStorage();
  List<Category> categories = [];
  List<Entry> entries = [];
  Settings settings = Settings();
  VaultLock vaultLock = VaultLock();
  String? exportDirUri; // SAF 选目录授权持久化, null=默认 Download
  String? exportDirName;
  // 飞牛局域网 WebDAV 导出: 地址/账号/文件夹存 kv, 密码 AES 加密存 kv 不进备份
  String webdavUrl = '';
  String webdavUser = '';
  String webdavPassword = '';
  String webdavFolder = 'SuiXinNote';
  String vaultSalt = '';
  bool vaultUnlocked = false; // 收起/切页重新锁定, 不持久化
  List<AccountTemplate> myTemplates = []; // 我的模板 (kv myTemplates)
  bool loaded = false;

  List<Category> catsOf(Kind k) =>
      categories.where((c) => c.kind == k).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  List<Entry> liveOf(Kind k) => entries
      .where((e) => e.kind == k && e.deletedAt == null && !e.inVault)
      .toList();
  List<Entry> vaultOf(Kind k) =>
      entries
          .where((e) => e.kind == k && e.deletedAt == null && e.inVault)
          .toList()
        ..sort((a, b) => (a.vaultAt ?? 0).compareTo(b.vaultAt ?? 0));
  List<Entry> trashOf(Kind k) =>
      entries.where((e) => e.kind == k && e.deletedAt != null).toList()
        ..sort((a, b) => (b.deletedAt ?? 0).compareTo(a.deletedAt ?? 0));
  Category? catById(int? id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  List<Entry> entriesIn(int? catId, Kind k) {
    final list = liveOf(k).where((e) => e.categoryId == catId).toList();
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return list;
  }

  Future<void> init({Database? testDb, CryptoBox? testCrypto}) async {
    if (testDb != null) {
      _db = testDb;
      _crypto = testCrypto ?? CryptoBox(Uint8List(32));
    } else {
      var keyB64 = await _secure.read(key: 'suixin_key');
      if (keyB64 == null) {
        final rnd = Random.secure();
        final bytes = Uint8List.fromList(
          List.generate(32, (_) => rnd.nextInt(256)),
        );
        keyB64 = base64Encode(bytes);
        await _secure.write(key: 'suixin_key', value: keyB64);
      }
      _crypto = CryptoBox(base64Decode(keyB64));
      final dir = await getApplicationDocumentsDirectory();
      _db = await openDatabase(
        '${dir.path}/suixin.db',
        version: 2,
        onCreate: (db, v) => createSchema(db),
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 2) {
            await db.execute(
              'ALTER TABLE entries ADD COLUMN vault INTEGER DEFAULT 0',
            );
            await db.execute('ALTER TABLE entries ADD COLUMN vaultAt INTEGER');
          }
        },
      );
    }
    await _load();
  }

  static Future<void> createSchema(Database db) async {
    await db.execute(
      'CREATE TABLE categories(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, name TEXT, sortOrder INTEGER, templateJson TEXT)',
    );
    await db.execute(
      'CREATE TABLE entries(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, categoryId INTEGER, payloadEnc TEXT, pinned INTEGER, sortOrder INTEGER, createdAt INTEGER, updatedAt INTEGER, deletedAt INTEGER, origCategoryName TEXT, origTemplateJson TEXT, vault INTEGER DEFAULT 0, vaultAt INTEGER)',
    );
    await db.execute('CREATE TABLE kv(key TEXT PRIMARY KEY, value TEXT)');
  }

  Future<void> _load() async {
    final db = _db!;
    final catRows = await db.query('categories');
    if (catRows.isEmpty) {
      // 正式只带默认分类: 账户/记事本各一个
      await db.insert('categories', {
        'kind': 'account',
        'name': '默认',
        'sortOrder': 0,
        'templateJson': jsonEncode(
          defaultTemplate().map((f) => f.toJson()).toList(),
        ),
      });
      await db.insert('categories', {
        'kind': 'note',
        'name': '默认',
        'sortOrder': 0,
        'templateJson': '[]',
      });
    }
    categories = (await db.query('categories')).map((r) {
      return Category(
        id: r['id'] as int,
        kind: r['kind'] == 'note' ? Kind.note : Kind.account,
        name: r['name'] as String,
        sortOrder: (r['sortOrder'] ?? 0) as int,
        template: (jsonDecode((r['templateJson'] ?? '[]') as String) as List)
            .map((e) => TField.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );
    }).toList();
    entries = (await db.query('entries')).map((r) {
      final e = Entry(
        id: r['id'] as int,
        kind: r['kind'] == 'note' ? Kind.note : Kind.account,
        categoryId: r['categoryId'] as int?,
        pinned: (r['pinned'] ?? 0) == 1,
        sortOrder: (r['sortOrder'] ?? 0) as int,
        createdAt: r['createdAt'] as int?,
        updatedAt: r['updatedAt'] as int?,
        deletedAt: r['deletedAt'] as int?,
        inVault: (r['vault'] ?? 0) == 1,
        vaultAt: r['vaultAt'] as int?,
        origCategoryName: r['origCategoryName'] as String?,
        origTemplate: r['origTemplateJson'] == null
            ? null
            : (jsonDecode(r['origTemplateJson'] as String) as List)
                  .map(
                    (x) => TField.fromJson((x as Map).cast<String, dynamic>()),
                  )
                  .toList(),
      );
      try {
        e.applyPayload(
          (jsonDecode(_crypto!.decryptText(r['payloadEnc'] as String)) as Map)
              .cast<String, dynamic>(),
        );
      } catch (_) {}
      return e;
    }).toList();
    final kv = await db.query('kv');
    for (final r in kv) {
      final k = r['key'] as String, v = r['value'] as String;
      switch (k) {
        case 'themeMode':
          settings.themeMode = v;
        case 'fontSize':
          settings.fontSize = v;
        case 'bgKey':
          settings.bgKey = v;
        case 'bgCustom':
          settings.bgCustom = int.tryParse(v);
        case 'menuKey':
          settings.menuKey = v;
        case 'menuCustom':
          settings.menuCustom = int.tryParse(v);
        case 'language':
          settings.language = v;
        case 'passwordVisible':
          settings.passwordVisible = v == '1';
        case 'showCategories':
          settings.showCategories = v == '1';
        case 'expandOnOpen':
          settings.expandOnOpen = v == '1';
        case 'backupScope':
          settings.backupScope = v == 'data' ? 'data' : 'all';
        case 'listStyle':
          settings.listStyle = v == 'table' ? 'table' : 'card';
        case 'noteFirst':
          settings.noteFirst = v == '1';
        case 'vaultSalt':
          vaultSalt = v;
        case 'vaultPatternHash':
          vaultLock.patternHash = v.isEmpty ? null : v;
        case 'vaultPasswordHash':
          vaultLock.passwordHash = v.isEmpty ? null : v;
        case 'vaultHintQuestion':
          vaultLock.hintQuestion = v;
        case 'vaultHintAnswerHash':
          vaultLock.hintAnswerHash = v.isEmpty ? null : v;
        case 'vaultFingerprint':
          vaultLock.fingerprint = v == '1';
        case 'exportDirUri':
          exportDirUri = v.isEmpty ? null : v;
        case 'exportDirName':
          exportDirName = v.isEmpty ? null : v;
        case 'webdavUrl':
          webdavUrl = v;
        case 'webdavUser':
          webdavUser = v;
        case 'webdavFolder':
          webdavFolder = v.isEmpty ? 'SuiXinNote' : v;
        case 'webdavPasswordEnc':
          try {
            webdavPassword = v.isEmpty ? '' : _crypto!.decryptText(v);
          } catch (_) {
            webdavPassword = '';
          }
        case 'myTemplates':
          try {
            myTemplates = (jsonDecode(v) as List)
                .map(
                  (e) => AccountTemplate.fromJson(
                    (e as Map).cast<String, dynamic>(),
                  ),
                )
                .where((e) => e.name.isNotEmpty && e.fields.isNotEmpty)
                .toList();
          } catch (_) {
            myTemplates = [];
          }
        case 'bottomOrder':
          final parts = v
              .split(',')
              .where(
                (e) =>
                    ['account', 'note', 'categories', 'settings'].contains(e),
              )
              .toList();
          if (parts.length == 4 && parts.toSet().length == 4) {
            settings.bottomOrder = parts;
          }
      }
    }
    // 旧版只调前两项: 没存过四项顺序时按 noteFirst 迁移
    if (!kv.any((r) => r['key'] == 'bottomOrder') && settings.noteFirst) {
      settings.bottomOrder = ['note', 'account', 'categories', 'settings'];
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> saveSetting(String k, String v) async {
    if (_db == null) {
      notifyListeners();
      return;
    }
    await _db!.insert('kv', {
      'key': k,
      'value': v,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyListeners();
  }

  /// 保存为我的模板: 不能与固定模板同名 (名称由 UI 校验固定模板显示名),
  /// 同名我的模板覆盖。字段深拷贝, 之后改当前类别不影响已存模板。
  Future<void> saveMyTemplate(String name, List<TField> fields) async {
    final tpl = AccountTemplate(
      'my:$name',
      name,
      fields.map((f) => f.copy()).toList(),
    );
    myTemplates.removeWhere((e) => e.name == name);
    myTemplates.add(tpl);
    await saveSetting(
      'myTemplates',
      jsonEncode(myTemplates.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> deleteMyTemplate(String name) async {
    myTemplates.removeWhere((e) => e.name == name);
    await saveSetting(
      'myTemplates',
      jsonEncode(myTemplates.map((e) => e.toJson()).toList()),
    );
  }

  /// 颜色预览等只改内存不落库时通知界面刷新
  void notifyPreview() => notifyListeners();

  /// 保险柜首次设置取消回滚: 恢复进入设置前的凭据快照并落库,
  /// 不保留已设的图案/密码/指纹开关残状态。
  Future<void> restoreVaultLockSnapshot({
    required String? patternHash,
    required String? passwordHash,
    required bool fingerprint,
    required String salt,
  }) async {
    vaultSalt = salt;
    vaultLock.patternHash = patternHash;
    vaultLock.passwordHash = passwordHash;
    vaultLock.fingerprint = fingerprint;
    vaultUnlocked = false;
    await saveSetting('vaultSalt', vaultSalt);
    await saveSetting('vaultPatternHash', patternHash ?? '');
    await saveSetting('vaultPasswordHash', passwordHash ?? '');
    await saveSetting('vaultFingerprint', fingerprint ? '1' : '0');
  }

  Future<Category> addCategory(Kind kind, String name) async {
    final c = Category(
      kind: kind,
      name: name,
      sortOrder: catsOf(kind).length,
      template: kind == Kind.account ? defaultTemplate() : [],
    );
    c.id = _db == null
        ? (categories.map((x) => x.id ?? 0).fold(0, (a, b) => a > b ? a : b) +
              1)
        : await _db!.insert('categories', {
            'kind': kind.name,
            'name': c.name,
            'sortOrder': c.sortOrder,
            'templateJson': jsonEncode(
              c.template.map((f) => f.toJson()).toList(),
            ),
          });
    categories.add(c);
    notifyListeners();
    return c;
  }

  Future<void> saveCategory(Category c) async {
    if (_db == null) {
      notifyListeners();
      return;
    }
    await _db!.update(
      'categories',
      {
        'name': c.name,
        'sortOrder': c.sortOrder,
        'templateJson': jsonEncode(c.template.map((f) => f.toJson()).toList()),
      },
      where: 'id=?',
      whereArgs: [c.id],
    );
    notifyListeners();
  }

  /// 删类别: 条目进回收站, 记原类别名+模板, 恢复时建回
  Future<void> deleteCategory(Category c) async {
    for (final e in entries.where((e) => e.categoryId == c.id)) {
      e.deletedAt ??= DateTime.now().millisecondsSinceEpoch;
      e.origCategoryName = c.name;
      e.origTemplate = c.template.map((f) => f.copy()).toList();
      await _saveEntryRow(e);
    }
    await _db?.delete('categories', where: 'id=?', whereArgs: [c.id]);
    categories.remove(c);
    notifyListeners();
  }

  Future<void> reorderCategories(Kind kind, List<Category> ordered) async {
    for (var i = 0; i < ordered.length; i++) {
      ordered[i].sortOrder = i;
      await saveCategory(ordered[i]);
    }
    notifyListeners();
  }

  Map<String, dynamic> _entryRow(Entry e) => {
    'kind': e.kind.name,
    'categoryId': e.categoryId,
    'payloadEnc': _crypto!.encryptText(jsonEncode(e.payload())),
    'pinned': e.pinned ? 1 : 0,
    'sortOrder': e.sortOrder,
    'createdAt': e.createdAt,
    'updatedAt': e.updatedAt,
    'deletedAt': e.deletedAt,
    'vault': e.inVault ? 1 : 0,
    'vaultAt': e.vaultAt,
    'origCategoryName': e.origCategoryName,
    'origTemplateJson': e.origTemplate == null
        ? null
        : jsonEncode(e.origTemplate!.map((f) => f.toJson()).toList()),
  };

  Future<void> _saveEntryRow(Entry e) async {
    if (e.id == null) {
      e.id = _db == null
          ? (entries.map((x) => x.id ?? 0).fold(0, (a, b) => a > b ? a : b) + 1)
          : await _db!.insert('entries', _entryRow(e));
      entries.add(e);
    } else if (_db != null) {
      await _db!.update(
        'entries',
        _entryRow(e),
        where: 'id=?',
        whereArgs: [e.id],
      );
    }
  }

  Future<void> saveEntry(Entry e) async {
    e.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _saveEntryRow(e);
    notifyListeners();
  }

  Future<void> trashEntry(Entry e) async {
    e.deletedAt = DateTime.now().millisecondsSinceEpoch;
    e.inVault = false;
    e.vaultAt = null;
    final c = catById(e.categoryId);
    if (c != null) {
      e.origCategoryName = c.name;
      e.origTemplate = c.template.map((f) => f.copy()).toList();
    }
    await _saveEntryRow(e);
    notifyListeners();
  }

  /// 移入保险柜: 原列表消失, 记原类别名+模板 (类别被删也能移出建回)
  Future<void> moveToVault(Entry e) async {
    final c = catById(e.categoryId);
    if (c != null) {
      e.origCategoryName = c.name;
      e.origTemplate = c.template.map((f) => f.copy()).toList();
    }
    e.inVault = true;
    e.vaultAt = DateTime.now().millisecondsSinceEpoch;
    await _saveEntryRow(e);
    notifyListeners();
  }

  /// 移出保险柜回原类别; 原类别已删按原模板建回
  Future<void> moveOutVault(Entry e) async {
    var c = catById(e.categoryId);
    if (c == null) {
      c = await addCategory(e.kind, e.origCategoryName ?? '默认');
      if (e.origTemplate != null && e.origTemplate!.isNotEmpty) {
        c.template = e.origTemplate!.map((f) => f.copy()).toList();
        await saveCategory(c);
      }
      e.categoryId = c.id;
    }
    e.inVault = false;
    e.vaultAt = null;
    e.sortOrder = entriesIn(c.id, e.kind).length;
    await _saveEntryRow(e);
    notifyListeners();
  }

  Future<void> _ensureVaultSalt() async {
    if (vaultSalt.isNotEmpty) return;
    final rnd = Random.secure();
    vaultSalt = base64Encode(List.generate(16, (_) => rnd.nextInt(256)));
    await saveSetting('vaultSalt', vaultSalt);
  }

  Future<void> setVaultPattern(List<int>? points) async {
    await _ensureVaultSalt();
    vaultLock.patternHash = points == null
        ? null
        : vaultHash(vaultSalt, points.join('-'));
    vaultUnlocked = false;
    await saveSetting('vaultPatternHash', vaultLock.patternHash ?? '');
  }

  Future<void> setVaultPassword(String? password) async {
    await _ensureVaultSalt();
    vaultLock.passwordHash = password == null
        ? null
        : vaultHash(vaultSalt, password);
    vaultUnlocked = false;
    await saveSetting('vaultPasswordHash', vaultLock.passwordHash ?? '');
  }

  Future<void> setVaultHint(String question, String? answer) async {
    await _ensureVaultSalt();
    vaultLock.hintQuestion = question;
    vaultLock.hintAnswerHash = (answer == null || answer.isEmpty)
        ? null
        : vaultHash(vaultSalt, answer.trim());
    await saveSetting('vaultHintQuestion', question);
    await saveSetting('vaultHintAnswerHash', vaultLock.hintAnswerHash ?? '');
  }

  Future<void> setVaultFingerprint(bool on) async {
    vaultLock.fingerprint = on;
    vaultUnlocked = false;
    await saveSetting('vaultFingerprint', on ? '1' : '0');
  }

  Future<void> setExportDir(String? uri, String? name) async {
    exportDirUri = uri;
    exportDirName = name;
    await saveSetting('exportDirUri', uri ?? '');
    await saveSetting('exportDirName', name ?? '');
  }

  Future<void> setWebDav(
    String url,
    String user,
    String password,
    String folder,
  ) async {
    webdavUrl = url.trim();
    webdavUser = user.trim();
    webdavPassword = password;
    webdavFolder = folder.trim().isEmpty ? 'SuiXinNote' : folder.trim();
    await saveSetting('webdavUrl', webdavUrl);
    await saveSetting('webdavUser', webdavUser);
    await saveSetting('webdavFolder', webdavFolder);
    await saveSetting(
      'webdavPasswordEnc',
      password.isEmpty || _crypto == null ? '' : _crypto!.encryptText(password),
    );
  }

  bool checkVaultPattern(List<int> points) =>
      vaultLock.patternHash != null &&
      vaultHash(vaultSalt, points.join('-')) == vaultLock.patternHash;
  bool checkVaultPassword(String password) =>
      vaultLock.passwordHash != null &&
      vaultHash(vaultSalt, password) == vaultLock.passwordHash;
  bool checkVaultHintAnswer(String answer) =>
      vaultLock.hintAnswerHash != null &&
      vaultHash(vaultSalt, answer.trim()) == vaultLock.hintAnswerHash;

  /// 恢复: 原类别没了按原模板建回
  Future<void> restoreEntry(Entry e) async {
    var c = catById(e.categoryId);
    if (c == null) {
      c = await addCategory(e.kind, e.origCategoryName ?? '默认');
      if (e.origTemplate != null && e.origTemplate!.isNotEmpty) {
        c.template = e.origTemplate!.map((f) => f.copy()).toList();
        await saveCategory(c);
      }
      e.categoryId = c.id;
    }
    e.deletedAt = null;
    e.inVault = false;
    e.vaultAt = null;
    await _saveEntryRow(e);
    notifyListeners();
  }

  Future<void> deleteForever(Entry e) async {
    await _db?.delete('entries', where: 'id=?', whereArgs: [e.id]);
    entries.remove(e);
    notifyListeners();
  }

  Future<void> emptyTrash(Kind k) async {
    for (final e in trashOf(k)) {
      await deleteForever(e);
    }
    notifyListeners();
  }

  Future<void> reorderEntries(List<Entry> ordered) async {
    for (var i = 0; i < ordered.length; i++) {
      ordered[i].sortOrder = i;
      await _saveEntryRow(ordered[i]);
    }
    notifyListeners();
  }

  String exportJson() => jsonEncode({
    'app': 'suixin-notebook',
    'version': 1,
    'categories': categories
        .map(
          (c) => {
            'kind': c.kind.name,
            'name': c.name,
            'template': c.template.map((f) => f.toJson()).toList(),
          },
        )
        .toList(),
    'entries': entries
        .where((e) => e.deletedAt == null && !e.inVault)
        .map(
          (e) => {
            'kind': e.kind.name,
            'category': catById(e.categoryId)?.name,
            'label': e.label,
            'values': e.values,
            'body': e.body,
            'pinned': e.pinned,
            'createdAt': e.createdAt,
          },
        )
        .toList(),
  });

  /// 文本导出: 账户与记事, 不含保险柜/回收站
  String exportText() {
    final buf = StringBuffer();
    buf.writeln('SuiXinNote 导出');
    buf.writeln();
    buf.writeln('【账户】');
    for (final c in catsOf(Kind.account)) {
      for (final e in entriesIn(c.id, Kind.account)) {
        buf.writeln('类别: ${c.name}');
        if (e.label.isNotEmpty) buf.writeln('标签: ${e.label}');
        for (final f in c.template.where((f) => f.enabled)) {
          final v = e.values[f.name] ?? '';
          if (f.type == 'bool') {
            buf.writeln('${f.name}: ${v == '1' ? '是' : '否'}');
          } else if (v.trim().isNotEmpty) {
            buf.writeln('${f.name}: $v');
          }
        }
        buf.writeln();
      }
    }
    buf.writeln('【记事本】');
    for (final c in catsOf(Kind.note)) {
      for (final e in entriesIn(c.id, Kind.note)) {
        buf.writeln('类别: ${c.name}');
        if (e.label.isNotEmpty) buf.writeln('标题: ${e.label}');
        if (e.body.isNotEmpty) buf.writeln(e.body);
        buf.writeln();
      }
    }
    return buf.toString();
  }

  /// Excel (.xlsx) 导出: 本地手写 OOXML zip, 不联网, 不含保险柜/回收站
  Uint8List exportXlsx() {
    final fieldNames = <String>[];
    for (final c in catsOf(Kind.account)) {
      for (final f in c.template.where((f) => f.enabled)) {
        if (!fieldNames.contains(f.name)) fieldNames.add(f.name);
      }
    }
    final accountRows = <List<String>>[
      ['类别', '标签', ...fieldNames, '添加时间'],
    ];
    for (final c in catsOf(Kind.account)) {
      final boolFields = {
        for (final f in c.template)
          if (f.type == 'bool') f.name,
      };
      for (final e in entriesIn(c.id, Kind.account)) {
        accountRows.add([
          c.name,
          e.label,
          for (final name in fieldNames)
            boolFields.contains(name)
                ? ((e.values[name] ?? '') == '1' ? '是' : '否')
                : (e.values[name] ?? ''),
          DateTime.fromMillisecondsSinceEpoch(e.createdAt).toString(),
        ]);
      }
    }
    final noteRows = <List<String>>[
      ['类别', '标题', '正文', '添加时间'],
    ];
    for (final c in catsOf(Kind.note)) {
      for (final e in entriesIn(c.id, Kind.note)) {
        noteRows.add([
          c.name,
          e.label,
          e.body,
          DateTime.fromMillisecondsSinceEpoch(e.createdAt).toString(),
        ]);
      }
    }
    return buildXlsx({'账户': accountRows, '记事本': noteRows});
  }

  /// 备份导出类别: all=全部设置(含全部数据) / data=仅数据。
  /// 仅数据只带类别/条目(含回收站/保险柜条目), 不带设置与保险箱凭据,
  /// 恢复时不动现有设置。全部设置时保险箱凭据只备份哈希与提示, 不含明文。
  String backupJson({bool? includeSettings}) {
    final all = includeSettings ?? settings.backupScope != 'data';
    return jsonEncode({
      'app': 'suixin-notebook-backup',
      'version': 1,
      'scope': all ? 'all' : 'data',
      'categories': categories
          .map(
            (c) => {
              'id': c.id,
              'kind': c.kind.name,
              'name': c.name,
              'sortOrder': c.sortOrder,
              'template': c.template.map((f) => f.toJson()).toList(),
            },
          )
          .toList(),
      'entries': entries
          .map(
            (e) => {
              'id': e.id,
              'kind': e.kind.name,
              'categoryId': e.categoryId,
              'label': e.label,
              'values': e.values,
              'body': e.body,
              'pinned': e.pinned,
              'sortOrder': e.sortOrder,
              'createdAt': e.createdAt,
              'updatedAt': e.updatedAt,
              'deletedAt': e.deletedAt,
              'inVault': e.inVault,
              'vaultAt': e.vaultAt,
              'origCategoryName': e.origCategoryName,
              'origTemplate': e.origTemplate?.map((f) => f.toJson()).toList(),
            },
          )
          .toList(),
      if (all)
        'settings': {
          'themeMode': settings.themeMode,
          'fontSize': settings.fontSize,
          'bgKey': settings.bgKey,
          'bgCustom': settings.bgCustom,
          'menuKey': settings.menuKey,
          'menuCustom': settings.menuCustom,
          'language': settings.language,
          'passwordVisible': settings.passwordVisible,
          'showCategories': settings.showCategories,
          'expandOnOpen': settings.expandOnOpen,
          'listStyle': settings.listStyle,
          'bottomOrder': settings.bottomOrder,
          'exportDirUri': exportDirUri,
          'exportDirName': exportDirName,
          'webdavUrl': webdavUrl,
          'webdavUser': webdavUser,
          'webdavFolder': webdavFolder, // WebDAV 密码不进备份
          'backupScope': settings.backupScope,
          'myTemplates': myTemplates.map((e) => e.toJson()).toList(),
        },
      if (all)
        'vaultLock': {
          'salt': vaultSalt,
          'patternHash': vaultLock.patternHash,
          'passwordHash': vaultLock.passwordHash,
          'hintQuestion': vaultLock.hintQuestion,
          'hintAnswerHash': vaultLock.hintAnswerHash,
          'fingerprint': vaultLock.fingerprint,
        },
    });
  }

  /// 从备份恢复数据与设置。先完整校验, 失败抛错且不破坏现有数据。
  Future<void> restoreBackup(String text) async {
    final j = (jsonDecode(text) as Map).cast<String, dynamic>();
    if (j['app'] != 'suixin-notebook-backup') {
      throw const FormatException('not a suixin backup');
    }
    // ---- 校验并构建 (不动现有数据) ----
    final newCats = <Category>[];
    for (final raw in (j['categories'] ?? []) as List) {
      final m = (raw as Map).cast<String, dynamic>();
      newCats.add(
        Category(
          id: m['id'] as int?,
          kind: m['kind'] == 'note' ? Kind.note : Kind.account,
          name: (m['name'] ?? '') as String,
          sortOrder: (m['sortOrder'] ?? 0) as int,
          template: ((m['template'] ?? []) as List)
              .map((e) => TField.fromJson((e as Map).cast<String, dynamic>()))
              .toList(),
        ),
      );
    }
    final newEntries = <Entry>[];
    for (final raw in (j['entries'] ?? []) as List) {
      final m = (raw as Map).cast<String, dynamic>();
      newEntries.add(
        Entry(
          id: m['id'] as int?,
          kind: m['kind'] == 'note' ? Kind.note : Kind.account,
          categoryId: m['categoryId'] as int?,
          label: (m['label'] ?? '') as String,
          values: ((m['values'] ?? {}) as Map).map(
            (k, v) => MapEntry('$k', '$v'),
          ),
          body: (m['body'] ?? '') as String,
          pinned: (m['pinned'] ?? false) as bool,
          sortOrder: (m['sortOrder'] ?? 0) as int,
          createdAt: m['createdAt'] as int?,
          updatedAt: m['updatedAt'] as int?,
          deletedAt: m['deletedAt'] as int?,
          inVault: (m['inVault'] ?? false) as bool,
          vaultAt: m['vaultAt'] as int?,
          origCategoryName: m['origCategoryName'] as String?,
          origTemplate: m['origTemplate'] == null
              ? null
              : ((m['origTemplate']) as List)
                    .map(
                      (e) =>
                          TField.fromJson((e as Map).cast<String, dynamic>()),
                    )
                    .toList(),
        ),
      );
    }
    final sm = ((j['settings'] ?? {}) as Map).cast<String, dynamic>();
    final vm = ((j['vaultLock'] ?? {}) as Map).cast<String, dynamic>();
    // 仅数据备份: 只恢复数据, 现有设置/保险箱凭据/导出与 WebDAV 配置不动
    final dataOnly = j['scope'] == 'data' || j['settings'] == null;
    // ---- 落库 (事务, 失败回滚) ----
    if (_db != null) {
      await _db!.transaction((txn) async {
        await txn.delete('entries');
        await txn.delete('categories');
        for (final c in newCats) {
          c.id = await txn.insert('categories', {
            if (c.id != null) 'id': c.id,
            'kind': c.kind.name,
            'name': c.name,
            'sortOrder': c.sortOrder,
            'templateJson': jsonEncode(
              c.template.map((f) => f.toJson()).toList(),
            ),
          });
        }
        for (final e in newEntries) {
          e.id = await txn.insert('entries', {
            if (e.id != null) 'id': e.id,
            ..._entryRow(e),
          });
        }
      });
    }
    categories = newCats;
    entries = newEntries;
    if (dataOnly) {
      vaultUnlocked = false;
      notifyListeners();
      return;
    }
    settings
      ..themeMode = (sm['themeMode'] ?? 'system') as String
      ..fontSize = (sm['fontSize'] ?? 'standard') as String
      ..bgKey = (sm['bgKey'] ?? 'default') as String
      ..bgCustom = sm['bgCustom'] as int?
      ..menuKey = (sm['menuKey'] ?? 'blue') as String
      ..menuCustom = sm['menuCustom'] as int?
      ..language = (sm['language'] ?? 'system') as String
      ..passwordVisible = (sm['passwordVisible'] ?? true) as bool
      ..showCategories = (sm['showCategories'] ?? true) as bool
      ..expandOnOpen = (sm['expandOnOpen'] ?? false) as bool
      ..backupScope = sm['backupScope'] == 'data' ? 'data' : 'all'
      ..listStyle = sm['listStyle'] == 'table' ? 'table' : 'card'
      ..bottomOrder =
          ((sm['bottomOrder'] ?? []) as List)
                  .map((e) => '$e')
                  .where(
                    (e) => [
                      'account',
                      'note',
                      'categories',
                      'settings',
                    ].contains(e),
                  )
                  .toList()
                  .length ==
              4
          ? ((sm['bottomOrder']) as List).map((e) => '$e').toList()
          : ['account', 'note', 'categories', 'settings'];
    myTemplates = ((sm['myTemplates'] ?? []) as List)
        .map(
          (e) => AccountTemplate.fromJson((e as Map).cast<String, dynamic>()),
        )
        .where((e) => e.name.isNotEmpty && e.fields.isNotEmpty)
        .toList();
    exportDirUri = sm['exportDirUri'] as String?;
    exportDirName = sm['exportDirName'] as String?;
    webdavUrl = (sm['webdavUrl'] ?? '') as String;
    webdavUser = (sm['webdavUser'] ?? '') as String;
    webdavFolder = ((sm['webdavFolder'] ?? 'SuiXinNote') as String).isEmpty
        ? 'SuiXinNote'
        : sm['webdavFolder'] as String;
    // webdavPassword 不在备份里, 恢复保留本机已存密码
    vaultSalt = (vm['salt'] ?? '') as String;
    vaultLock = VaultLock()
      ..patternHash = vm['patternHash'] as String?
      ..passwordHash = vm['passwordHash'] as String?
      ..hintQuestion = (vm['hintQuestion'] ?? '') as String
      ..hintAnswerHash = vm['hintAnswerHash'] as String?
      ..fingerprint = (vm['fingerprint'] ?? true) as bool;
    vaultUnlocked = false;
    // 设置持久化
    final kv = <String, String>{
      'themeMode': settings.themeMode,
      'fontSize': settings.fontSize,
      'bgKey': settings.bgKey,
      'bgCustom': '${settings.bgCustom ?? ''}',
      'menuKey': settings.menuKey,
      'menuCustom': '${settings.menuCustom ?? ''}',
      'language': settings.language,
      'passwordVisible': settings.passwordVisible ? '1' : '0',
      'showCategories': settings.showCategories ? '1' : '0',
      'expandOnOpen': settings.expandOnOpen ? '1' : '0',
      'backupScope': settings.backupScope,
      'myTemplates': jsonEncode(myTemplates.map((e) => e.toJson()).toList()),
      'listStyle': settings.listStyle,
      'bottomOrder': settings.bottomOrder.join(','),
      'exportDirUri': exportDirUri ?? '',
      'exportDirName': exportDirName ?? '',
      'webdavUrl': webdavUrl,
      'webdavUser': webdavUser,
      'webdavFolder': webdavFolder,
      'vaultSalt': vaultSalt,
      'vaultPatternHash': vaultLock.patternHash ?? '',
      'vaultPasswordHash': vaultLock.passwordHash ?? '',
      'vaultHintQuestion': vaultLock.hintQuestion,
      'vaultHintAnswerHash': vaultLock.hintAnswerHash ?? '',
      'vaultFingerprint': vaultLock.fingerprint ? '1' : '0',
    };
    for (final e in kv.entries) {
      await saveSetting(e.key, e.value);
    }
    notifyListeners();
  }

  Future<int> importJson(String text) async {
    final j = (jsonDecode(text) as Map).cast<String, dynamic>();
    var count = 0;
    final catMap = <String, Category>{};
    for (final raw in (j['categories'] ?? []) as List) {
      final m = (raw as Map).cast<String, dynamic>();
      final kind = m['kind'] == 'note' ? Kind.note : Kind.account;
      final name = m['name'] as String;
      var c = catsOf(kind).where((x) => x.name == name).firstOrNull;
      c ??= await addCategory(kind, name);
      final tpl = ((m['template'] ?? []) as List)
          .map((e) => TField.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
      if (tpl.isNotEmpty) {
        c.template = tpl;
        await saveCategory(c);
      }
      catMap['${kind.name}:$name'] = c;
    }
    for (final raw in (j['entries'] ?? []) as List) {
      final m = (raw as Map).cast<String, dynamic>();
      final kind = m['kind'] == 'note' ? Kind.note : Kind.account;
      var c =
          catMap['${kind.name}:${m['category']}'] ??
          catsOf(kind).where((x) => x.name == m['category']).firstOrNull ??
          catsOf(kind).firstOrNull;
      c ??= await addCategory(kind, '默认');
      final e = Entry(
        kind: kind,
        categoryId: c.id,
        label: (m['label'] ?? '') as String,
        values: ((m['values'] ?? {}) as Map).map(
          (k, v) => MapEntry('$k', '$v'),
        ),
        body: (m['body'] ?? '') as String,
        pinned: (m['pinned'] ?? false) as bool,
        sortOrder: entriesIn(c.id, kind).length,
        createdAt: m['createdAt'] as int?,
      );
      await _saveEntryRow(e);
      count++;
    }
    notifyListeners();
    return count;
  }
}

/// 最小 xlsx (OOXML) 生成: zip stored 方式打包, 无第三方依赖
Uint8List buildXlsx(Map<String, List<List<String>>> sheets) {
  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
  String colName(int i) {
    var n = i + 1, s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  String sheetXml(List<List<String>> rows) {
    final buf = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>',
    );
    for (var r = 0; r < rows.length; r++) {
      buf.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        buf.write(
          '<c r="${colName(c)}${r + 1}" t="inlineStr"><is><t xml:space="preserve">${esc(rows[r][c])}</t></is></c>',
        );
      }
      buf.write('</row>');
    }
    buf.write('</sheetData></worksheet>');
    return buf.toString();
  }

  final names = sheets.keys.toList();
  final files = <String, String>{
    '[Content_Types].xml':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '${[for (var i = 0; i < names.length; i++) '<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}'
        '</Types>',
    '_rels/.rels':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
    'xl/workbook.xml':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
        '${[for (var i = 0; i < names.length; i++) '<sheet name="${esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}'
        '</sheets></workbook>',
    'xl/_rels/workbook.xml.rels':
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '${[for (var i = 0; i < names.length; i++) '<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>'].join()}'
        '</Relationships>',
    for (var i = 0; i < names.length; i++)
      'xl/worksheets/sheet${i + 1}.xml': sheetXml(sheets[names[i]]!),
  };
  return zipStore(files);
}

/// zip 打包 (stored 无压缩), 本地生成 xlsx 用
Uint8List zipStore(Map<String, String> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  void u16(BytesBuilder b, int v) {
    b.addByte(v & 0xff);
    b.addByte((v >> 8) & 0xff);
  }

  void u32(BytesBuilder b, int v) {
    for (var i = 0; i < 4; i++) {
      b.addByte((v >> (8 * i)) & 0xff);
    }
  }

  var count = 0;
  for (final entry in files.entries) {
    final name = utf8.encode(entry.key);
    final data = utf8.encode(entry.value);
    final crc = crc32(data);
    final offset = out.length;
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x0800); // UTF-8 文件名
    u16(out, 0); // stored
    u16(out, 0);
    u16(out, 0x21); // 1980-01-01
    u32(out, crc);
    u32(out, data.length);
    u32(out, data.length);
    u16(out, name.length);
    u16(out, 0);
    out.add(name);
    out.add(data);
    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x0800);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0x21);
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, name.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(name);
    count++;
  }
  final centralStart = out.length;
  out.add(central.toBytes());
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, count);
  u16(out, count);
  u32(out, central.length);
  u32(out, centralStart);
  u16(out, 0);
  return out.toBytes();
}

int crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}

/// 导出默认加密: PBKDF2-HMAC-SHA256 派生密钥 + AES-256-GCM, 文件带格式标识
/// 加密文件包扩展名 .sxn, 内含原格式 (json/xlsx/txt), 解密后还原
Uint8List _pbkdf2(String password, List<int> salt, int iterations, int len) {
  final hmac = crypto.Hmac(crypto.sha256, utf8.encode(password));
  final out = <int>[];
  var block = 1;
  while (out.length < len) {
    var u = hmac.convert([
      ...salt,
      (block >> 24) & 0xff,
      (block >> 16) & 0xff,
      (block >> 8) & 0xff,
      block & 0xff,
    ]).bytes;
    final acc = List<int>.of(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < acc.length; j++) {
        acc[j] ^= u[j];
      }
    }
    out.addAll(acc);
    block++;
  }
  return Uint8List.fromList(out.sublist(0, len));
}

String encryptExport(
  List<int> bytes,
  String password, {
  required String ext,
  required String mime,
}) {
  final rnd = Random.secure();
  final salt = List.generate(16, (_) => rnd.nextInt(256));
  final key = _pbkdf2(password, salt, 100000, 32);
  final box = CryptoBox(key);
  return jsonEncode({
    'magic': 'suixin-encrypted',
    'version': 1,
    'ext': ext,
    'mime': mime,
    'kdf': 'pbkdf2-hmac-sha256',
    'iterations': 100000,
    'salt': base64Encode(salt),
    'data': box.encryptText(base64Encode(bytes)),
  });
}

bool isEncryptedExport(String text) {
  try {
    final j = jsonDecode(text);
    return j is Map && j['magic'] == 'suixin-encrypted';
  } catch (_) {
    return false;
  }
}

/// 解密加密导出包, 错密码抛错 (不破坏现有数据由调用方保证)
({Uint8List bytes, String ext, String mime}) decryptExport(
  String text,
  String password,
) {
  final j = (jsonDecode(text) as Map).cast<String, dynamic>();
  if (j['magic'] != 'suixin-encrypted') {
    throw const FormatException('not encrypted export');
  }
  final salt = base64Decode(j['salt'] as String);
  final key = _pbkdf2(password, salt, (j['iterations'] ?? 100000) as int, 32);
  final plain = CryptoBox(key).decryptText(j['data'] as String);
  return (
    bytes: base64Decode(plain),
    ext: (j['ext'] ?? 'json') as String,
    mime: (j['mime'] ?? 'application/json') as String,
  );
}

// ---------------- 飞牛局域网 WebDAV 导出 ----------------
// 飞牛 fnOS: 系统设置→文件共享协议→WebDAV 开启, 局域网 http://IP:5005 / https://IP:5006,
// Basic 认证, 账号密码为飞牛登录账号。只连用户自己填的地址, 直连不走代理。

class WebDavException implements Exception {
  final int? status;
  final String message;
  WebDavException(this.message, {this.status});
  @override
  String toString() => status == null ? message : '$message (HTTP $status)';
}

/// 地址规整: 只填 IP 时补 http:// 与飞牛默认端口 5005 (https 补 5006)
Uri normalizeWebDavUrl(String input) {
  var s = input.trim();
  if (s.isEmpty) throw WebDavException('empty webdav url');
  if (!s.contains('://')) s = 'http://$s';
  var uri = Uri.parse(s);
  if (uri.host.isEmpty) throw WebDavException('bad webdav url');
  if (!uri.hasPort) {
    uri = uri.replace(port: uri.scheme == 'https' ? 5006 : 5005);
  }
  return uri;
}

bool isPrivateHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h.endsWith('.local') || h.endsWith('.lan')) {
    return true;
  }
  final parts = h.split('.').map(int.tryParse).toList();
  if (parts.length != 4 || parts.any((e) => e == null)) return false;
  final a = parts[0]!, b = parts[1]!;
  return a == 10 ||
      a == 127 ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254);
}

class WebDavClient {
  final Uri base;
  final String user;
  final String password;
  final String folder; // 飞牛上的文件夹, 如 SuiXinNote 或 我的文件/SuiXinNote
  WebDavClient({
    required String url,
    required this.user,
    required this.password,
    required this.folder,
  }) : base = normalizeWebDavUrl(url);

  List<String> get _folderSegs => folder
      .split('/')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty && e != '.' && e != '..')
      .toList();

  Uri _uri(List<String> segs) => base.replace(
    pathSegments: [...base.pathSegments.where((e) => e.isNotEmpty), ...segs],
  );

  Future<int> _request(
    String method,
    Uri uri, {
    List<int>? body,
    String? mime,
    String? depth,
  }) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 8);
    client.findProxy = (_) => 'DIRECT'; // 局域网直连, 不走系统代理/VPN 分流
    // 飞牛 https 5006 自签证书, 仅局域网放行
    client.badCertificateCallback = (cert, host, port) => isPrivateHost(host);
    try {
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 15));
      req.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('$user:$password'))}',
      );
      req.headers.set(HttpHeaders.userAgentHeader, 'SuiXinNote/WebDAV');
      if (depth != null) req.headers.set('Depth', depth);
      if (body != null) {
        req.headers.contentType = ContentType.parse(
          mime ?? 'application/octet-stream',
        );
        req.headers.contentLength = body.length;
        req.add(body);
      }
      final resp = await req.close().timeout(const Duration(seconds: 30));
      await resp.drain<void>();
      return resp.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _ensureFolder(List<String> segs) async {
    for (var i = 1; i <= segs.length; i++) {
      final code = await _request('MKCOL', _uri(segs.sublist(0, i)));
      // 201 新建, 405 已存在; 409 上级不存在时继续逐级建
      if (![201, 405, 409, 301, 302].contains(code)) {
        throw WebDavException('create folder failed', status: code);
      }
    }
  }

  /// 测试连接: PROPFIND 文件夹, 不存在则先建
  Future<void> test() async {
    var code = await _request('PROPFIND', _uri(_folderSegs), depth: '0');
    if (code == 404) {
      await _ensureFolder(_folderSegs);
      code = await _request('PROPFIND', _uri(_folderSegs), depth: '0');
    }
    if (code != 207 && code != 200) {
      throw WebDavException('webdav test failed', status: code);
    }
  }

  /// 上传到 folder/subdir/name, 返回显示路径
  Future<String> upload(
    String subdir,
    String name,
    List<int> bytes,
    String mime,
  ) async {
    final segs = [..._folderSegs, subdir];
    await _ensureFolder(segs);
    final code = await _request(
      'PUT',
      _uri([...segs, name]),
      body: bytes,
      mime: mime,
    );
    if (![200, 201, 204].contains(code)) {
      throw WebDavException('webdav upload failed', status: code);
    }
    return '${base.host}:${base.port}/${[...segs, name].join('/')}';
  }
}
