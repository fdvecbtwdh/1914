# 调试菜单（Debug Menu）

开发期内置的调试工具：右上角「调试」按钮 + 面板（状态 / 对局 / 日志 / 系统） + 命令输入。

代码：

| 文件 | 说明 |
|---|---|
| `scripts/debug/debug_menu.gd` | autoload `DebugMenu`（`CanvasLayer`，`layer = 100`）：按钮、面板、命令输入、面板内快捷操作 |
| `scripts/debug/debug_ops.gd` | `DebugOps`（全 static）：改局面的纯逻辑 + 命令解析 `run_command(tm, line)`，可 headless 测试 |
| `scripts/debug/debug_log.gd` | `DebugLog`（`Logger`）：环形缓冲捕获引擎全部 print / 错误 / 警告 |
| `tests/test_debug_menu_check.gd` | 回归测试（断言数见测试输出的 `Checks:`），已接入 CI |
| `scripts/core/turn_manager.gd` | 新增 `debug_apply_state()`（只 `state_changed`/`phase_changed`/`game_over`，**不发 `action_applied`**） |
| `scripts/ui/board.gd` | 新增 `reveal_all` + `debug_set_reveal_all()`（迷雾全开，不改 `review_mode`） |
| `scripts/ai/ai_controller.gd` | 新增 `debug_set_paused()` / `is_paused()` / `debug_set_difficulty()` |

## 开启 / 关闭

| 场景 | 行为 |
|---|---|
| 编辑器运行、`--headless`、CI | 默认**开启**（`OS.is_debug_build()`） |
| release 导出（Windows exe / Android apk） | 默认**关闭**（不建 UI、不挂 Logger，零副作用） |
| 启动参数 `--debug-menu` | 强制开启 |
| 启动参数 `--no-debug-menu` | 强制关闭（两个参数同时给时关闭优先） |

在 beta release 里临时打开：把 `scripts/debug/debug_menu.gd` 顶部 `DEBUG_IN_RELEASE` 改成 `true` 重新导出即可。

```bash
# 给已导出的 release 打开调试菜单
1914.exe -- --debug-menu
```

## 按钮与面板

- 右上角常驻「调试」按钮（`CanvasLayer`，任何场景 / 任何界面之上，含结算菜单）。位置在 HandManager 右上角
  按钮组（下一阶段 / 结束回合 / 取消部署）下方（y = 118），避免盖住那三个按钮的点击区域。
- 点按钮或按 **F3**（默认键；InputMap 动作 `debug_menu_toggle`，可在「设置 → 键位」里改）展开/收起面板；面板宽 430px，贴右侧，不挡屏幕中央操作。
- 面板底部是命令输入框（回车执行，`↑`/`↓` 翻历史，最多 50 条）。

### 状态

每 0.5 秒自动刷新（仅面板打开时）：FPS、帧时间、内存（当前/峰值）、对象/节点/孤儿节点数、Godot 版本、OS、debug/release、显卡、视口尺寸、当前场景；对局（模式、AI、turn/phase/行动方/winner/指纹、双方 G/K/Z/手牌/牌库/弃牌数、单位数、front_control）；网络状态；AI 状态；日志条数与错误数。
提供「刷新」「复制状态」「复制状态 JSON」按钮（headless 下剪贴板不可用会提示）。

### 对局（全部按钮等价于一条命令）

- 资源：P1/P2 各 `+10 G/K/Z`、「双方资源 999」、「资源清零」
- 回合：跳过阶段、强制结束回合、回合 +1、切换行动方、阶段 → purchase / deploy / action
- 单位：治疗全部、击杀敌方、清空棋盘、全体 +2/+2
- 卡牌：给当前玩家随机卡、输入 `card_id` 后「给卡」
- 胜负：P1 胜 / P2 胜 / 取消胜负
- 迷雾：「迷雾全开」开关
- AI：暂停 / 继续、速度 0 / 0.05 / 0.2 / 0.5、AI 日志开/关、难度 easy / normal / hard

### 日志

用 Godot 4.7 的 `Logger`（`OS.add_logger`）捕获**全部**引擎输出（`print` / `printerr` / 引擎错误 / 警告），环形缓冲 500 条。
选项：自动滚动、仅错误；按钮：清空、复制全部、导出到 `user://debug_logs/debug_YYYYMMDD_HHMMSS.log`（成功后状态栏显示完整路径）。
调试菜单自己执行的命令/操作以 `[DBG][cmd]` / `[DBG][ui]` 蓝色行记入同一日志。

### 系统

时间缩放 0.25x / 0.5x / 1x / 2x / 4x（显示当前值）、Beta 横幅显示/隐藏、场景跳转（主菜单 / 战斗 / 卡组编辑）、重新加载当前场景、截图存 `user://screenshots/shot_<毫秒>.png`、复制日志、打开用户数据目录（桌面端）、退出游戏。

## 命令表

`run_command(tm, line)` 同一套规则：大小写不敏感、空格分隔、`#` 开头为注释；`[p1|p2|all]` 默认当前行动方。

```
状态/查询
  help                         显示本帮助
  state [json]                 打印局面摘要 / 完整 JSON
  board                        文本棋盘（5x5，含陆/空两层）
  units                        单位列表（行列、归属、卡 id、攻/防、状态）
  fp                           状态指纹（与联网同步同一算法）

资源（默认当前行动方）
  res <G|K|Z> <n> [p1|p2|all]      设置资源数值
  addres <G|K|Z> <n> [p1|p2|all]   增加资源（可负，最低 0）
  rich [p1|p2|all]                 资源设为 999（G/K/Z）
  poor [p1|p2|all]                 资源清零

回合/阶段/行动方
  turn <n>                     设置回合数（>= 1）
  phase <purchase|deploy|action>   设置阶段（draw 是回合切换的瞬态阶段，不能手动设）
  player <1|2>                 切换行动方
  skip                         跳过当前阶段（action 阶段等同结束回合）
  endturn                      强制结束回合（走 GameLogic.end_turn + start_turn）
  win <1|2>                    判定 P1/P2 获胜（触发 game_over 结算）
  nowin                        取消胜负判定（winner = -1）

单位（默认当前行动方）
  spawn <card_id> [row col] [p1|p2]   生成单位；省略行列自动找该层空位
  kill <row> <col> [ground|air]       移除指定格单位（默认 ground）
  killall [p1|p2|all]                 击杀指定范围全部单位（默认当前行动方）
  clearboard                          清空棋盘（双方、两层）
  heal [p1|p2|all]                    回满防御并清除压制/已行动/已攻击/移动计数
  buff <atk> <def> [p1|p2|all]        全体攻防增减（防御下限 1）

卡牌
  give <card_id> [p1|p2] [deck]   给玩家一张卡（默认当前行动方手牌；加 deck 进牌库）

场景/渲染/系统
  reveal <on|off>              迷雾全开/关闭（不改 review_mode）
  ai pause|resume              暂停/继续 AI 行动
  ai log <on|off>              AI 调试日志开关
  ai speed <秒>                AI 行动间隔（如 0 / 0.05 / 0.2 / 0.5）
  ai diff <easy|normal|hard>   AI 难度
  timescale <x>                时间缩放（如 0.25 / 0.5 / 1 / 2 / 4）
  banner <on|off>              Beta 横幅显示/隐藏
  scene <menu|battle|deck>     场景跳转（主菜单/战斗/卡组编辑）
  reload                       重新加载当前场景（在战斗中 = 重开一局）
  shot                         截图存 user://screenshots/shot_<ms>.png（headless 不可用）
  logs [clear|errors]          查看最近日志 / 清空 / 只看错误
  copy <state|log>             复制状态 JSON 或日志到剪贴板（headless 不可用）
  update                       立即检查更新（GitHub Releases，见 docs/update-check.md）
  quit                         退出游戏
```

示例：

```
addres G 200          # 当前玩家 +200 经济
spawn tank_01 3 2 p1  # 在 (3,2) 给 P1 放一辆坦克
give infantry_01 p2   # 给 P2 一张步兵
phase action          # 直接进入行动阶段
win 1                 # 判定 P1 获胜（走正常 game_over → 结算菜单）
```

## 安全边界

- 调试改动**不走** `TurnManager.submit_action()` 校验链，也不发 `action_applied`
  （该信号会触发录像快照、联网转发指令与状态指纹核对，发出去会让对端收到非法指令或导致状态分叉）。
  所以**联网对局里用调试菜单改局面会让两端状态不一致**，仅用于本地/AI 对局或单端排查。
- `win` / `endturn` / `skip` 触发 `game_over` 后，走的是正常结算流程：**会弹结算菜单并把这份（被调试改过的）
  对局上传到录像服务器**。`game_over` 只有在「未结束 → 已结束」跃迁时才发一次；对局已结束再 `win`/`skip`/`endturn`
  会被拒绝（提示先 `nowin`），避免重复弹结算菜单、重复上传空录像。
- 只读命令 `state` / `board` / `units` / `copy state` 会输出**双方完整手牌与全部单位（含敌方潜行单位）**，
  联网对局里等于透视对手信息；`--debug-menu` 在 release 导出上也能通过命令行开启（终端用户可用来作弊）。
  正式对外发布时不要附带调试说明，并注意这只是开发/排查工具。
- `spawn` 只初始化单位数值与词条，不触发 `on_deploy` / `on_friendly_deploy` 触发效果（与正常 `deploy_unit` 不同）。
- 非法参数、越界坐标、未知命令都返回错误文案，不抛异常、不崩溃；无对局时给「当前不在对局中」提示。

## 已知限制

- `shot`（截图）与 `copy`（剪贴板）在 `--headless` 下不可用，会给出提示而不是静默失败。
- 面板宽度固定 430px，高度随视口收缩（`PANEL_TOP` 起到底部留 8px）；极小窗口下内容会滚动。
- `scene` / `reload` 会退出当前场景并重开；若当前在联网对局会先 `NetworkManager.leave()`。
  战斗场景的 `scene battle` / `reload` 走 `GameManager.start_local_game()` / `start_ai_game()`，
  所以会**重开一局**而不是恢复当前局面。只要 `GameManager.ai_player_idx >= 0`（上一局是 AI 对局、且还没开过本地局）
  就会沿用 AI 模式与难度；想强制本地局，先在主菜单点一次「本地对战」进入再回来，或重开游戏。
- `AIDirector` 的 `debug_set_paused(true)` 之后切场景会随旧场景释放，不影响新对局。
