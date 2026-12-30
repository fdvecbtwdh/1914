# 设置与键位

主菜单底部「设置」按钮打开设置面板（`SettingsPanel`，`CanvasLayer` layer 60，高于普通 UI、低于 `DebugMenu` 的 100）。
面板由 8 个标签页组成：**通用 / 显示 / 界面 / 对局 / 联机 / 调试 / 键位 / 关于**。

代码位置：

| 文件 | 说明 |
|---|---|
| `scripts/settings/settings.gd` | autoload `Settings`：设置项默认值 / 校验 / 持久化 / `apply_display()` / 左下角 FPS 计数 / F11 切换全屏 |
| `scripts/settings/keybinds.gd` | autoload `Keybinds`：`InputMap` 动作、可重绑定、冲突互换、持久化、键位文案 |
| `scripts/ui/settings_panel.gd` | `class_name SettingsPanel`：设置面板 UI（全部代码构建，无 `.tscn`） |
| `scripts/ui/main_menu.gd` | 「设置」入口；主机 IP / 中继地址默认值读写 |
| `tests/test_settings_check.gd` | 设置项 / 持久化 / 面板回归测试 |
| `tests/test_keybinds_check.gd` | 键位 / InputMap / 冲突互换 / HandManager 与 DebugMenu 接线回归测试 |

## 设置项清单

所有设置项平铺在 `Settings.DEFAULTS`，持久化在 `user://settings.cfg` 的 `[settings]` 节。非法 key 或非法值会被 `set_value` 直接忽略（返回 `false`，不写盘、不发信号）。

| key | 默认值 | 取值 | 设置页位置 | 行为 / 生效时机 |
|---|---|---|---|---|
| `fullscreen` | `false` | bool | 显示 | `DisplayServer.window_set_mode()`；即时（`apply_display()`）。F11 也切换它 |
| `resolution` | `"1152x648"` | `1152x648` / `1280x720` / `1600x900` / `1920x1080` | 显示 | 仅窗口模式生效：设置窗口尺寸并居中；即时（`apply_display()`） |
| `vsync` | `true` | bool | 显示 | `DisplayServer.window_set_vsync_mode()`；即时（`apply_display()`） |
| `fps_limit` | `0` | `0`(不限) / `30` / `60` / `120` / `144` | 显示 | `Engine.max_fps = n`；即时（`apply_display()`） |
| `always_on_top` | `false` | bool | 显示 | 仅桌面平台 `WINDOW_FLAG_ALWAYS_ON_TOP`；即时（`apply_display()`） |
| `show_fps` | `false` | bool | 显示 | `Settings` 自建 `CanvasLayer(layer=95)` 左下角小 Label（`(10, vs.y-56)`，位于战斗操作提示行上方）；`changed` 信号即时显隐 |
| `show_beta_banner` | `true` | bool | 界面 | `BetaBanner.attach()` 按它决定初始可见性；设置切换时立即对当前场景 `BetaBanner` 做显示 / 隐藏（无则 `attach`） |
| `show_key_hints` | `true` | bool | 界面 | 战斗界面底部快捷键提示行（`HandManager._hint_label`）显隐；下次进入战斗生效 |
| `battle_animations` | `true` | bool | 界面 | `Board._on_action_applied()` 入口检查，关闭后只跳过动画（状态渲染照旧）；下次进入战斗生效 |
| `ai_speed` | `0.45` | `0.2` / `0.45` / `0.8` | 对局 | 传给 `AIDirector.setup(..., interval)`；下一局 AI 对战生效 |
| `ai_debug_log` | `false` | bool | 对局 | `AIDirector.debug_log`；下一局 AI 对战生效 |
| `relay_url` | `"ws://127.0.0.1:24566"` | 非空且以 `ws://` 或 `wss://` 开头 | 联机 | 主菜单中继地址输入框默认值；点「创建房间」/「加入房间」时把输入框内容写回（`save=true`） |
| `last_host_ip` | `"127.0.0.1"` | 非空字符串 | 联机 | 主菜单主机 IP 输入框默认值；点「加入游戏」/「创建局域网游戏」时写回（`save=true`） |
| `debug_button` | `true` | bool | 调试 | 是否允许显示右上角调试按钮（`DebugMenu._should_enable()`）；下次启动生效（见下方优先级） |

平台限制：显示页在非桌面平台（Android / iOS / Web）显示「当前平台不支持」并禁用全屏 / 分辨率 / 垂直同步 / 窗口置顶控件；`apply_display()` 在 `headless` 下直接返回，非桌面平台只应用 `fps_limit`（`Engine.max_fps`），不调用窗口模式 / 尺寸 / 置顶 API。**全新安装**（`settings.cfg` 里还没有 `[settings]` 节）启动时不调 `apply_display()`，保留 `project.godot` 的 `window/size/mode=2`（最大化）；保存过设置后按设置里的全屏 / 分辨率应用。

测试/CI 隔离：`headless` 下 `Settings` 不读 `settings.cfg`（用默认值）、`Keybinds` 用默认键位、`I18n` 固定 `zh_CN`——本机游戏里改过的设置不会把本地测试带偏；持久化本身照常（测试里显式 `load_settings()` / `Keybinds.reload()` / `set_language(..., true)` 验证）。

## 标签页

- **通用**：语言（`简体中文` / `English`，取自 `I18n.get_languages()`，切换调用 `I18n.set_language(code)` 并重建设置面板；主菜单监听 `language_changed` 即时刷新，战斗/结算等场景下次进入生效）+ 说明文字。
- **显示**：全屏、分辨率、垂直同步、帧率上限、窗口置顶、显示 FPS。变更后立即调用 `Settings.apply_display()`。
- **界面**：显示 Beta 横幅、显示快捷键提示、战斗动画。
- **对局**：AI 行动速度（慢 `0.8` / 标准 `0.45` / 快 `0.2` 秒）、AI 调试日志。
- **联机**：默认中继地址 + 「应用」、默认主机 IP + 「应用」；非法输入在面板底部状态行提示。
- **调试**：显示调试按钮（提示「修改后需重启游戏生效。」）+ 只读信息：调试菜单当前是否启用（`/root/DebugMenu.is_enabled()`）、版本号。
- **键位**：见下节。
- **关于**：版本号（`ProjectSettings` 的 `application/config/version`，当前 `0.2.0`）、Godot 版本、「打开用户数据目录」、「恢复默认设置」（面板内二段确认：确认恢复默认？[确认][取消]）、「检查更新」（调 `UpdateChecker.check_now(true)`：发现新版本打开 `UpdatePanel`、已是最新/失败在状态行提示；见 `docs/update-check.md`）。

面板行为：`Esc` 关闭面板（键位捕捉状态下 `Esc` 仅取消捕捉）；关闭按钮 `queue_free()`；任何控件变更立即 `Settings.set_value(...)`。深色半透明 `StyleBoxFlat`（背景色 + 圆角，不使用分边 border 属性，避免 Android 导出模板缺属性）。

## 键位（Keybinds）

独立标签页：每个动作一行（左：动作显示名；中：当前键位按钮，点击进入捕捉；右：「重置」），底部「全部恢复默认」。
捕捉时按钮文字变「请按键…」，再点一次或按 `Esc` 取消捕捉；捕捉期间输入被 `get_viewport().set_input_as_handled()` 吞掉，不会同时触发其它快捷键或关闭面板。
下一个按下的 `InputEventKey`（`pressed 且 not echo`）作为新键：单修饰键（Shift/Ctrl/Alt/Meta 等）与 `KEY_NONE` 不接受（`is_rebindable()` 为 `false`，忽略并在状态行提示）；有冲突时调用 `set_keycode`（内部互换）并在状态行提示「已与「%s」互换键位」。

### 动作表

| InputMap 动作 | 默认键 | 显示名（msgid） | 使用处 |
|---|---|---|---|
| `select_card_1` | `KEY_1` | 选择卡牌 1 | `HandManager._input()` |
| `select_card_2` | `KEY_2` | 选择卡牌 2 | 同上 |
| `select_card_3` | `KEY_3` | 选择卡牌 3 | 同上 |
| `select_card_4` | `KEY_4` | 选择卡牌 4 | 同上 |
| `select_card_5` | `KEY_5` | 选择卡牌 5 | 同上 |
| `next_phase` | `KEY_SPACE` | 下一阶段 | `HandManager._input()` → `skip_phase_pressed` |
| `end_turn` | `KEY_ENTER` + `KEY_KP_ENTER` | 结束回合 | `HandManager._input()` → `end_turn_pressed` |
| `cancel` | `KEY_ESCAPE` | 取消部署 / 取消选择 | `HandManager._input()` → `cancel_deploy()` |
| `toggle_fullscreen` | `KEY_F11` | 切换全屏 | `Settings._input()` → 翻转 `fullscreen` 并 `apply_display()`（桌面非 headless） |
| `debug_menu_toggle` | `KEY_F3` | 打开/关闭调试面板 | `DebugMenu._input()`（仅 `_enabled` 时） |

- 绑定事件统一用 `physical_keycode`（`pressed = true`）写入 `InputMap`。
- `HandManager` 按钮文案 `tr("下一阶段 [%s]") % Keybinds.key_text("next_phase")` / `tr("结束回合 [%s]") % Keybinds.key_text("end_turn")`；底部提示桌面版由 `Keybinds.key_text(...)` 拼接，触屏文案不变。键位改动在下次进入战斗时反映到按钮/提示文案。
- `DebugMenu` 的 F3 已改为 `event.is_action_pressed("debug_menu_toggle")`；日志/状态文字里的「F3」提示保持原文。

### 冲突互换规则

`set_keycode(action, keycode)` 把 `action` 的绑定替换为**单个** `keycode`。若另一个动作当前已绑定该键（`find_conflict(action, keycode)` 返回占用者，按 `ACTIONS` 顺序检查），先把该动作改绑为当前动作原来的主键（`get_keycode(action)`，没有则清空），再把当前动作改绑为新键。这样不会出现两个动作共用一个键；原来多键绑定的动作（如 `end_turn` 的 Enter + 小键盘 Enter）在互换/重绑后只保留主键（恢复默认可还原两个键）。

### 持久化

`[keys]` 节：`action 名 = int keycode`（每个动作只存主键，与 `[settings]` / `[i18n]` 同文件）。
保存用 `ConfigFile.load → set_value → save`，保留其它节；读取路径跟随 `Settings.config_path`（测试可把两者一起改到临时文件）。

### 测试中 `physical_keycode` 与 `push_input`

实测结论（Godot 4.7.2 headless）：动作事件只设 `physical_keycode` 时，测试里用 `var ev := InputEventKey.new(); ev.keycode = KEY_SPACE; ev.pressed = true`（未设 `physical_keycode`）`push_input()` **不能**命中 `event.is_action_pressed(...)`。真实键盘事件同时携带 `keycode` 与 `physical_keycode`，所以生产代码保持 `physical_keycode` 绑定不改；测试构造合成事件时同时设置 `ev.keycode = KEY_X; ev.physical_keycode = KEY_X`。`tests/test_debug_menu_check.gd` 的 F3 / Space / Enter 合成事件已按此补上 `physical_keycode`。

## `Settings` API（autoload `/root/Settings`）

常量：`CONFIG_PATH = "user://settings.cfg"`、`SECTION = "settings"`、`RESOLUTIONS`、`FPS_LIMITS`、`AI_SPEEDS`、`DEFAULTS`。
变量：`config_path`（默认 `CONFIG_PATH`，测试可改成临时路径；Keybinds 也读它）。
信号：`changed(key: String, value: Variant)`。

| API | 说明 |
|---|---|
| `get_value(key) -> Variant` | 读当前值；未知 key 返回 `null` |
| `set_value(key, value, save := true) -> bool` | 校验 key 存在且值合法（bool / 枚举字符串 / 枚举整数 / 枚举浮点 / 非空字符串 / `ws://`、`wss://` 前缀）；非法返回 `false` 并忽略；成功则更新、发 `changed`、`save` 时写盘 |
| `reset_all(save := true)` | 全部回默认；对值有变化的 key 发 `changed`；可选写盘 |
| `load_settings()` | 从当前 `config_path` 重读（缺失/非法回退默认）、`apply_display()`、更新 FPS 显示；只对值有变化的 key 发 `changed` |
| `apply_display()` | 应用全屏 / 分辨率 / 垂直同步 / 帧率上限 / 窗口置顶；headless 直接 return |
| `is_desktop_platform() -> bool`（static） | Windows / macOS / Linux 判定 |

FPS 计数：`Settings` 在 `_ready()` 创建 `CanvasLayer(layer=95, process_mode=ALWAYS)` + 左下角 Label（字号 11、半透明，文案 `tr("FPS: %d")`），每 0.25 秒刷新一次 `Engine.get_frames_per_second()`；`show_fps` 开关经 `changed` 即时生效。

`Settings._input()` 监听 `toggle_fullscreen`（仅桌面非 headless）：翻转 `fullscreen` → `set_value` → `apply_display()`，打开中的设置面板通过 `changed` 刷新勾选。

自动响应：`changed` 里 `show_fps` 即时显隐 FPS 层；`show_beta_banner` 即时切换当前场景 `BetaBanner` 的可见性（节点不存在时 `BetaBanner.attach`）。

## `Keybinds` API（autoload `/root/Keybinds`）

常量：`ACTIONS`（按上表顺序，每项 `{action, keys, label}`）、`SECTION = "keys"`。
信号：`bindings_changed`。

| API | 说明 |
|---|---|
| `action_label(action) -> String`（static） | 动作显示名（`TranslationServer.translate(中文 msgid)`，static 安全） |
| `get_keycode(action) -> int` | 主键；无绑定返回 `KEY_NONE` |
| `get_keycodes(action) -> Array[int]` | 该动作当前所有键（`InputMap` 事件里的 `physical_keycode`，否则 `keycode`） |
| `set_keycode(action, keycode, save := true) -> bool` | 重绑为单个键；非法动作或不可绑定键返回 `false` 并忽略；冲突自动互换；`save` 写盘；发 `bindings_changed` |
| `find_conflict(action, keycode) -> String` | 返回已占用该键的其它动作名；无冲突返回 `""` |
| `reset_action(action, save := true)` | 恢复单个动作的默认键（`end_turn` 恢复两个键） |
| `reset_all(save := true)` | 全部恢复默认 |
| `key_text(action) -> String` | `OS.get_keycode_string(get_keycode(action))`（如 `Space` / `Enter` / `F3` / `1`）；无绑定返回 `"—"` |
| `is_rebindable(keycode) -> bool` | 拒绝 `KEY_NONE` 与单修饰键（Shift / Ctrl / Alt / Meta）及负数 |
| `reload()` | 重置为默认后重新读取 `[keys]`（缺失/非法值保留默认）；发 `bindings_changed`；测试用 |

`Keybinds._ready()`：确保 10 个 InputMap 动作存在并加默认键，再应用 `[keys]` 里用户改过的键。

## 文件结构：`user://settings.cfg`

```ini
[i18n]
language="zh_CN"

[settings]
fullscreen=false
resolution="1152x648"
vsync=true
fps_limit=0
always_on_top=false
show_fps=false
show_beta_banner=true
show_key_hints=true
battle_animations=true
ai_speed=0.45
ai_debug_log=false
relay_url="ws://127.0.0.1:24566"
last_host_ip="127.0.0.1"
debug_button=true

[keys]
select_card_1=49
select_card_2=50
select_card_3=51
select_card_4=52
select_card_5=53
next_phase=32
end_turn=4194309
cancel=4194305
toggle_fullscreen=4194342
debug_menu_toggle=4194334
```

三个功能各只改自己那节（`I18n` 改 `[i18n]`，`Settings` 改 `[settings]`，`Keybinds` 改 `[keys]`），写盘前先 `ConfigFile.load`，互相不会覆盖。

## 调试按钮：`--debug-menu` 与「显示调试按钮」优先级

`DebugMenu._should_enable()` 顺序（高 → 低）：

1. `--no-debug-menu`（`OS.get_cmdline_user_args()` 或 `OS.get_cmdline_args()`）→ 强制关闭（优先级最高）。
2. `--debug-menu` → 强制开启。
3. `Settings.get_value("debug_button") == false` → 关闭（找不到 `Settings` 节点时按 `true` 容错）。
4. `OS.is_debug_build() or DEBUG_IN_RELEASE`。

即命令行参数永远覆盖设置项；`debug_button` 只在本来会启用（debug 构建或 `DEBUG_IN_RELEASE=true`）时起到「关掉」的作用。修改 `debug_button` 需要重启游戏生效（`DebugMenu` 在 `_ready()` 时确定是否启用并构建 UI）。

## 已知限制

- 修改显示类设置后通过 `Settings.apply_display()` 应用（面板会自动调用；外部代码改值后请自行调用）。`headless` 下 `apply_display()` 不做任何事。
- 语言切换即时刷新设置面板与主菜单；战斗（Board / HandManager）、结算、复盘、`BetaBanner`、`DebugMenu` 仍是在进入场景 / 创建节点时读语言，下次进入才生效。
- `show_key_hints` / `battle_animations` / `ai_speed` / `ai_debug_log` 只在下次进入战斗 / 下一局 AI 对战读取；`debug_button` 重启生效。
- 键位改动后，`HandManager` 的按钮文案与底部提示在下次进入战斗时更新（当前战斗场景不会热刷新文案，但 `InputMap` 判定已即时生效）。`end_turn` 被重绑或互换后只保留单个键（小键盘 Enter 需要「重置」恢复）。
- 键位捕捉只接受单个可绑定键：Shift / Ctrl / Alt / Meta 等修饰键本身不会成为绑定键（组合键按最后一个非修饰键记录，例如 Alt+F4 会记录 F4；系统层面的 Alt+F4 仍可能直接关窗）；捕捉以 `physical_keycode` 为准（非 QWERTY 布局也按物理键位绑）。
- 「检查更新」走 GitHub Releases（`docs/update-check.md`）：API 不可用时退到发布页 302 探测（只有 tag，没有更新说明）。
- `main_menu.gd` 保留 `DEFAULT_RELAY_URL` 常量，但输入框初值现在来自 `Settings.get_value("relay_url")`。
