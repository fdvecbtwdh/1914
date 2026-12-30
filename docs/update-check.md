# 更新检查（Update Check）

游戏启动后自动查 GitHub Releases 有没有新版本；发现新版本在主菜单右侧弹出一条可点击的横幅，点击打开
更新详情面板（版本号、发布时间、更新说明、平台下载按钮、发布页链接、「不再提示此版本」）。

代码：

| 文件 | 说明 |
|---|---|
| `scripts/update/update_checker.gd` | autoload `UpdateChecker`：查询、版本比较、release JSON 解析、跳过版本/间隔记录、信号 |
| `scripts/ui/update_panel.gd` | `UpdatePanel`（`CanvasLayer`，layer 70）：更新详情面板 |
| `scripts/ui/main_menu.gd` | 监听 `UpdateChecker.update_available` → 右上角横幅（「发现新版本 vX — 点击查看更新内容」） |
| `scripts/ui/settings_panel.gd` | 设置 → 「关于」→「检查更新」按钮（手动检查；发现新版本直接打开 `UpdatePanel`） |
| `scripts/debug/debug_ops.gd` | 调试命令 `update`（立即检查）+ 调试菜单「系统」页「检查更新」按钮 |
| `tests/test_update_check.gd` | 回归测试（89 项断言，已接入 CI） |
| `project.godot` | `application/config/version = "0.2.0"` 是「当前版本」的唯一来源 |

## 数据源

- 主：`GET https://api.github.com/repos/fdvecbtwdh/1914/releases/latest`
  （`Accept: application/vnd.github+json` + `User-Agent: 1914-game/<当前版本>`；公开仓库不需要 token）
  → `tag_name` / `name` / `body`（更新说明原文）/ `html_url` / `published_at` / `assets[]`（`name`、`browser_download_url`、`size`）
- 兜底：`GET https://github.com/fdvecbtwdh/1914/releases/latest`，**不跟随跳转**，读取 `302` 的 `Location`
  （`.../releases/tag/vX.Y.Z`）拿到 tag。API 限流（403）/超时/解析失败时使用；此路径**没有更新说明与附件列表**，
  面板会显示一行提示，只提供「打开发布页面」。
- 两条都失败 → `check_failed` 信号（日志里一行 `[UpdateChecker] check failed: …`），不弹窗、不打扰。

## 版本比较

`parse_version("v0.2.0") → [0, 2, 0]`：去掉前导 `v`，去掉 `-pre` / `+build` 后缀，按 `.` 分段转整数。
`compare_versions` 逐段按数值比（`0.1.10 > 0.1.9`），数字相同则正式版 > 预发布版（`1.0.0 > 1.0.0-beta`）。
只有 `-alpha` / `-beta` / `-rc` / `-dev` / `-pre` / `-nightly` 这类后缀算预发布；其它 `-` 后缀（如 `0.2.0-hotfix1`）
按「主版本号相同 = 无法判定谁新」处理（`compare_versions == 0`，不提示）。预发布之间不比较序号（`rc1` vs `rc2` 视为相同）。
任一方解析不了时返回 0（当作相同，宁可不提示也不误报）。`is_newer(latest, current) = compare_versions > 0`。

当前版本来自 `ProjectSettings.get_setting("application/config/version")`（`project.godot` 的 `config/version`）。
发版时：改 `project.godot` 的 `config/version` 并打 `vX.Y.Z` tag（CI 的 release job 会自动建 Release）。

## 时机与频率

| 情况 | 行为 |
|---|---|
| 正常启动（桌面/Android） | 延迟 ~1s 自动查一次；距上次成功检查不足 **6 小时**则跳过 |
| `--headless`（CI、测试） | **不自动查**（除非显式 `--update-check`） |
| `--no-update-check` | 关闭自动检查（设置里的手动「检查更新」仍可用） |
| `--update-check` | 启动时强制查一次（忽略 6 小时间隔） |
| `--update-url=<url>` | 换 API 地址（镜像/自建代理/本地测试服务器） |
| 设置 → 关于 → 检查更新 | `check_now(true)`，忽略间隔；已是最新/失败显示在状态行，发现新版本打开 `UpdatePanel` |
| 调试菜单 `update` | `check_now(true)`，结果看日志/主菜单横幅 |

上次检查时间与跳过的版本记在 `user://settings.cfg` 的 `[update]` 节（`last_check_unix`、`skipped_version`），
读写时用 `ConfigFile` 只动这两个键，不覆盖 `[settings]` / `[keys]` / `[i18n]`。

## 界面

### 主菜单横幅

`UpdateChecker.update_available` → 若 `info.version != UpdateChecker.skipped_version()`，在右上角
（`x = vs.x - 396`，`y = 44`，380×52）放一个按钮「发现新版本 vX.Y.Z — 点击查看更新内容」。
点它 → `UpdatePanel.open(self, info)`。主菜单 `_ready` 时也会读一次已缓存的 `is_update_available()` / `get_last_info()`。
用户点「不再提示此版本」→ `UpdateChecker.version_skipped` 信号 → 主菜单把已有横幅立刻撤掉（重启后同一版本也不会再弹）。
连续发现不同版本时只更新横幅文字（不叠第二个横幅）。

### 更新详情面板 `UpdatePanel`

- 标题「发现新版本 vX.Y.Z」、`当前版本：v0.1.0  →  最新版本：vX.Y.Z`、`发布时间：YYYY-MM-DD`；
- 更新说明：`ScrollContainer` 里的可换行 `Label`，内容为 release `body` 原文（不解析 Markdown）；空则提示去打开发布页；
- 按钮：`下载 Windows 版` / `下载 Android 版`（按 `OS.get_name()` 与 `assets` 里名字含 `Windows`+`.zip` / `Android`+`.apk` 的附件匹配，找不到按钮不显示）、
  `打开发布页面`、`不再提示此版本`（写 `skipped_version`）、`关闭`；
- 所有外链用 `OS.shell_open(url)` 交给系统浏览器（只接受 `http(s)://`，其它 scheme 一律拒绝并提示）；`--headless` 下只写一行状态文字不崩；
- 同一时间只保留一个面板：再 `UpdatePanel.open()` 会复用已打开的那个并用新 `info` 重建内容；
- `Esc` 关闭。

### 设置「关于」页

「检查更新」按钮：状态行显示「正在检查更新…」→ 成功无新版本「已是最新版本（vX）」/ 失败「检查更新失败：…」/
有新版本「发现新版本 vX」并直接打开 `UpdatePanel`。

### 调试菜单

`update` 命令（系统页也有按钮）：`UpdateChecker.check_now(true)`，返回「正在检查更新…（结果见日志与主菜单提示）」。
同一时间只允许一个检查在跑（`check_now` 返回 `false` 表示已有检查在进行中）。

## API（`UpdateChecker` autoload）

```gdscript
signal check_started()
signal update_available(info: Dictionary)          # 有比当前版本新的 release
signal up_to_date(current: String, latest: String)
signal check_failed(message: String)

func current_version() -> String
func check_now(force := true) -> bool              # false = 已有检查在进行中
func is_checking() -> bool
func is_update_available() -> bool
func get_last_info() -> Dictionary                 # 最近一次拿到的 release（规范化后）
func skip_version(version: String) -> void
func skipped_version() -> String
func last_check_unix() -> int

static func parse_version(s: String) -> Array      # "v0.2.0" → [0,2,0]
static func compare_versions(a: String, b: String) -> int   # 1 / 0 / -1
static func is_newer(latest: String, current: String) -> bool
static func normalize_version(tag: String) -> String
static func parse_release_json(text: String) -> Dictionary
static func asset_url_for_platform(info: Dictionary, os_name := "") -> String
```

`info` 结构（`parse_release_json` 的输出）：

```json
{
  "version": "0.2.0", "tag": "v0.2.0", "name": "1914 v0.2.0",
  "body": "## What's Changed\n...", "html_url": "https://github.com/.../releases/tag/v0.2.0",
  "published_at": "2027-01-02T03:04:05Z", "prerelease": false,
  "assets": [{"name": "1914-Windows.zip", "url": "https://.../1914-Windows.zip", "size": 123}],
  "from_fallback": false
}
```

## 已知限制

- GitHub API 匿名限流是 **每 IP 每小时 60 次**；本客户端 6 小时最多自动查一次，正常远低于限额；超限时走 302 兜底（只有 tag）。
- 302 兜底拿不到更新说明与附件，只能「打开发布页面」；若 `Location` 是相对路径会补成 `https://github.com` 开头的绝对地址。
  `asset_url_for_platform` 依赖附件命名约定（名字含 `Windows`/`Android` 且后缀 `.zip`/`.apk`），改 CI 产物命名要同步这里。
- GitHub 响应里 `body` / `html_url` / `assets` 为 `null` 时按空字符串 / 空数组处理（不会显示成 `<null>`）。
- `settings.cfg` 解析失败（文件损坏）时不写盘，只打一条 `[UpdateChecker] cannot parse …`，避免覆盖其它节。
- 只查「latest」：`prerelease` 的 Release 不会被 GitHub 的 `/releases/latest` 返回
  （beta 版不推送更新提示；每次 push 到 master 由 CI 自动更新的滚动预发布 `nightly` 也是 prerelease，同样不会触发更新提示）。
- 下载按钮只是用系统浏览器打开附件链接，不做应用内下载/自动安装/校验。
- 更新检查没有本地缓存 `body`：重启后未完成检查前不会再显示上次发现的版本横幅（`get_last_info()` 是内存态）。
- 更新面板/横幅文案已接入 i18n（`data/i18n/ui_en.json`）；日志（`[UpdateChecker] …`）不翻译。
- 头less（CI）不自动联网；`tests/test_update_check.gd` 用注入假响应的方法测试状态机，不访问网络
  （唯一会发起真实请求的是 `update` 调试命令那一条用例，测试结束时 `cancel_request()` 并复位状态）。
