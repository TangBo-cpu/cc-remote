# CC Remote Mobile

Flutter 手机 App，通过扫码或一次性配对码连接 CC Remote daemon，并远程控制电脑上的 Claude Code CLI。

## 当前能力

App 已支持扫码确认、Secure Storage、启动恢复、WebSocket 自动重连、活动任务恢复、流式对话、停止任务、Claude / Codex 会话引擎、Codex 默认完全访问沙箱、Codex 动态模型选择与独立偏好持久化、斜杠指令（Claude Code 原生指令；Codex 会话原生 /compact、/review 与已启用 skills）、六档思考强度、Markdown 来源链接、跨项目会话搜索、模型和上下文状态同步、一次性工具审批、多项目与多会话、只读工作区、Git diff、图片与文件附件，以及 Android 后台本地通知。

v2.0.0 使用浅色 / 深色界面，默认跟随系统，可在设置中固定外观。外观选择本地持久化，切换时保留会话、草稿、阅读位置和已打开的设置。输入区、浮动控件和面板采用中性玻璃材质；壁纸、背景预设与偏好预览已移除。

ChatScreen 顶部导航与状态条浮动在对话上方，背板带渐隐模糊，transcript 可向上滚动至屏幕顶部；初始位置留出导航与恢复卡片间距，搜索跳转自动避让顶部遮罩。Composer 悬浮在 transcript 底部，使用 32px 圆角、中性玻璃表面与柔和阴影。会话导航列表保留彩色身份标记与蓝色导航强调色。附件按钮有独立浅灰底座，工具行保留附件、思考强度、模型、权限、上下文余量和发送 / 停止；实际命中区至少 48px。思考强度仍支持自动与五个手动档位，沿圆弧滑动选择，点击中心回到自动；`max` 不保存为跨会话默认。键盘打开时输入区贴合 IME，消息列表只缩短可见高度。助手正文直接排在页面上，用户消息保留浅灰气泡，Markdown、代码复制、工具折叠和阅读字号继续可用；正文使用手机系统默认字体，阅读字号默认 100%。页面保留平台转场、predictive back 与减少动态效果支持。

## 开发运行

先在电脑项目目录启动 daemon：

```powershell
cc-remote
```

再运行 App：

```powershell
cd C:\Projects\cc-remote\mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

## Android 安装

当前公开版本为 [`v4.4.1`](https://github.com/TangBo-cpu/cc-remote/releases/tag/v4.4.1)。

- [直接下载 Android APK](https://github.com/TangBo-cpu/cc-remote/releases/download/v4.4.1/cc-remote-v4.4.1-android.apk)

下载后在 Android 手机上允许当前来源安装未知应用，并打开 APK 完成安装。当前 APK 使用测试签名，适合个人测试，不应作为应用商店正式包分发。

## Android 调试构建

```powershell
cd C:\Projects\cc-remote\mobile
flutter build apk --debug
adb devices -l
adb -s <device-id> install -r -t build\app\outputs\flutter-apk\app-debug.apk
adb -s <device-id> shell monkey -p com.example.cc_remote -c android.intent.category.LAUNCHER 1
```

用 `adb devices -l` 确认设备 ID 后替换 `<device-id>`。更新时使用 `install -r -t` 保留配对 token、数据与设置；不要用 `flutter install` 更新已安装应用。如果手机拦截 USB 安装，在手机上确认授权后重试相同命令。

## 配对流程

配对页提供「使用配对码连接」入口，不需要相机权限。输入电脑启动器或终端显示的完整服务地址（含 `https://` 或 `http://`）和 8 位数字即可连接。配对码与二维码均为 5 分钟有效、单次使用；数字码累计输错 5 次后锁定，需要在电脑点击「刷新配对」。新配对不影响已连接设备。此功能需要同时更新 App 与 daemon，启动器也需更新才能显示配对码。

```text
扫描 daemon 终端二维码
  -> 解析并校验 PairingPayload
  -> 确认电脑名、origin 和有效期
  -> POST /api/pair
  -> 保存 origin、token 和 deviceName
  -> GET /api/status
  -> 建立 WebSocket 并发送 auth
  -> 进入主控制台
```

二维码示例：

```json
{
  "type": "cc-remote-pair",
  "version": 1,
  "origin": "https://cc-remote.example.com",
  "nonce": "...",
  "deviceName": "My PC",
  "expiresAt": 1780000000000
}
```

## 会话流程

平板上的会话列表使用固定宽度，可通过左上角的 X 收起，再点「项目与会话」展开。

WebSocket 鉴权后，App 接收项目 catalog、当前 transcript、权限能力、指令、模型和上下文。发送任务时携带唯一 `promptId`、当前 `sessionId`、文本、附件 ID、权限模式、模型覆盖项和 Claude Code `effort`；daemon 接管后返回 `prompt_accepted`。

输入 `/` 时按会话动态获取指令：Claude 会话展示 Claude Code 指令；Codex 会话按需获取原生指令（`/compact` 压缩上下文、`/review` 代码审查）以及当前项目已启用的 skills，支持搜索、补全和失败重试。运行中会显示思考计时和安全化工具活动；调用 `Skill` 时会显示具体 Skill 名称。完成后保留最终回复，过程历史默认收起，可手动展开。连接异常时 WebSocket 按退避间隔自动重连；每次连接首次完成鉴权后，尚未收到确认的 Prompt 会使用同一 `promptId` 重发，普通 `status` 广播不会再次触发重发。daemon 在当前收据缓存内去重；这不保证跨 daemon 重启只执行一次。重连后再以 daemon 的 transcript snapshot 和运行状态恢复内容、活动任务与 Stop 中间态。

思考与工具调用直接排在消息流中。运行中的思考与调用链默认展开，任务完成后默认折叠；重新进入会话时，已完成历史保持默认折叠。点击标题可原地展开详情，当前会话内的手动展开与折叠选择在消息滚出屏幕、滚回和普通状态刷新后保留。运行与完成分别保存展开状态，运行时的展开选择不会让已完成历史自动打开。过程文字使用 13 号，回复正文使用 16 号、行高 26，均跟随系统字号。列表项间隔为 6，段落间隔为 12；编号列按实际数字宽度调整。行内代码使用内置 JetBrains Mono 字体，字号为 14，中文正文继续使用系统字体。命令可选择复制，文件路径可打开工作区；运行状态、耗时、思考动画和减少动态效果支持继续保留。

在「项目与会话」点击「打开电脑目录」，可选择最近项目、逐级浏览电脑磁盘与主目录，或输入完整路径。选择 Claude Code / Codex 后点击「在此新建对话」，daemon 会注册或复用该目录对应的项目并创建一条新会话。普通文件夹也可使用。各会话独立保存草稿、光标选区和阅读位置，切换或重启后恢复；已上传附件仍归属原会话，待发送队列仅保存在内存中。

在「项目与会话」点击「同步电脑会话」，选择 Claude / Codex 后，每次可同步一个电脑端会话并继续对话。重复同步会更新已有记录。超过 20 MB 的历史文件只检查大小，不读取正文；同步前再次检查大小。此功能需要 App 与 daemon 都更新到 v2.0.15，并重启电脑端服务。

任务或附件操作尚未结束时仍可浏览目录，创建和切换需等操作结束。任务状态会实时更新，无需重开选择器；目录不存在或权限不足时留在选择页重试。目录选择需要 App 与 daemon 都更新到 v2.0.0，并重启电脑端服务。

## 权限与附件

权限模式包括询问权限、自动编辑、自动判断、不询问、规划模式和跳过权限。跳过权限需要 daemon 允许，并在手机端二次确认，只影响下一次任务。

附件可以来自相机、相册或文件选择器。一次最多 5 个，单个最大 25MB。附件先上传到当前会话，再随 prompt 发送。历史图片通过鉴权接口显示预览。

助手回复中明确给出的本地文件链接会在回复下方汇总为「交付文件」，默认显示 4 个，可展开全部。卡片显示彩色类型图标或图片缩略图、文件名和大小。点击可预览图片、Markdown 和文本；PDF、Office 等用手机上的其他应用打开。菜单支持保存到手机、分享和复制路径，保存时可选择下载目录或其他位置。

交付文件沿用会话鉴权与 25 MB 单文件上限，只读取当前项目或本会话附件目录中的文件；普通源代码链接不会自动变成交付文件。文本预览最多显示前 768 KB，完整内容可保存后查看。此功能需要 App 与 daemon 同时更新；Office 不做应用内转换。

## 通知

应用在后台或锁屏时，会提醒你处理 Codex 提问和权限请求，也会通知任务完成、失败或停止。点击通知可回到对应会话。通知可能显示项目名、会话标题和问题摘要，锁屏预览由 Android 设置控制。

Codex 提问提醒需要更新手机端和电脑端并重启 daemon。应用会识别 Codex 发出的结构化提问，包括其他项目中仍在运行的会话。普通回复中的问号不会单独触发提醒。短暂断线后，电脑端会在重连时补发每个运行中任务的最近一条提问。

升级后请在「设置 → 后台通知」确认开关已开启，并允许 Android 发送通知。部分旧版可能因通知初始化失败保存了关闭状态。提醒依赖应用进程和连接，系统暂停联网或结束进程时无法实时送达。

## 连接状态

已配对表示本地保存了 origin 和 token。已连接表示 WebSocket 已完成鉴权。连接建立中（已配对但尚未 `wsReady`，且非电脑端离线）显示状态条「正在连接」与 transcript 连接中空状态卡。电脑端离线时保留配对和 transcript，禁用发送并提供重新连接。401 表示配对失效，App 会清除本地 token 并返回扫码页。

- 启动时 `/api/status` 发生非 401 失败，App 保留配对和 transcript，并启动 WebSocket 自动恢复。
- 回到前台时先恢复或检查 WebSocket，已鉴权连接不再额外请求 HTTP 状态；连接未就绪时通过 HTTP 补充状态。手动刷新仍请求 HTTP。健康连接不会因为后台停留较久或 HTTP 失败而被直接替换。
- daemon 声明支持存活探测后，App 用 `ping` / `pong` 检查连接，默认 8 秒超时后进入退避重连；同一连接上的并发探测会合并。恢复前台时保留现有连接，用 8 秒探测窗口确认存活，不因隧道延迟误断健康连接，失败后立即重连。无连接时跳过退避立即重试，已经开始的握手继续完成，避免切回时取消自动重连。旧服务端未声明能力时，继续使用原有重连机制。
- WebSocket 完成鉴权即更新在线状态，不依赖当前会话的业务状态帧。迟到的 HTTP 响应不会覆盖已鉴权连接的最新任务、模型、项目目录和工作区状态。

## 代码入口

`lib/main.dart` 是应用状态和主要页面。`lib/message_markdown.dart` 调整 Markdown 列表间距和编号宽度，并复用原有解析与文字选择。`lib/signal_console_theme.dart` 是主题与视觉部件（含 CTA / 字体 token）。`lib/effort_gauge.dart` 是 Composer 思考强度仪表与系统级模态层。`lib/workspace_drawer.dart` 是只读工作区，`lib/workspace_diff_view.dart` 提供差异行号、共享横向滚动、换行和字号控制。`lib/attachments.dart` 是附件选择与上传。`lib/notification_service.dart` 是本地通知。UI 与助手正文使用系统字体，代码、命令与工作区使用随 APK 打包的 JetBrains Mono，字体许可证见 `assets/fonts/JetBrainsMono-OFL.txt`。阅读字号默认 100%。

`lib/directory_picker.dart` 是电脑目录选择页，`lib/data/directory_api.dart` 负责目录列表和在目录中新建会话的请求。

更完整的设计和架构说明见 `../docs/mobile-ui-app-design.md`、`../docs/mobile-app-architecture.md` 和 `../docs/flutter-app-design.md`。

## 验证与发布状态

v4.4.1 安装包版本为 `4.4.1+4050`，电脑端 package 版本为 `4.4.1`。发布包使用 release 模式并沿用测试签名。请直接覆盖安装，以保留配对数据。日常调试构建产物为 `app-debug.apk`。

连接恢复回归位于 `test/connection_stability_test.dart`、`test/websocket_client_test.dart` 和 `test/websocket_transport_test.dart`，覆盖启动离线、前后台恢复、HTTP 与 WebSocket 状态竞争、鉴权就绪及真实回环连接。可在 `mobile` 目录运行：

```powershell
flutter test --no-pub
flutter analyze --no-pub --no-fatal-infos
```

跨项目任务列表的回归测试位于 `test/session_navigator_test.dart`。验证 Codex 可视化时，在 Android 调试版打开含预览的回复，按 `tool/verify_visualization.mjs` 文件开头的说明检查 WebView 加载和沙箱隔离。
