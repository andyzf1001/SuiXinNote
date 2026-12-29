# 随心记事本 SuiXinNote

纯本地加密的账户与记事本 Android 应用：账号密码和长文本记事都存在手机本机，AES-256-GCM 字段级加密，不注册、不上云、没有服务器。

- 介绍与下载页：https://suixinnote.andyzf2018.ipv64.net/
- 下载最新版 APK：https://github.com/andyzf1001/SuiXinNote/releases/latest
- 源码仓库：https://github.com/andyzf1001/SuiXinNote
- 当前版本：1.0.31（Android，包名 `app.andy.suixin`，minSdk 24 / targetSdk 36）
- 详细功能说明：[docs/功能说明.md](docs/功能说明.md)

## 产品优势

- **记事 + 记账户一体**：一个应用同时管账号密码和长文本记事，账户、记事本、保险柜、回收站都在同一套类别与操作习惯下，不用在记事本和密码管理器之间来回切换。市面上同类产品大多只能记事、或只能记账户，两边的数据和习惯都是割裂的。
- **本地存储，不上云**：数据只存在手机本机 SQLite，条目内容 AES-256-GCM 字段级加密，密钥由 Android Keystore 托管；不注册、没有服务器、没有云同步，账号密码不离开你的手机。
- **批量添加**：账户可连续添加、批量添加（同页多条一起填、一起存），批量编辑、批量移动、批量删除也都有；同类产品大多只能一条一条加，搬家或整理几十个账号时差距很明显。
- **导出自由**：可导出 JSON / Excel / 文本，默认加密导出（`.sxn`），也可明文导出；完整备份/恢复含全部数据与设置，还能导出到本机文件夹或局域网飞牛 WebDAV，数据不被锁死在应用里。

## 功能

- **账户管理**：按类别管理账号，内置模板（默认 / 邮箱账户 / 银行卡 / 社交账号 / 游戏账号 / 服务器 / 网站·API / 证件），字段可增删改、启用开关，支持保存为「我的模板」；文本 / 密码 / 布尔 / 长文本四种字段类型。
- **记事本**：标题与正文分离，富文本标记（标题、加粗、斜体、下划线、列表、引用、图片），记事内搜索，自动保存。
- **保险柜**：账户和记事本各有一个保险柜，没设置解锁方式时可直接打开；设置图案、指纹或密码中任一种后，打开时弹对应验证（可设提示问题），收起或切页自动重新锁定。
- **回收站**：删除先进回收站，可恢复或彻底删除；保险柜条目删除同样走回收站。
- **列表与操作**：卡片 / 表格两种列表样式，类别分组或平铺，一键展开/收起，搜索，长按多选（全选 / 移动到 / 排序 / 移入保险柜 / 删除），同类别内拖动排序，置顶，复制全部，分享。
- **显示与语言**：浅色 / 深色 / 跟随系统，多套背景色与菜单底色，字体大小四档，密码可见开关，底部菜单四项可长按拖动排序；简体中文 / English / 日本語，跟随系统或手动切换。
- **导出与备份**：导出 JSON / Excel (.xlsx) / 文本 (.txt)，默认加密导出（设导出密码，生成 `.sxn` 加密文件），也可明文导出；完整备份/恢复（含全部数据与设置，保险柜凭据只备份哈希与提示，不含明文）；可导出到本机文件夹，或局域网飞牛 WebDAV 文件夹。
- **检查更新**：设置 → 关于 → 检查更新，查询国内更新源，有新版在版本页显示新版本号和更新说明，点「确认更新」显示下载进度、下载完成后引导安装；无新版提示已是最新，失败提示重试。更新由用户手动触发，应用不会在后台自动联网。

## 界面截图

<p>
  <img src="docs/screenshots/accounts.png" width="240" alt="账户主界面">
  <img src="docs/screenshots/intro.png" width="240" alt="产品介绍页">
  <img src="docs/screenshots/about.png" width="240" alt="关于页">
</p>

- **账户主界面**（左）：账户按类别分组，顶部搜索与类别标签固定，下方回收站与保险柜图标同色；右下加号随时添加，底部四项在账户 / 记事本 / 分类管理 / 设置之间切换——记事与记账户在同一个应用里。
- **产品介绍页**（中）：账户管理、记事本、保险柜、加密备份与恢复四段功能说明一页看全。
- **关于页**（右）：图标、名称、版本、简单介绍、检查更新、产品介绍与作者统一整卡布局。

### 网页版效果（测试数据）

<p>
  <img src="docs/screenshots/web-accounts.png" width="260" alt="网页版账户列表（测试数据）">
  <img src="docs/screenshots/web-notes.png" width="260" alt="网页版记事本列表（测试数据）">
</p>

- **账户列表**（左）：按类别分组，谷歌/微软/邮箱/银行卡等测试数据一键展开。
- **记事本列表**（右）：生活/工作分类、回收站与保险柜。

## 安装

1. 打开 https://github.com/andyzf1001/SuiXinNote/releases/latest ，下载 `SuiXinNote.Android.V<版本号>.apk`。
2. 在手机上打开 APK 安装（首次可能需要在系统设置里允许「安装未知应用」）。
3. 升级直接覆盖安装即可，数据保留；请认准同一签名包，不要混装其他来源的同名包。

## 自动更新说明

应用内「检查更新」只做一件事：手动点击时向国内更新源 `version.json` 发一次 GET 请求，比对最新版本与当前版本。有新版时在版本页显示新版本号和更新说明，点「确认更新」下载 APK（带进度），下载完成后打开系统安装器引导安装；若未授予「安装未知应用」权限，会先跳到系统设置，返回后自动继续安装（也可点「继续安装」手动重试）（已下载的包不重下）。也可复制下载链接。应用不在后台轮询、不静默安装，安装确认始终由用户完成。

## 隐私

- 数据只存本机 SQLite，条目内容 AES-256-GCM 字段级加密，密钥由 Android Keystore 托管（flutter_secure_storage）。
- 没有账号系统、没有云同步、没有统计分析、没有广告、没有第三方 SDK 上报。
- INTERNET 权限仅用于两件用户主动触发的事：① 导出/备份到用户自己填写的局域网飞牛 WebDAV；② 手动点击「检查更新」查询国内更新源。WebDAV 密码加密存本机，不进备份文件。
- 加密导出/备份文件用导出密码加密，密码不对无法导入；明文导出含密码，请妥善保管。
- 卸载应用会删除本机数据，请提前备份。

## 从源码构建

需要 Flutter（Dart SDK ^3.13.7）与 Android SDK：

```bash
flutter pub get
flutter analyze
flutter test --concurrency=1
flutter build apk --release
```

正式签名：把 `android/key.properties.example` 复制为 `android/key.properties`，填入你自己的 keystore 路径与密码（该文件已被 `.gitignore` 忽略，切勿提交）。没有 `key.properties` 时 release 构建使用 debug 签名，只能本地验证，不能覆盖正式版安装。

## 许可证

[MIT](LICENSE)

---

## English

**SuiXinNote （随心记事本）** is a local-only, encrypted accounts & notes app for Android. Account credentials and long-form notes stay on your phone, encrypted field-by-field with AES-256-GCM (key in Android Keystore). No sign-up, no cloud, no server, no analytics, no ads.

- Website & download: https://suixinnote.andyzf2018.ipv64.net/
- Latest APK: https://github.com/andyzf1001/SuiXinNote/releases/latest
- Current version: 1.0.31 (`app.andy.suixin`, minSdk 24 / targetSdk 36)

### Why SuiXinNote

- **Notes + accounts in one app**: credentials and long-form notes live side by side with the same categories and gestures, instead of splitting your data between a notes app and a password manager.
- **Local-only storage**: data stays in on-device SQLite, encrypted field-by-field with AES-256-GCM (key in Android Keystore). No sign-up, no server, no cloud sync.
- **Batch adding**: add accounts continuously or in batches on one page, plus batch edit / move / delete — most similar apps only let you add entries one by one.
- **Free export**: JSON / Excel / text export, encrypted by default (`.sxn`), full backup & restore, export to a local folder or a LAN Feiniu WebDAV folder. Your data is never locked in.

### Features

- **Accounts** by category with built-in templates (default, email, bank card, social, game, server, website/API, ID document), customizable fields (text / password / boolean / long text) and your own saved templates.
- **Notes** with separate title and body, rich-text markers, in-note search, auto-save.
- **Vault** in both Accounts and Notes: locked by default, pattern + fingerprint + password unlock with a hint question; re-locks when collapsed or when you switch pages.
- **Trash** with restore / delete forever; card or table list styles, grouping, expand/collapse all, search, long-press multi-select (move, sort, vault, delete), drag-to-sort within a category, pinning, copy-all and sharing.
- **Display & language**: light / dark / system theme, background and menu color presets, four font sizes, show-passwords toggle, reorderable bottom menu; Simplified Chinese / English / Japanese.
- **Export & backup**: JSON / Excel / text export, encrypted by default (`.sxn` file with your export password), full backup & restore (vault credentials backed up as hashes + hint only), export to a local folder or a LAN Feiniu WebDAV folder.
- **Update check**: Settings → About → Check for updates queries the GitHub Releases API once, only when you tap it; if a newer version exists it shows the new version number and release notes; tapping "Download update" downloads the APK with progress and then opens the system installer (if install permission is missing, it detours to system settings and offers "Continue install" afterwards). No background polling, no silent installs.

### Web version (demo data)

<p>
  <img src="docs/screenshots/web-accounts.png" width="260" alt="Web accounts list (demo data)">
  <img src="docs/screenshots/web-notes.png" width="260" alt="Web notes list (demo data)">
</p>

- **Accounts list** (left): Accounts list grouped by category (demo data).
- **Notes list** (right): Notes list with categories, trash and vault (demo data).

### Install

Download `SuiXinNote.Android.V<version>.apk` from https://github.com/andyzf1001/SuiXinNote/releases/latest and install it (you may need to allow installing unknown apps). Upgrades install over the existing app and keep your data; only use packages signed with the same key.

### Privacy

Data lives only in on-device SQLite, AES-256-GCM field-level encrypted, key held by Android Keystore. No accounts, no cloud sync, no analytics, no ads. The INTERNET permission is used only for user-triggered actions: exporting to your own LAN WebDAV server, and the manual update check against GitHub Releases. Uninstalling deletes local data — back up first.

### Build from source

Requires Flutter (Dart SDK ^3.13.7) and the Android SDK:

```bash
flutter pub get
flutter analyze
flutter test --concurrency=1
flutter build apk --release
```

For release signing, copy `android/key.properties.example` to `android/key.properties` and fill in your own keystore (git-ignored; never commit it). Without it, release builds use the debug key for local verification only.

### License

[MIT](LICENSE)
