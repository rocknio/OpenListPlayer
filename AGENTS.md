# AGENTS.md — OpenListPlayer（云序）

面向 coding agent 的项目须知。上手前先读 `README.md`（项目简介 / 架构 / 功能）；架构审查与 UI 改版方案归档在 `docs/` 下（`docs/iterative-review-2026-11-25.md`、`docs/ui-optimization-plan.md`、`docs/ui-prototype.html`）。

## 项目是什么

- **云序（YUNXU）**：Flutter 手机端（Android / iOS）音视频播放器，是 [openlist](https://github.com/OpenListTeam/OpenList) 的前端。App 只通过 openlist REST API（`/ping`、`/api/fs/list`、`/api/fs/get`）列目录、取直链与拉取文本（同目录 `.lrc` 歌词），交给 media_kit（mpv）解码；**不直接对接天翼云盘**。访问家里的 OpenList 走**内嵌 OpenP2P 节点**（内网穿透，仅 Android；做法移植自用户自己的 EmbyPlayer 项目），启动自动建连、退出自动断开。
- v1 范围：单站点、guest 免认证。`SiteConfig.token` 只是预留扩展位，登录鉴权并未实现。
- **命名分离**：「云序」只用于显示层（AppBar、通知渠道、Android `label`、iOS `CFBundleDisplayName`）。技术标识符保持不动——pubspec 包名 `openlistplayer`（Dart 导入 `package:openlistplayer/...`）与 applicationId `com.songyaning.openlistplayer`、iOS `CFBundleName`；改了会破坏导入 / 编译 / 签名。

## 目录与分层

```
lib/
├── main.dart        启动顺序（bootSequence 硬约束，时序用例锁死）：锁竖屏 → prefs/db/ProviderContainer → runApp（根部 `SetupGate`：未配置站点时先盖「初始配置向导」，完成 / 跳过后才走下面的时序，见 `ui/setup_wizard.dart`；已有配置则直接走）→ BootGate 动画启动页 → 首帧 → **MediaKit.ensureInitialized()（必须先于隧道发车——发车会经 NodeManagerNotifier 构造 PlaybackController/mpv Player，反了会抛错污染 provider，v1.5.0-beta.2 曾因此 1 秒降级进主界面）** → 并行（OpenP2P 隧道发车 + AudioService.init → restoreSession + ≥500ms 品牌动画）→ BootTunnelGate 等待隧道连通（≤40s 超时兜底，连通后 1.2s 绿色确认）→ 320ms 淡入 App；任何失败都降级进入
├── app.dart         MaterialApp（浅色/深色/跟随系统三态主题）+ 底部 4 tab 外壳（IndexedStack 常驻）+ 生命周期钩子（驱动 OpenP2P 节点启停与隧道探测）
├── providers.dart   全部 Riverpod provider（集中在这一个文件）
├── core/            纯 Dart 领域逻辑，无 Flutter 依赖 → 单测对象（models/media_types/natural_sort/openlist_client/playlist_resume/queue_builder/subtitle_match/lrc_parser/openp2p_settings/setup_wizard/app_info/gesture_feedback）
│   └── connection/  OpenP2P 连接层（移植自 EmbyPlayer）：openp2p_log_parser（日志→状态）、log_tailer（日志增量跟踪）、node_manager（节点生命周期，唯一 import 插件包的 core 例外）、tunnel_link（隧道端到端探测）、tunnel_stage（连接阶段推导，纯函数 + 可注入时钟）
├── data/            drift 数据库（app_database.dart + 生成的 .g.dart，schemaVersion = 4）、SharedPreferences 设置（settings_service.dart）、通知权限桥（system_permissions.dart）
├── player/          PlayerBackend（media_kit 引擎抽象，便于单测注入假驱动）、PlaybackController（ChangeNotifier，播放内核）、PlayerAudioHandler（audio_service）
├── ui/              按页面分目录（home/browser/player/playlist/settings）；app_theme / boot_splash / setup_wizard / icons / tunnel_stage_bar / tunnel_reconnect_dialog / widgets / mini_player_bar / tab_index 在根
└── packages/openp2p_android/  本地插件包（仅 Android）：内嵌官方 gomobile AAR（cn.openp2p:openp2p:3.25.11，4 ABI），`:openp2p` 独立进程前台 Service 跑节点；README 记录了真机实测限制
```

- 依赖只能向下：`ui → player → data → core`（UI 也会直接读 data / core）；`core/` 不 import 任何上层。
- 新增纯逻辑（排序、匹配、解析、规则）放 `core/`，并在 `test/` 对应测试文件补单测。
- `design_output/` 是「声环留声 · 实心芯」logo（主标 / 紧凑标 / 单色标 / 字标）与音视频占位图的 SVG 源文件和出图脚本，不是 App 代码；`render_png.py` 出图，应用图标由 `design_output/logo/deploy_icons.py` 覆盖写入 android / ios 图标资源。
- `docs/` 存放审查与设计文档（`code-review-2026-11-24.md`、`fix-plan-2026-11-24.md`、`iterative-review-2026-11-25.md`、`ui-optimization-plan.md`、`ui-prototype.html`）。

## 命令

```bash
flutter pub get
flutter analyze --no-pub                                   # 基线见文末「验证基线」，无 error/warning
flutter test                                               # 测试文件与用例数见文末「验证基线」（纯逻辑 / LRC / OpenListClient / drift 迁移 / PlaybackController / 启动时序 / 初始配置向导 / 组件回归 / OpenP2P 连接层）
cd packages/openp2p_android && flutter test                # 插件包自带测试（node_config / method channel）
dart run build_runner build --delete-conflicting-outputs   # 改 app_database.dart 后必跑
flutter run
flutter build apk --release --target-platform android-arm64   # → build/app/outputs/flutter-apk/app-release.apk
flutter test integration_test/app_test.dart                # 需设备 + 本机 localhost:5244 的 OpenList（含测试用目录数据）
```

> 代理环境提醒：若本机终端设置了 `http_proxy` / `https_proxy` 且未将 `127.0.0.1,localhost` 加入 `NO_PROXY`，`flutter test` 与 `flutter run` 连接本地 Dart VM Service WebSocket 会报 `WebSocketException: Invalid WebSocket upgrade request`。运行前请设置 `NO_PROXY=127.0.0.1,localhost` 或 `env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY -u all_proxy -u ALL_PROXY`。

## 架构要点

- **DI**：Riverpod 3（手写 `Notifier`，无代码生成）。`settingsServiceProvider` / `dbProvider` / `sharedPreferencesProvider` 默认 `throw UnimplementedError()`，只在 `main.dart` 用 `overrides` 注入。设置变更（如 `setDefaultPlayMode`、`setBufferProfile`、`setGlobalSpeed`、`setSite`）由 `AppSettingsNotifier` 实时同步通知 `PlaybackController`。
- **`PlaybackController` 是 App 级单例**，不随设置或站点变化重建；它通过回调 getter（`() => ref.read(apiProvider)`）读最新依赖，所以站点地址变了只需让 `apiProvider` 重建。不要另建实例——每个实例都会创建自己的 mpv `Player`。底层通过 `PlayerBackend` 抽象隔离 `MediaKitBackend`，单元测试直接注入 `FakePlayerBackend`。
- **并发时序守卫**：`PlaybackController` 使用递增 `_openSerial` / `_loadedSerial` 防止异步乱序——`replaceQueue` / `jumpTo` / `next` / `previous` / `skipAfterError` / `resumeSession` 入口同步递增 `_openSerial` 并快照旧曲目进度，消除快速切歌或切歌后立即 `stop()` 导致的旧流污染与幽灵复播；轨道切换、外挂字幕加载与 `.lrc` 歌词拉取同样受 `_openSerial` 守卫。
- **UI 读播放状态必须包 `ListenableBuilder(listenable: playback, ...)`**：`ref.watch(playbackProvider)` 只拿到实例，`notifyListeners()` 不会触发 Riverpod 重建。
- **队列语义**：点网盘文件 = 同目录全部音视频整体替换队列，并从所点项开播（`playFromDirectory`）；播单播放 = 整张播单复制为队列（`playQueue(..., playlistId:)`），点击只决定起点，不截断队列。音视频混合队列跨类型切歌时，`AudioPage` 与 `PlayerScreen` 自动 `pushReplacement` 互切。**队列可编辑**：三处队列列表（音频页队列抽屉、视频页选集、「当前队列」页）每行都有「从队列移除」，走 `PlaybackController.removeFromQueue`——移除非当前项只改队列不动播放；移除当前项时接着播相邻的一项（队列空了就停止并清掉会话）；idle 态只改队列不开播。移除后的当前位置由 `core/queue_builder.dart` 的 `removeQueueItem`（纯函数，有单测）算。
- **进度规则**（`ProgressRules` 纯函数）：时长 <10s 不记录；进度 ≥95% 视为看完，全局进度删行（下次从头播；播单进度见下）；每 5 秒落盘，暂停、切歌、退后台时立即记录，拖动进度条立即保存会话位置。`idle` / `error` / `opening` 态下的 `seek` 同步更新待恢复 / 重试断点。
- **弱网与重连**：buffering 无限等待，绝不自动跳曲；失败自动重试最多 2 次（间隔 800ms），一律从最近位置重取直链重连，**绝不回片头**；若底层流发出 `playing=true` 自行恢复，立即取消挂起的 `_retryTimer`。自动重试与用户点「重试」期间 `isReconnecting` 为真、状态回到 `buffering`（不停在 `error`）：三处播放界面据此显示「重连中」而不是「播放失败」，流真正打开成功或最终失败才清除（术语见 `GLOSSARY.md`「重连中」）。
- **轨道记忆与外挂字幕**：内置音轨 / 字幕轨使用 `title||language||id` 复合键（`trackPrefKey`）记忆偏好，消除同语言无标题轨道碰撞并兼容旧单键；外挂字幕通过 `runSubAddWithHeaderGuard` 隔离并恢复主媒体 HTTP 请求头、逐条独立容错，手动加载对已挂载同名外挂字幕直接复用；字幕延迟限幅在 ±60s。
- **歌词与睡眠定时**：音频开播自动匹配并拉取同目录 `.lrc` 文件（`core/lrc_parser.dart` 纯 Dart 解析 + 二分查找当前行），切歌 / 停止自动重置；睡眠定时支持倒计时（15/30/45/60m 等）与「播完本集停」（`SleepTimerMode`）；面板靠 `sleepCountdownTotal` 标出当前选中的倒计时时长（与「播完本集停」的选中态对齐）。
- **进度双写与目录透出**：全局 `playProgresses`（按 path）始终写；队列来源是播单时（`_sourcePlaylistId != null`）额外写 `playlistProgresses`（playlistId + path），并在 `_openCurrent` 里更新续播指针 `playlistStates`（每播单一行，记"上次播到哪个文件"）。`replaceQueue` 里必须先给旧队列记进度、再切换 `_sourcePlaylistId`。网盘文件页通过 `directoryProgressesStream` / `directoryHistoryPathsStream` 透出目录直属子项进度条与「已播」徽章。
- **播单续播**："播到哪一秒"查 `playlistProgresses`，"播到哪一个"查 `playlistStates`，起点由 `core/playlist_resume.dart` 的 `locatePlaylistResume`（纯函数，有单测）算出。播单进度看完不删行、置 `finished`（全局进度才是看完即删）。所有播单相关写入都走 `PlaybackController._writePlaylist` 容错——播单在播放途中被删除时外键会拒绝写入，不能让它打断播放。
- **会话与历史**：`restoreSession()` 只装载队列不开播，首页常驻英雄卡与 `MiniPlayerBar` 均可触发 `resumeSession()`；`playHistories` 裁剪保留最近 20 条（`touchHistory`），并由首页「最近播放」区块实时订阅 `historyStream` 展示且支持弹窗清空。**重复点击当前 tab 滚回顶部**：`TabIndexNotifier.set` 发现点的还是当前 tab 时不换页，只给 `scrollToTopTickProvider` +1；四个 tab 页面各自 `ref.listen` 后 `animateTo(0)`。
- **文件页多选与播单整理**（2026-12-09 交互补全）：文件页长按进入多选之外，AppBar 还有「多选」按钮（`AppIcons.multiSelect`，当前目录没有可选文件时禁用）；「选取模式」与「已选数量」是两个状态——可以先进入选取模式再勾选，已选不为空时返回 / 取消要先确认（`_confirmExitPick`，返回键由 `PopScope` 拦）。播单详情页每行有拖动把手（`ReorderableDragStartListener`）和菜单里的「移出播单」，与左滑共用同一个确认框；新建 / 重命名播单时空名称直接在对话框里报错（原来点了没反应）。加载 / 空 / 错误三态统一用 `widgets.dart` 的 `streamPlaceholder`（订阅流的页面）或 `ListStatePlaceholder`（一次性结果），错误态带「重试」；异常原文只 `debugPrint`，不直接显示给用户。
- **设置页表单约定**（2026-12-09）：改了没保存要看得出来——「保存」只在有改动时可点，标题旁挂「未保存」徽章（站点表单与 OpenP2P 卡片都是）；OpenP2P 卡片的 token / 节点名 / 端口逐字段校验（`TextFormField` + `autovalidateMode`，文案取自 `core/openp2p_settings.dart` 的 `tokenError` / `nodeNameError`，端口范围在卡片内），端口填错直接报错而不是悄悄换回默认值。**开关不静默保存**：表单有改动时打开开关会把改动一并保存并在提示里说明；表单不合法则开关打不开，改为展开表单逐字段标错（`_commit` 是开关与「保存」共用的落盘入口）。站点地址栏关闭自动更正与联想（`autocorrect: false` / `enableSuggestions: false`，否则输 URL 时空格会被自动补全成别的东西），非法地址行内提示，「测试连接」的结果在再次修改地址后作废。
- **OpenList 客户端容错**：`SiteConfig.tryNormalizeUrl` 规范协议大小写、剥离 `#fragment` 与末尾斜杠并拦截非法地址；`OpenListClient` 设 15s `sendTimeout`、拦截非 JSON 网关错误页、自动补全站内相对路径与 `//` 协议相对 URL（兼容子路径反代去重），并在 guest 刷新报 403 时静默降级为 `refresh=false`。
- **OpenP2P 内嵌节点（内网穿透）**：`packages/openp2p_android`（本地插件包）通过独立进程 `:openp2p` 的前台 Service 用 JNI 跑官方 OpenP2P 节点，节点把家里服务器的 OpenList 端口转发到本机回环 `127.0.0.1:<localPort>`（默认 15244，避开 OpenP2P App 常映射的 5244）。三层分工：
  - `NodeManager`（`core/connection/node_manager.dart`）：节点进程生命周期——启动幂等（配置序列化比对）、前台 15s 健康巡检 + 租约续期、退后台 5 分钟空闲自停（App 侧 Timer + 节点进程租约**双保险**：App 退后台约 19s 被冻结，自己的定时器到点不一定响，到期自停由节点进程计时）、退出 App 靠 `stopWithTask=true` + 租约到期自动断开；`background_start` 失败回前台重拉；播放中 keepAlive（`NodeManagerNotifier` 监听 `PlaybackController.isPlaying`，后台听歌不断隧道）。
  - `TunnelLink`（`core/connection/tunnel_link.dart`）：隧道**端到端**连通状态（`/ping` 探测为准，节点日志只作补探 hint——日志说不全，真机出现过「日志说断、实际在放」）；快慢重试（断开 60s 内 1.5s、之后 8s）、在线 20s 保活、信令断开后 1/8/25s 三点补探。节拍靠 `tick()` 驱动，测试手动推进时钟。
  - 节点状态（登录、直连/中转、RTT）从节点日志文件解析（`openp2p_log_parser` 事件溯源归并，fixture 是真实抓取的日志），`LogTailer` 增量轮询（600ms）。
  - **API 路由**：`apiProvider` 的 base = `openP2p.isActive`（开关开且 token/节点名合法）? `tunnelBase` : `site.baseUrl`。激活时所有 API 与代理直链天然经隧道，`openlist_client` / `playback_controller` 完全无感。禁用/未配置时与直连行为一致。iOS 无插件实现：`openP2pSupportedProvider`（`!kIsWeb && Platform.isAndroid`）守门，非 Android 不触碰节点、设置卡片隐藏。
  - 设置：`core/openp2p_settings.dart`（纯模型，含校验/`tunnelBase`/token 脱敏）持久化到 `openp2p.*` 键；设置页 OpenP2P 卡片开关**即时生效**、表单经「保存」落盘，保存前请求通知权限（`olp/system` 通道，Android 13+ 前台服务通知可见性）。配置映射 `openP2pNodeConfigOf` 在 node_manager.dart 里（core 唯一 import 插件包的例外）。
  - **连接过程可视化**（M7/M8 动效，术语见根目录 `GLOSSARY.md`）：**冷启动时整个连接过程在启动页内完成**——`BootTunnelGate`（`ui/boot_splash.dart`）与重初始化并行发车（节点冷启动最耗时），启动页三态（初始化声波→连接 stepper→绿色确认+延迟，连通后 1.2s 停留）后淡入 App，节点报错/对端下线/40s 超时都降级放行（之后由**重连弹窗**接管，见下一条），AppShell 挂载时的同一组调用幂等。连接阶段由 `core/connection/tunnel_stage.dart` 把节点事件（`running`/`signedIn`/`listening`）合成为四步水平 stepper（启动节点→节点登录→建立隧道→验证连通，只画真实信号不预估进度），stepper 组件在 `ui/tunnel_stage_bar.dart`（`TunnelStageBar` 启动页与重连弹窗共用，注意同一条 bar 原地切 success 依赖 didUpdateWidget）；当前阶段停滞 >30s 显示安抚小字（用一次性 Timer 置位——`TunnelStageTracker` 走真实 `DateTime.now()`，与 Widget 测试的 fake 时钟不同步）。**首页没有隧道横幅**（v1.5.2 及之前的 stepper / 绿色确认 / 红色断开卡三态横幅已移除）：在线时唯一的常驻指示是 AppBar 站点胶囊四态：在线=静态三柱微声波 + `latencyMs`（`widgets.dart` 的 `formatLatency`，≥1s 显示秒）、连接中=陶土旋转弧、断开=暖砖红、直连=taupe 中性点；胶囊本身可点进设置（44 高的点击区，读屏读作「站点名，状态，点击进入设置」）。**建立期语义**：冷启动首轮 `/ping` 在节点端口就绪前毫秒级被拒会把相位打回 offline，但 `TunnelLinkState.everOnline` 为 false 时属建立期（`isTunnelEstablishing`：从未连通过且节点无 `lastError`、对端未 `peerOffline`），胶囊仍按连接中画旋转弧，暖砖红只留给「连通过再断 / 节点报错 / 对端下线」。**回到前台同理**：退后台后节点按空闲 / 租约自停，恢复探测的首轮必失败——`TunnelLink` 把「退后台之后第一个出结果的探测」失败视作新的一轮会话（`everOnline` 清零、重计快重试），胶囊按连接中画而不是红色断开态（v1.5.1 及之前回前台重连的十几秒一直显示红卡）。顺序约束：`app.dart` 的 resumed 分支必须 `await onAppResumed()` 之后才 `setActive(true)`——`NodeManagerNotifier.onAppResumed` 里 `await manager.verifyRunning()`（只核对进程在不在、不阻塞重启）先把后台之前残留的 `running` 纠正过来，反了重连弹窗的 stepper 会先画到「验证连通」再倒回「启动节点」。节点日志是追加写、`LogTailer` 新建时从头读，所以重启后旧行会被重读、stepper 很快走到「验证连通」等 ping，这是既有行为。所有新动画走 `isReducedMotion` 降级。
  - **重连弹窗（TunnelReconnectDialog，`ui/tunnel_reconnect_dialog.dart`）——断开后的唯一处理入口**：内网穿透只要处于 offline 就盖在整个 App 上层弹窗展示四步 stepper 并挡住操作（首页没有横幅，停在哪个 tab、哪层页面都一样）：连通后自动关闭；确定连不上（节点报错 / 对端下线，与启动页同一判据）或等待 40 秒（与 `BootTunnelGate` 同一时长）转失败态，给出「重试 / 取消」。**不区分是怎么断的**：冷启动没连上（启动页超时 / 报错放行后一进 App 就弹）、使用中真断开、回到前台后的首轮探测失败，全部同一套逻辑。触发条件是 `isTunnelReconnecting`（`core/connection/tunnel_stage.dart`）：**链路相位 offline 且带断开轮次编号** `TunnelLinkState.reconnectRound`——`TunnelLink._goOffline` 在「刚从在线 / 连接中掉线」或「回到前台后的首轮探测失败」时 `_reconnectSerial++`，期间的重试失败沿用、连通即清零；所以每次掉线是一个新轮次，重连弹窗按它认「这还是不是同一次断开」。实现要点：① 用**模态路由**（`showDialog`，`barrierDismissible: false`）而不是在 `builder` 里叠层：天然挡住所有页面、底栏和返回键，连上的那一刻指针随退场动画放行。宿主 `TunnelReconnectHost` 挂在 `MaterialApp.builder` 上，靠 `App` 递进来的 `navigatorKey` 推路由（`builder` 的 context 在 Navigator 之上拿不到它）；推 / 弹都要挪到 post-frame（不能在 build 里动 Navigator），关闭时先清状态再 `pop`，免得退场动画期间重复的关闭请求把弹窗下面的页面 pop 掉。`App` 只在 `BootGate` 放行后才挂载，宿主不会破坏下面两条「首帧不订阅」约束。② 「取消」只对当前这一轮断开生效（记住编号，同一次断开不再弹；下次再断开是新的一轮）；取消后链路与节点健康巡检照常在后台自动重试，胶囊继续指示状态；手动重连入口只在设置页 OpenP2P 卡片底部（「重新连接」：停节点、立即重探并重新拉起，首页没有这个按钮——横幅时代的那个已随横幅移除），要再弹只能等下一次断开或退后台再回来。**冷启动没连上不再等两次 40 秒**：启动页 `BootTunnelGate` 超时放行时把当时的断开轮次写进 `bootTunnelTimeoutRoundProvider`（一次性），重连弹窗按同一轮次打开时直接是失败态（`openAsFailed`），马上能点「重试 / 取消」。③ 失败判定只认相对**上一次看到的节点状态**新出现的报错 / 下线：点「重试」时上一次的错误还挂在状态上，得给重启留时间，错误清掉又出现才算新的失败。节点报错比的是 `NodeState.errorSeq`（`_startLocked` 每次启动失败 +1）而不是错误文本——重试后报出一模一样的错也是新的失败，按文本比会白等满 40 秒；只有手写构造、不带序号的状态才退回比文本。④ 等待计时在 `paused` 时撤掉（App 被冻结期间挂着的定时器回前台那一刻会立刻到点、误报超时），`resumed` 重新计时。⑤ 连接中返回键无效，失败态返回键等同取消（`PopScope(canPop: false)` + `onPopInvokedWithResult`）。⑥ 弹窗开着时又断了一轮（退后台再回来）= 新轮次：回到连接态、重新计时。⑦ 连接中内容是 `TunnelStageProgress`（`ui/tunnel_stage_bar.dart`：标题 + 说明 + `TunnelStageBar` + 30 秒停滞安抚，阶段计时随组件生命周期）。⑧ 组件测试的三个坑（见 `test/tunnel_reconnect_dialog_test.dart`）：模拟系统返回键 / 生命周期消息走 `tester.binding.defaultBinaryMessenger.handlePlatformMessage`（`flutter/navigation` 是 `JSONMethodCodec` 的 `MethodCall('popRoute')`，`flutter/lifecycle` 是 `StringCodec` 的裸状态名），**别用 `channelBuffers.push`**——它要等真实事件循环才分发，在 `testWidgets` 里 `await` 它的回调会一直挂到用例超时（默认 10 分钟）；`TunnelLinkNotifier` 的 `now` 是真实时钟，推假时间不会触发链路的重试 / 保活节拍，要改链路状态就调 `refreshNow()`；模态路由的弹出 / 退场要「post-frame + 动画 tick + 导航器移除」若干帧，断言前用有上限的循环推帧。⑨ 弹窗内容必须按内容收缩：`Dialog` 内部是 `Align` + 只限最小宽度的 `ConstrainedBox`，内容拿到的是**有界的宽松约束**，`Column` 用默认 `mainAxisSize` 会撑满可用高度、宽度被带 `Expanded` 的那一行拉满（2026-12-09 真机上是一块接近全屏的大矩形、内容堆在顶上、下方大片空白）；现在两处内容 `Column` 都是 `MainAxisSize.min`，卡片 `constraints: minWidth 280 / maxWidth 320`、`insetPadding` 左右 40 与 `AlertDialog` 一致，底部留白由两种内容各自给（失败态按钮的点击区不算进视觉留白），尺寸由「弹窗按内容自适应」用例锁死。
- **视频亮度 / 音量手势**：拖动时屏幕上显示读数（亮度 N% / 音量 N% / 静音，停手 700ms 收起），并只在有意义的边界上轻震——进出静音、第一次顶到上下限；规则是 `core/gesture_feedback.dart` 的 `dragBoundaryTick`（纯函数，有单测），贴着边界继续拖或区间内连续拖都不重复震。
- **MediaKit 就绪前不得构造 mpv Player**（v1.5.0-beta.3 的冷启动首帧缺陷，2026-12-08 修复）：`PlaybackController` 在构造函数里就创建 `Player`，而 `MediaKit.ensureInitialized()` 要到启动时序首帧之后才执行；Player 先于它创建会抛 `MediaKit.ensureInitialized must be called before using any API`，且 Riverpod 3 的错误态**不会自愈**——`playbackProvider` 一旦落进去，启动页和随后的 App 都停在错误视图。两条守则：① `BootSplash` 首帧只画品牌动画，第二帧起（post-frame 置位 `_linkWatchable`）才订阅 `tunnelLinkProvider` / `nodeManagerProvider`——它们的构建会经 `NodeManagerNotifier` 构造 `PlaybackController`；② 见下一条，初始配置向导阶段不读这几个 provider。`test/boot_splash_test.dart` 的「首帧不订阅」用例用真实 provider 接线锁死（去掉守则①首帧即红）。
- **初始配置向导**（全新安装，M10 动效，术语见 `GLOSSARY.md`）：`needsSetupWizard`（未配置站点即为真）→ 根部 `SetupGate`（`ui/setup_wizard.dart`）先盖着 step by step 配置：欢迎 → 连接站点 → 内网穿透（仅 Android，`setupSteps` 按平台给序列）→ 选择外观；完成或跳过后才挂 `BootGate` 并调用 `bootSequence`（发车相关配置在这时才读，向导 240ms 淡出，启动页同款品牌字标在下面入场），**配置好了再进启动页**。硬约束：**向导阶段不得读 `playbackProvider` / `nodeManagerProvider` / `tunnelLinkProvider` / `apiProvider`**（见上一条）——落盘走 `AppSettingsNotifier.applySetup`（只写 prefs，不像 `setSite` 那样通知播放内核），测试连接用临时 `OpenListClient`，测试不通过只提示不拦截（服务器可能要配好穿透才连得上）。站点与穿透在最后一步一次性提交，本机节点名留空则提交时自动生成（端口 / 共享带宽沿用默认，设置页可改）；外观选择即时落盘（向导、启动页、App 沿用）；跳过不写任何东西，因仍无站点下次启动会再次出现。向导子树带稳定 Key，交接时只是从 Stack 首项挪到启动页之上（否则向导被重建，淡出期间闪回欢迎页）。`SetupGate` 在 MaterialApp 之上读不到 MediaQuery，禁动效标志由向导内经 `onDone(reducedMotion:)` 传上来。规则（步骤序列、站点校验）是 `core/setup_wizard.dart` 的纯函数。
- **drift 迁移**：当前 `schemaVersion = 4`。改表 → 升 `schemaVersion` → 在 `migration.onUpgrade` 加 `if (from < N)` 分支 → 重跑 build_runner。`app_database.g.dart` 已入库，必须与 `.dart` 一起提交。（Flutter 3.50 会提示 `--delete-conflicting-outputs` 已弃用，可忽略。）两个坑：`createTable` 用的是**当前**表定义，跨版本建表后不能再对同一张表 `addColumn`；SQLite 和 drift 都默认不开外键，`ON DELETE CASCADE` 靠 `migration.beforeOpen` 里的 `PRAGMA foreign_keys = ON` 才生效。`test/app_database_test.dart` 已覆盖真实版本迁移（v1→v4、v3→v4）与外键级联。组件测试里用 drift 的 `watch()` 流时，用例结束前必须先 `pumpWidget` 卸载页面再 `pump` 一次：drift 在订阅取消时会排一个零时长 Timer，不跑掉的话 flutter_test 报"残留 Timer"失败，`db.close()` 还会一直卡住；同时在 `FakeAsync` 中与 `runAsync` 交叉写库触发 drift 流重查时需交替 `pump` 避免死锁（见 `test/widget_regression_test.dart` 注释）。

## 编码约定

- 代码注释、UI 文案、文档、commit message 一律中文；commit 用 `feat:` / `fix:` / `docs:` / `style:` 前缀 + 中文描述。
- 每个 dart 文件以一行 `/// 职责说明` 开头，随后 `library;`。
- 项目内 import 用相对路径（`import '../core/models.dart';`），外部包用 `package:`。
- **不要整仓跑 `dart format`**：仓库未按 Dart 3.14 格式化器统一过，整仓格式化会制造大量无关 diff。手工跟随所在文件的风格。
- 日志用 `debugPrint('[OLP] ...')`（mpv 日志前缀 `[mpv]`），不用 `print`。
- **不要在代码里写死版本号**：「关于」页的版本号读随包的 `pubspec.yaml`（`pubspec` 的 `assets` 里声明；`core/app_info.dart` 解析、`appVersionProvider` 加载），与安装包 `versionName` 同源，发版只改 `pubspec.yaml` 的 `version:`（v1.4.0 ~ v1.5.0 曾因写死而一直显示 1.4.0）。测试环境里组件测试（FakeAsync）内 `rootBundle` 的加载不会返回，且未完成的 Future 会留在全局 `rootBundle` 缓存里——同一测试文件后面的普通 `test` 再读同一资源会挂到超时，所以 `appVersionProvider` 用 `loadString(..., cache: false)`；组件测试里验证页面时直接 override 该 provider。
- **配色与图标唯一来源**：
  - 配色统一来自 `lib/ui/player/audio_theme.dart` 的 `AudioTone`（浅色纸感暖陶：陶土 `#B85C38` 主色、米白 `#F5F2EC` 底、墨色 `#21201D` 文字、鼠尾草绿 `#4E7A5B` 完成态…）与 `lib/ui/app_theme.dart` 的 `AppTheme.light/dark` 与 `AppPalette`（深色夜读暖曜 `#181614` / `#24211E` / `#D97752` 及 `bgOf/surfaceOf/inkOf/...` 语义取色器、视频遮罩 `scrim`）。新 UI 从 `Theme.of(context).colorScheme` 或 `AppPalette.*Of(context)` 取色，**不引入新的硬编码色值**。
  - **主色 / 完成色当文字时要换加深版 token**（2026-12-09）：`accent` / `success` 只用于大面积元素（按钮底、进度条、图标、圆点）；**当文字颜色**必须用 `AppPalette.accentTextOf(context)` / `AppPalette.successTextOf(context)`（浅色 `AudioTone.accentText` `#9A4728` / `successText` `#3F6849`，深色 `darkAccentText` `#E0886A` / `darkSuccessText` `#86BD94`，在页面底 / 卡片 / 沙色底上对比度都 ≥ 5:1）。原色当文字在米白底上只有 4.06 : 1 / 4.41 : 1，不到 WCAG AA 的 4.5。主题层已统一：`TextButton` / `OutlinedButton` 文字、底栏选中文字、输入框浮动标签走 `accentText`。
  - **字号下限 12px**（2026-12-09）：全 App 不出现小于 12 的文字；列表行标题 14、元信息 12–12.5、区块标题 15 / 16。字号优先用 `AudioTone` 的排版 token（`rowTitle` / `rowMeta` / `meta` / `caption` / `sectionTitle` / `topBarTitle` / `time` 等——只含字号 / 字重 / 行高，不带颜色），不要在新页面另起一套字号。
  - 图标与品牌微标集中于 `lib/ui/icons.dart`（`AppIcons`、`YunxuLogoMark`、`YunxuWordmark`、`PlayingWaveBars`），业务代码优先使用 `AppIcons.xxx`，避免散落原始 `Icons.*`。
  - 主题模式由 `settingsProvider.themePreference` 驱动（`AppThemePreference.light / dark / system`，默认浅色），持久化到 SharedPreferences（`ui.theme_mode`），`app.dart` 实时绑定 `themeMode`。
- 全 App 锁竖屏；只有视频页全屏时临时横屏（`player_screen.dart` 的 `_enterFullscreen` / `_exitFullscreen`），退出全屏与 `dispose` 都要恢复 `portraitUp`。
- `WakelockPlus.enable/disable` 调用必须捕获异步异常（避免无权限或测试环境抛 `PlatformException`）。
- 倍速 / 时长显示统一用 `widgets.dart` 的 `formatSpeed` / `formatDuration`；封面圆角统一用 `widgets.dart` 的 `coverRadius(size)`；音频无封面回退 `AudioPlaceholderArt`，远程缩略图必须带 `errorBuilder`。**列表底部不要给迷你播放条预留空白**（`kMiniPlayerReservedPadding` 已于 2026-12-09 删除）：迷你条在外壳 `Scaffold.bottomNavigationBar` 区域里，本来就不遮挡列表，84px 预留只是在列表末尾多出一段空白；各列表按自己的节奏给底部内边距即可。
- **触控目标不小于 44×44**：图标按钮 / 胶囊 / 面包屑 / 面板里的步进与预设按钮都按这个下限做；**不要给按钮套 `VisualDensity.compact`**——Material 3 的紧凑密度会把按钮的点击区从 48 缩到 40（2026-12-09 已把各处的紧凑密度全部去掉，主题里也没有全局设置）。纯展示的彩色圆点要可点时，把点击区包成 44 高的 `Semantics(button)`，不要让用户去点那个小点。
- 关闭 Impeller 约束下，UI 动效避免大面积 `BackdropFilter` 高斯模糊，坚持 `Transform` / `Opacity` / 轻量 `CustomPainter`。

## 平台与构建陷阱

以下配置都是真机实测后的规避方案，代码注释里带日期和原因，改动前先读注释。

- **Android 视频输出**固定 `vo=mediacodec_embed` + `hwdec=mediacodec`，音频 `ao=audiotrack`（`MediaKitBackend._videoConfig` / `applyBufferProfile`，见 `lib/player/player_backend.dart`）：部分 Android 16 / Mali 机型上 `vo=gpu` 不出帧、`ao=opensles` SIGSEGV。**iOS 不能用 `mediacodec_embed`**（不存在，会永远黑屏 + 缓冲中），保持 media_kit 默认。
- **Impeller 已关闭**：`AndroidManifest.xml` 里 `EnableImpeller=false`（HyperOS/mt6878 上 Impeller 遇到 media_kit 视频纹理后 raster 线程停摆）。
- **依赖钉死，不要升级**：`dependency_overrides: path_provider_android: 2.2.12`（纯 JNI 版在部分 Android 16/MIUI 上 `findClass` 失败导致黑屏）；`media_kit_video` 保持 2.x（1.2.5 在 Flutter 3.38+ 上永远黑屏）。
- `android/build.gradle.kts` 把所有子模块统一到 Java 17 / compileSdk 36，用于兼容 media_kit 系老插件与 Gradle 9 的校验。**其中 `openp2pLocal` 本地 Maven 仓库声明不能删**：app 层解析 `packages/openp2p_android` 的 AAR 传递依赖只查这一层，删掉后 Gradle 报 `cn.openp2p:openp2p` 找不到。**`android/settings.gradle.kts` 的 `dependencyResolutionManagement` 里还声明了同一个仓库，也不能删**：Windows 机器的 `~/.gradle/init.gradle` 把仓库模式设成 `PREFER_SETTINGS`，各 project 自己声明的仓库会被整体忽略，没有这一条 `:openp2p_android` 解析 AAR 时只剩远程镜像可查、构建直接失败（2026-12-08 实测）；默认的 `PREFER_PROJECT` 模式下 project 仓库优先，这条不参与解析。
- **OpenP2P 节点平台限制**（详见 `packages/openp2p_android/README.md`，真机实测）：官方 AAR 的 .so 是 4KB 页对齐，**不兼容 16KB 页设备**；节点必须独占 `:openp2p` 进程（`Openp2p.stop()` 就是 `os.Exit(0)`）；`runAsModule` 阻塞最坏超 1 分钟、会把 token 明文写进私有目录 `config.json`；无状态编程接口，状态只能解析日志文件；启动到端口就绪实测约 16–17 秒（TunnelLink 的快重试窗口按此设计）。
- **刘海屏横屏全屏**（2026-12-09，**尚未真机验证**）：`android/app/src/main/res/values-v27/styles.xml` 与 `values-night-v27/styles.xml` 给 `NormalTheme` 加了 `android:windowLayoutInDisplayCutoutMode = shortEdges`——`shortEdges` 只让内容延伸到屏幕**短边**上的刘海：竖屏时刘海在长边（顶部），完全不受影响；视频横屏全屏（沉浸式）时刘海落到短边上，画面才铺进去，不在刘海一侧留黑边（全屏控制层的内边距读 `MediaQuery.padding`，自动避开）。Android 资源的 style 不能跨 values 合并，所以这两份把整个 `NormalTheme` 写全了：改 `values/styles.xml` / `values-night/styles.xml` 的 `NormalTheme` 时要一起改。在小米 24090RA29C 上横屏放视频确认过之前，别把它当定论。
- Release 包目前用 **debug 签名**（`android/app/build.gradle.kts`），没有正式 keystore。
- iOS 模拟器上 mpv 无法初始化音频设备：检测到模拟器（MethodChannel `olp/device` 的 `isSimulator`，实现于 `AppDelegate.swift`）后设 `ao=null` 无声播放；真机正常。
- 集成测试播放后 position 流持续刷帧，**不能用 `pumpAndSettle`**，只能定时 `pump`。
- **启动视觉链路三段同底色**：Android 原生闪屏（`drawable/launch_background.xml` + `values-night/colors.xml` 的 `launch_bg`，API 31+ 用 `values-v31` 的 `windowSplashScreenBackground`）→ Flutter 动画启动页（`ui/boot_splash.dart` 的 `BootSplash`）→ App 主题 bg，三者同源色值（浅 `#F5F2EC` / 深 `#181614`），改任何一处需三处同步；iOS 是 `Assets.xcassets/LaunchBackground.colorset`（深浅双态）+ `LaunchScreen.storyboard` 引用命名色。全新安装时原生闪屏之后是初始配置向导的欢迎页（与启动页共用 `YunxuLogoMark` + `YunxuWordmark` 字标组、同底色），交接时向导与启动页同底色淡出，全程无闪色。启动页至少展示 500ms 且重初始化失败也降级进入 App，别让冷启动卡死在闪屏。

## 开发机环境参考

- **Windows / Git Bash 机器**：Flutter 3.50.1 stable（Dart 3.14.0，`C:\flutter-sdk\flutter`），Android SDK `C:\Android\Sdk`，JDK 17 在 `C:\Android\jdk-17`（构建前需 `export JAVA_HOME=C:/Android/jdk-17`）；`~/.gradle/init.gradle` 配置阿里云镜像并把仓库模式设成 `PREFER_SETTINGS`（project 级仓库被整体忽略，见「平台与构建陷阱」里 `openp2pLocal` 的说明）；Git / `gh` 代理 `http://127.0.0.1:10800`。**这台机器与 macOS 机器各自用本机的 debug keystore 签包，两边出的包签名不同、互相不能覆盖安装**（`INSTALL_FAILED_UPDATE_INCOMPATIBLE`），换机器出的包要装到同一台手机上得先卸载旧包（会清掉 App 数据）。
- **macOS 机器**：JDK 17（`JAVA_HOME=/Users/rocknio/development/jdk-17.jdk/Contents/Home`）；代理 `http://127.0.0.1:1080`（跑 `flutter run` / `flutter test` 需对 `127.0.0.1,localhost` 绕过代理）。
- **常用真机**：小米 24090RA29C（Android 16 / API 36），ADB 序列号 `9PH67DKVXKJRFEMN`。

## 验证基线

- `flutter analyze --no-pub`：33 条 info，0 error / 0 warning——均为既有项：`package:flutter/material.dart` 弃用提示 29 条（每个 import 该库的文件一条，含 `test/` 与 `integration_test/`）、`onReorder` 弃用 1 条、`prefer_initializing_formals` 3 条。lint 规则是 `flutter_lints` 默认集，无自定义。不要顺手修它们，只需保证不新增 error / warning（新文件 import `material.dart` 会多一条同类 info）。
- `flutter test`：20 个测试文件共 256 项用例（2026-12-09 加入重连弹窗并移除首页隧道横幅、同日落实 UI/UX 审查的 P1 / P2 修改后；`widget_regression_test.dart` 在下面两台机器上跑不了，能跑的 18 个文件共 247 项）：
  - `test/core_logic_test.dart`（49）：自然排序、媒体扩展名、字幕匹配、进度规则、队列构建与队列移除（`removeQueueItem`）、拖动调节的边界触感（`dragBoundaryTick`）、播单续播定位、`SiteConfig.tryNormalizeUrl`、关于页版本号解析
  - `test/openp2p_log_parser_test.dart`（27，移植自 EmbyPlayer）：真实抓取的 OpenP2P 日志逐行解析与状态归并（含直连/中转/重连/断信号场景）
  - `test/playback_controller_test.dart`（19）：并发切歌与重试时序、手动重试进入「重连中」、队列移除（非当前项 / 当前项 / 最后一项 / idle 态）、复合键轨道记忆、外挂字幕透传与容错、睡眠定时（含选中时长）、同目录 `.lrc` 歌词加载
  - `test/openlist_client_test.dart`（10）：`Go http.Header` 格式化、`/d` 代理编码、403 静默降级、非 JSON 拦截、相对/协议相对 URL 解析
  - `test/widget_regression_test.dart`（9）：首页英雄卡、网盘多选与 `PopScope`、播单弹窗、音频进度拖动等回归用例
  - `test/tunnel_link_test.dart`（14）：隧道链路手动时钟驱动——选路、快慢重试、保活、hint 补探、前后台、`everOnline` 建立期语义（冷启动先拒后通 / 连通过再断 / 回前台首轮失败另起会话）、`reconnectRound` 断开轮次编号（每次掉线换新轮次、同轮重试不变、连通清零）
  - `test/node_manager_test.dart`（10，移植自 EmbyPlayer 并适配）：节点启停幂等、后台空闲自停与租约、日志驱动状态、健康巡检、回前台核对进程（`verifyRunning`）、配置映射
  - `test/openp2p_settings_test.dart`（10）：OpenP2P 设置校验/tunnelBase/脱敏与 SharedPreferences 往返、节点名留空合法性（`allowEmptyNodeName`）、单字段校验（`tokenError` / `nodeNameError`）
  - `test/app_database_test.dart`（8）：真实 v1→v4 / v3→v4 迁移、播单事务/级联、历史裁剪、会话脏数据过滤、目录级进度/历史查询
  - `test/lrc_parser_test.dart`（6）：LRC 时间戳/多标签/offset 解析、二分查找与 `.lrc` 文件匹配
  - `test/error_messages_test.dart`（6）：网络错误归因（隧道端口/局域网）与回环识别
  - `test/connection_ui_test.dart`（11）：AppBar 状态胶囊四态（首页不再有隧道横幅：建立中 / 真断开 / 冷建立期 / 挂载即在线 / 连通后都不出横幅，断开重连交给重连弹窗）、未启用时退化为中性站点名、回前台重连时胶囊按连接中显示而非断开态（真实 TunnelLink 时序）、设置页 OpenP2P 卡片展开/开关即时落盘/非法 token 拒绝、关于页版本号（随包 pubspec 资源 + 设置页展示）
  - `test/tunnel_stage_test.dart`（16）：连接阶段门控（含乱序日志不冒进）、停滞计时、阶段标签、`isTunnelEstablishing` 建立期判定、`isTunnelReconnecting` 断开重连判定
  - `test/tunnel_reconnect_dialog_test.dart`（15）：重连弹窗（真实 TunnelLink 时序驱动）——盖在当前页面之上并挡住操作、连通自动关闭、首页无横幅（弹窗是唯一连接提示、连通后不出确认条）、冷启动没连上与前台真断开同样弹窗（统一逻辑：断开轮次递增、取消只对当轮生效）、启动页超时放行后弹窗直接是失败态（不再等第二个 40 秒）、对端下线 / 节点报错的失败态、重试后节点报出同一个错误也立即判失败（比 `errorSeq` 不比文本）、40 秒超时与重试重新计时、重试不把旧报错当新失败、取消后同一次断开不再弹、弹窗开着时又断了一轮按新轮次处理、阶段停滞 30 秒的安抚提示、退后台撤计时回前台重计、返回键（连接中无效 / 失败态等同取消）、弹窗按内容自适应（紧凑卡片：宽 280~320、屏幕居中、底部不留空白）、2x 字号窄屏不溢出
  - `test/boot_splash_test.dart`（13）：BootGate 闸门时序（就绪/失败降级/快机器）、BootSplash 三态视觉（初始化声波/连接 stepper/绿色确认）、BootTunnelGate（连通放行/节点报错/超时/未启用不发车）、bootSequence 顺序约束（MediaKit 必须先于隧道发车——锁 beta.2 回归）、首帧不订阅隧道 / 节点状态（MediaKit 就绪前不构造 mpv Player——锁 beta.3 冷启动首帧缺陷，用真实 provider 接线）
  - `test/setup_wizard_test.dart`（17）：向导规则纯函数（何时需要 / 步骤序列按平台 / 站点校验）、SetupGate（已有配置直接进启动时序；全新安装先向导、交接前不发车且不碰播放内核；iOS 无内网穿透步骤；跳过不落盘）、向导交互（站点即时校验与测试连接失败不阻塞、内网穿透开关与 token 校验、完成时一次性落盘 + 节点名自动生成 + 按新配置发车、外观即时落盘、上一步与返回键、禁动效直接切换、2x 字号窄屏不溢出）、`applySetup` 不触碰播放内核
  - `test/log_tailer_test.dart`（5，移植自 EmbyPlayer）：日志增量跟踪、半行缓冲、轮转重读
  - `test/ui_redesign_test.dart`（7）：设置页三态主题、重复点击当前 tab 滚回顶部（规则 + 设置页实际滚回）、首页最近播放与弹窗清空、文件页进度透出与筛选、音频页主控 / 面板 / 队列抽屉、首页去重（idle 态英雄卡让位）；`test/playlist_detail_page_test.dart`（4）
  - 另有 `packages/openp2p_android` 自带 14 项测试（`cd packages/openp2p_android && flutter test`）
  - **已知环境问题：`test/widget_regression_test.dart` 在 macOS 与 Windows / Git Bash 两台机器上都跑不完整**，与具体改动无关：macOS 上整文件卡死（H-8 播放开流后挂起，v1.3.1 未改动基线同样复现）；2026-12-08 在 Windows / Git Bash 机器上同样复现——整文件跑卡死在首条 `H-8`（其余 8 条单跑通过）。`R2-M1 & R2-M4`（MiniPlayerBar 恢复态标题）曾长期单跑失败——不是环境问题，是用例前提过时：首页 tab 在 idle 态不叠放 MiniPlayerBar（让位给英雄卡），用例还按「任何 tab 都显示」写的；2026-12-09 已改成先切到别的 tab 再验证，现在单跑通过。验证时排除该文件跑其余 18 个文件（247 项）；需要跑该文件里的单条用例时用 `--plain-name "<用例名片段>"`（含中文的完整用例名经 Git Bash 传入会乱码而匹配不上）。另有整仓跑时时序敏感用例偶发 flaky（2026-12-07 观察到 `playback_controller_test` 外挂字幕、`node_manager_test` 日志跟踪、`log_tailer_test` 各复现一次，单文件重跑即绿，`--concurrency=1` 串行基本稳定；2026-12-09 整仓跑两次又复现一次 `log_tailer_test`「只吐出完整的行」，单文件重跑绿），与改动无关时先单独重跑确认。
- `flutter build apk --release --target-platform android-arm64`：产出约 46.5MB（2026-12-08 Windows 构建为 46,499,435 字节，含 v1.5.1 起随包的 `pubspec.yaml`；arm64-only——`app/build.gradle.kts` 的 `packaging.jniLibs.excludes` 剔除 AAR 带的多余 ABI：`x86` / `x86_64` 恒剔除，`armeabi-v7a` 在构建没编 `android-arm` 时剔除（读 Flutter 传入的 `target-platform` 属性；引擎只有 64 位时 32 位库在哪都加载不到，剔除前是 69,404,159 字节；带 `android-arm` 的构建照常保留）——`ndk.abiFilters` 在 AGP 9 下对 AAR 传递 jni 库不生效。首次为某个 ABI 出包时 `sqlite3` 的构建钩子要从 GitHub 下载预编译库，需带 `HTTPS_PROXY`，否则报 `Building native assets failed`）。**出 release 包不要加 `--no-pub`**：dev 依赖里的 `integration_test` 插件不参与 release 构建，插件注册文件（`GeneratedPluginRegistrant.java`）要由 Flutter 工具按构建模式重新生成；带着 `--no-pub` 会沿用 `pub get` 生成的版本，`:app:compileReleaseJavaWithJavac` 报找不到 `IntegrationTestPlugin`。
