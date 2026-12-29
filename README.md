# mobile

Tenon 的手机和平板客户端，使用 Flutter。每台电脑的 daemon 各自选定中继。手机按已配对电脑保存地址和路由，重连时同时尝试已知地址和中继。协议类型和握手来自 `../protocol/dart`。

打开就是对话列表，顶上可以选只看一台电脑，右边是搜索、用量和设置。平板横屏时左右分栏，左边是图标栏和对话列表，右边是对话。界面上“任务”只指 Domo 派出去的事，其余都叫对话。现在能配对和移除电脑、修改电脑的名称和图标、管理各台电脑的设置、断线自动重连、在直连、WebRTC 和 relay 之间切换、按项目或按状态查看各台电脑上的对话，置顶、稍后提醒、分组、改名、归档和恢复，查看 Domo 委派的任务，添加项目，改项目的名称和头像，新建对话，在“需要你”里直接审批、回答和处理派活授权，进入会话看消息、发消息、插话和停止，处理审批、提问、话题的提问卡和派活授权。Agent 自带的子 Agent 可以点开查看，只能处理它的审批和提问，不能发消息。

## 目录

| 路径 | 内容 |
| --- | --- |
| `lib/connection/dial.dart` | 在同一种途径内拨号并完成加密握手，返回一条 `Link`，失败时给出原因 |
| `lib/connection/direct_assist.dart` | 已配对身份的官方加密信令，交换一次 offer 和 answer 后关闭 |
| `lib/connection/webrtc.dart` | 协商 WebRTC 直连，在 DataChannel 上分片收发，返回一条 `Link` |
| `lib/connection/connection.dart` | 一条连接：`Hello`/`Welcome`、请求与响应匹配、心跳 |
| `lib/connection/daemon_client.dart` | 一台电脑的业务连接：各条途径的拨号和重试、换到更优的途径、会话订阅 |
| `lib/connection/identity.dart` | 这台手机的长期身份 |
| `lib/connection/feedback_api.dart` | 向反馈服务单向提交文字与流式上传附件 |
| `lib/state/vault.dart` | 身份、已配对电脑、草稿、看过的结果、显示设置和外观的保存 |
| `lib/state/message_input.dart` | 写消息的输入框内容：文字和其中 @ 的搭档 |
| `lib/state/drafts.dart` | 各台电脑上没发出的草稿，改动后自动写到磁盘 |
| `lib/state/computers.dart` | 已配对的全部电脑和当前显示哪些，负责配对和移除，以及跨电脑的项目分组和对话分组改名和解散 |
| `lib/state/computer.dart` | 一台电脑的连接状态、项目、会话列表和活动摘要 |
| `lib/state/needs_you.dart` | 当前显示的电脑上等用户处理的会话 |
| `lib/state/tasks.dart` | 各台电脑上的对话在某一刻的归类：Domo、置顶、稍后提醒、项目、两种分组、活动分区、父子层级，以及 Domo 委派的任务 |
| `lib/state/seen.dart` | 在这台手机上看过的结果 |
| `lib/state/view_settings.dart` | 首页的视图、选中的电脑、最近范围和收起的内容，以及分栏时侧栏是否收起 |
| `lib/state/appearance.dart` | 这台手机上的外观：深浅、浓淡、字号、工具图标、主题、强调色和背景 |
| `lib/state/feedback.dart` | 反馈页的内存草稿、附件校验、电脑日志读取和提交流程；平台信息与日志尾部解压在 `feedback_platform.dart` |
| `lib/state/shell.dart` | 命令的显示：去掉 shell 外壳，标题跳过 `cd` 等准备语句，找出第一条真正执行的命令 |
| `lib/state/session_images.dart` | 向对话所在的电脑取缩略图和分段原图，用户点按后加载外部图片 |
| `lib/ui/mention_field.dart` | 输入框的 @ 搭档列表，以及外接键盘的 ⌘+Enter、Ctrl+Enter 发送 |
| `lib/ui/session_picture.dart` | 对话和工具详情里的图片预览、重试与全屏缩放 |
| `lib/state/uploads.dart` | 一个输入框里要带的照片和文件：分段上传、断线续传、重试和移除 |
| `lib/ui/composer.dart` | 对话和新对话共用的输入区 `Composer`：附件、正文、加号、模型、发送；已有对话的 `ChatComposer` 另有停止，下沿是权限和用量 |
| `lib/ui/usage_sheet.dart` | 点输入区的用量按钮弹出的明细：上下文、额度、token 合计和最近的请求 |
| `lib/ui/model_picker.dart` | 选模型、思考深度和其他选项 |
| `lib/state/picture.dart` | 读出用户选的图片，缩小并压成 JPEG；项目头像的裁剪和压缩 |
| `lib/state/local_file.dart` | App 自己目录里的文件，现在只有背景图片。网页版存在 Cache Storage |
| `lib/state/timeline.dart` | 一个会话的条目，由最近一段快照、事件和往前翻的页得出，负责合并和去重 |
| `lib/state/conversation.dart` | 一个会话的输入内容，以及往前翻页、发送、插话、停止和断线后的核对 |
| `lib/state/new_task.dart` | 在一台电脑上新建对话：第一条消息、附件、默认选择、创建和断线后的核对 |
| `lib/state/usage.dart` | 一个会话的模型请求：读取、合计、命中率和输出速度，算法和桌面端 `lib/usage.ts` 一致 |
| `lib/state/reply.dart` | 对一条审批、提问或派活授权的填写内容、提交和断线后的核对 |
| `lib/state/batch_draft.dart` | 提问卡填到一半的回答 |
| `lib/ui/app_shell.dart` | 首页外面的一层，里面有自己的 `Navigator`。首页打开的对话、新建和设置各页都用 `AppShell.open` 或 `SessionPage.open`；确认框在外层，盖住时对话不算看过。平板横屏的分栏也在这里：同一个 `Navigator` 装右栏，首页、搜索、已归档和设置首页移到左栏，旋转时各页不重建。分栏时整个窗口的背景由它画，右栏各页透明，滑动时才带上自己那一块 |
| `lib/ui/rail.dart` | 分栏时最左边的图标栏 |
| `lib/ui/home_page.dart` | 首页：顶上的选电脑、搜索、用量和设置，以及新建按钮。分栏时在左栏，只留选电脑和搜索 |
| `lib/ui/sessions_page.dart` | 侧栏的内容：标题、视图切换和对话列表 |
| `lib/ui/needs_you_row.dart` | “需要你”里的一行 |
| `lib/ui/new_task_page.dart` | 新对话页，和电脑首页同一套结构：中间是问候，底部是 `Composer`，下沿是权限、电脑和项目 |
| `lib/ui/computer_settings_page.dart` | 单台电脑的连接信息、名称和图标、搭档、Agent 和电脑设置。自动辅助、提问卡、系统代理、协作与审批和上下文整理在 `computer_options.dart` |
| `lib/ui/partner_page.dart` | 新建和编辑搭档，从电脑页的“搭档”一组进入 |
| `lib/ui/task_row.dart` | 按项目时的单行：缩进、箭头、连线和行尾状态，以及各种行共用的选中底和按压范围 |
| `lib/ui/tall_row.dart` | 带头像的两行，有大小两档：Domo 和搜索结果用大的，状态视图、稍后提醒、更早、“需要你”和 Domo 委派的任务用小的 |
| `lib/ui/domo_tasks_page.dart` | Domo 委派的任务和状态，以及 Domo 会话页顶栏里的入口 |
| `lib/ui/project_face.dart` | 项目的头像和单行列表里的项目图标，自动分配的颜色和字母在这里算 |
| `lib/ui/edge_fade.dart` | 列表在边缘逐渐隐去 |
| `lib/ui/domo_avatar.dart` | Domo 的头像：内置形象的动画，以及上传的图片。形象、底色和动作的计算在 `avatar_set.dart` |
| `lib/ui/directory_sheet.dart` | 添加项目的底部弹层，逐级浏览电脑上的文件夹；做不了时的原因也在这里 |
| `lib/ui/project_sheet.dart` | 电脑和项目共用的编辑弹层。电脑可改名称、图标和表情，项目另有文字和图片头像 |
| `lib/ui/task_menus.dart` | 长按对话、分组、项目和电脑的菜单，左滑的操作。底部菜单在 `action_sheet.dart`，提醒时间在 `snooze.dart` |
| `lib/ui/session_list_page.dart` | 搜索页和已归档页，分栏时盖在左栏的列表上 |
| `lib/ui/needs_you_sheet.dart` | 从“需要你”点开的底部弹层，用会话里的卡片处理一个会话的事 |
| `lib/ui/session_page.dart` | 会话页：悬浮的顶栏、消息流、输入栏 |
| `lib/ui/plan_steps.dart` | Agent 的计划：顶栏里的一行进度、点开的弹层，和消息流里的步骤 |
| `lib/ui/fork_mark.dart` | 分叉出来的对话开头的说明 |
| `lib/ui/wall.dart` | 首页、会话页和分栏时整个窗口的背景：渐变和压印、纯色或图片。首页和分栏时的左栏没有压印，图片上垫一层半透明底 |
| `lib/ui/joint.dart` | 把压印素材画成一张可平铺的图 |
| `lib/ui/card.dart` | 背景上的卡片共用的底、细边和阴影。整页里的卡片用 `PageCard`，单列时在灰底上没有细边 |
| `lib/ui/reply_card.dart` | 背景上的卡片，一张可以分成几行画 |
| `lib/ui/timeline_view.dart` | 消息流的滚动：在底部时跟随，上翻后不动，离开头不到一屏时取更早一页 |
| `lib/ui/item_rows.dart` | 每种条目怎么显示。工具调用在 `step_rows.dart`，审批和派活授权在 `request_rows.dart`，话题的提议和交回在 `topic_rows.dart`，委派的任务在 `delegation_brief.dart`，提问和 MCP 表单、链接在 `question_card.dart`，提问卡在 `question_batch_card.dart` |
| `lib/ui/appearance_page.dart` | 设置 → 外观。取色在 `color_sheet.dart`，主题文件的校验和导出在 `theme_file.dart` |
| `lib/ui/feedback_page.dart` | 设置 → 反馈，也可从对话错误提示和连接失败提示带上错误码打开 |
| `lib/ui/theme.dart` | 主题：按外观设置算出颜色、字号和尺寸，接到 Flutter。组件用 `context.colors` 和 `context.sizes` 取，不写数值 |
| `lib/ui/line_icon.dart` | 界面里的线条图标 `LineIcon(LineIcons.xxx)`，用法和 `Icon` 相同，选中传 `selected`。图形在生成的 `icons.gen.dart` |
| `lib/ui/place_icon.dart` | 电脑和项目的彩色图标和表情，以及选择界面用的分组和名称。图片和清单在 `assets/objects/` |
| `lib/ui/tokens.gen.dart` | 由 `../design`（`tenon-design` 仓库）的设计 token 生成，提交进仓库，不要手改 |
| `lib/ui/` 其余文件 | 其他页面和共用组件 |
| `assets/wall/` | 背景的榫卯压印，从 `../design` 复制，提交进仓库，不要手改 |
| `assets/domo/` | Domo 的内置头像和动作参数，从 `../design` 复制，提交进仓库，不要手改 |
| `lib/l10n/*.arb` | 中英文文案。Dart 代码由 `flutter pub get` 生成，不提交 |

## 发命令和订阅会话

都通过 `Computer.client`：

```dart
final projects = await computer.client.request<ListProjectsResult>(const ListProjects());

final cancel = computer.client.subscribe(
  id,
  onSnapshot: (snapshot) { /* 用最近一段重建状态 */ },
  onEvent: (event) { /* 按顺序应用事件 */ },
);
```

- `request` 在电脑返回错误时抛出 `RequestFailed`，断线时抛出 `Disconnected`。断线时写操作可能已经执行。请求超过 1 MiB 时不会发出，以 `FrameTooLarge` 抛出 `RequestFailed`。
- `subscribe` 自己处理额度、断线续传、`SnapshotRequired` 和续传位置失效（`InvalidCursor`，例如电脑恢复了旧数据）。快照只含最近一段，`onSnapshot` 可能多次调用，每次都要整体替换状态，已翻的页也作废。同一会话可以有多个订阅。
- 可能重发的写操作要自己传 `requestId`（用 `newRequestId()` 生成），重发时沿用同一个，电脑只执行一次。
- 用到新能力时，在 `DaemonClient.features` 里声明，用 `client.supports((features) => features.某项)` 检查双方是否都支持。旧版电脑会忽略读不懂的字段，没协商到就不能发。

## 跨网连接验证

需要跨网连接时，可在两端安装 Tailscale 并登录同一账号与网络，允许系统 VPN 后回到 Tenon 自动检测，无需填写 IP（手机上其他 VPN 可能产生冲突）。如果服务已离线，先回到可达网络完成同步。配对提示或设置内选中电脑后，可进入「跨网连接 → 测试跨网连接」验证连通性，家里 Wi-Fi 通过后请改用蜂窝流量或热点复测，Wi-Fi 平板换网后点「我已换网，重新测试」。

“设置 → 电脑 → 跨网连接”和配对成功提示打开同一页。Tailscale 仅使用电脑通过已认证的 `HostRoutes` 确认、且同时列在 `addresses` 的地址。验证时只连指定途径，使用已配对公钥重新握手并协商协议，随即断开测试连接。切回 App 会重试，不改系统 VPN。自建中继使用同样的独立验证。只有验证前后系统均明确报告蜂窝网络且无 Wi-Fi 或以太网，或用户确认换网后再次测通，才提示当前外网可用。

## 直连、WebRTC 和 relay

协议规则见 `../protocol/docs/connection.md` 的“经 relay 连接”“WebRTC 直连”“更新主机地址”和 `../relay/docs/protocol.md`。途径由 `Transport` 列出，越靠前越优先。

- 首次配对依次尝试已知地址、中继的 `/signal` 和 `/client`，不并发使用一次性邀请，握手成功就完成，不等打洞。重连时同时拨已知地址和中继，先完成身份认证和 `Hello`/`Welcome` 的先用。直连先成功就放弃中继。
- 已知地址不通时继续试 WebRTC 打洞和已开启的旧版辅助直连。中继不可用、被限流或版本不支持都不阻断这些尝试。回到前台或换网时，未连上的中继可立即重拨，被限流的途径仍等满 1 分钟。
- 基础中继保留侧栏、对话和工具输入，输出最多 1,024 个 Unicode 码点，超出只显示前后各 512。没有附件、图片、文件面板或终端。审批材料有缺失时不能同意。
- 先用上中继时，直连和打洞在后台继续，成功后自动切换。已知地址继续拨，失败后隔 30 秒、1 分钟、2 分钟、5 分钟重试。App 回到前台、手机换了网络或电脑换了地址时立即试一次。
- `DaemonClient._adopt()` 将新请求和订阅切到新连接。基础中继重连或切回直连时重新取首屏，核对待审批内容或恢复完整历史，其他情况按原游标续订。列表随连接重新读取。旧连接等待在途的请求，提前断开时保留原请求 ID。
- 要加新的途径，在 `Transport` 里按优先级加一项，在 `Computer` 的 `dial` 里建立 `Link`，切换不用另写。
- 电脑推送的地址（`hostRoutes`）由 `Computer` 整体替换并立即保存，正在用的直连地址不在其中时保留。
- `routeId` 不显示，也不写日志。

| relay 的情况 | 处理 |
| --- | --- |
| 电脑不在线或没应答（`4404`、`4408`） | 提示电脑不在线，按 1、2、5、10 秒重试 |
| 版本不支持（`4406`） | 提示更新，不再试 relay，直到重新配对或下次断线、重启 App |
| 连接数已满（`4430`）或限流（HTTP `429`） | 提示稍后再试，隔 1 分钟重试，回到前台或换了网络也不提前 |
| 其他断开 | 按 1、2、5、10 秒重试 |

### 手机换网络

`connectivity_plus` 只用作“网络变了”的信号，不用它判断能不能上网。收到后由 `DaemonClient.networkChanged()` 等 1 秒，合并期间的其他通知，再和回到前台一样处理（`resume()`）：

- 看起来还连着时立即发 `Ping`，10 秒没有回音才断开重连。连接还能用时不断开，在途的请求不受影响。
- 正在拨的放弃，等着重试的不再等，都立即重新拨，间隔从头算。被 relay 限流的仍等够 1 分钟。
- 正在用 relay 时立即再试直连，2 秒后重新协商 WebRTC。
- App 在后台时不开始新的拨号，到时间的重试和这期间的网络变化都留到回到前台处理。切走前已经在拨的可以拨完。

插件只在网络类型的组合变化时通知，下面的情况收不到：

- 直接从一个 Wi-Fi 换到另一个，中间没有断开，或 Android 上 0.5 秒内就接上。
- 开着 VPN 时底层网络断开又恢复，Android 会在组合里加减 `wifi`，通常收得到，但要看系统版本和 VPN 软件。iOS 没有公开说明。

这时等着重试的最多再等 10 秒（relay）或 5 秒（直连），看起来还连着的靠下面的心跳发现，最多 45 秒。

### WebRTC

新版中继在 `/signal` 接受一次性邀请或已配对身份。用邀请时握手后就关闭，已配对时交换加密的 offer 和 answer，随后关闭。旧版 `HostRoutes.assist` 仅供已配对的设备，不参与首次配对，也不转发业务。显式验证只用选中的路径，不会替换业务连接。

已经通过中继连接时仍可重试打洞。旧版电脑支持 `directChannel` 时，沿用已连接的通道协商升级。

- 用上中继时保留正在进行或已安排的打洞。还未开始时，支持 `directChannel` 的电脑会在 2 秒后尝试打洞。失败后隔 30 秒、1 分钟、2 分钟、5 分钟重试。回到前台立即试一次，手机换了网络或电脑换了地址时重新协商。直连照常重试，成功时换到直连，放弃在建的协商。
- 电脑回答不支持（`PeerUnsupported`）、加载不了（`DirectChannelUnavailable`），或手机自己加载不了时不再试，直到重新连上。
- STUN 同时用 relay 的主机名和它的公网地址（`stunAddress`，随 relay 一起推送和保存），端口固定为 UDP 3478。没有公网地址时只用主机名，两者相同时只传一个。只有公网地址变化时不重拨，下次协商用新的。
- 最多收集 3 秒，30 秒没打开就放弃。STUN 不通时仍会用本机地址试，打不通就继续用 relay。
- WebRTC 或旧版辅助直连断开后立即同时拨已知地址和中继。WebRTC 使用不满 1 分钟就断开时保留协商退避。
- 发送缓冲满 256 KiB 时暂停。收到不合规的分片就关闭。
- 切换、断开、移除电脑、取代和超时都由 `webrtc.dart` 的 `close()` 释放 PeerConnection 和 DataChannel。
- offer、answer 和候选地址含内外网地址，不显示，也不写日志。库的报错可能带有这些内容，只转成固定的失败原因。
- 测试用 `test/fake_peer.dart` 代替 `flutter_webrtc`，超时和重试用假时钟。

原生端：

- WebRTC 只用 DataChannel，不申请相机和麦克风权限。Android 需要 `ACCESS_NETWORK_STATE`，`flutter_webrtc` 的音频依赖带来的蓝牙和音频设置权限已在 `AndroidManifest.xml` 里去掉。
- iOS 用 Swift Package Manager 集成，不需要 Podfile。局域网打洞沿用已有的本地网络权限说明。
- 第三方许可证见 [NOTICE](NOTICE)。

### 配对

在手机或平板点「扫码添加」扫描电脑生成的二维码，也可粘贴链接后点「确认配对」。只要目标电脑开启可达的中继，首次配对即可跨网。

一次性邀请不会并发握手。信令握手成功后，数据通道及中继均使用已配对身份。电脑收到首包就算用掉邀请，答复丢失后收到“已用过”，客户端用原来的身份再核实一次。

## 心跳

断线靠心跳发现（`heartbeat`），规则见 `../protocol/docs/compatibility.md` 的“心跳”：每 15 秒发 `Ping`，45 秒没收到任何消息就重连。App 切到后台停掉计时，这时完成的连接也不计时，回来立即发 `Ping`，10 秒没有回音就重连。旧版电脑不支持时仍用 WebSocket 自带的 ping。

## 会话

会话页的状态从 `computer.conversation(sessionId)` 取，离开页面后仍保留，重新配对同一台电脑也不丢。增量只通知 `Timeline` 里对应的那一行，不重建整个列表。

消息流的样式：

- 一轮回复是一张卡片，不属于任何一轮的说明跟着上一轮。交回主对话的话题结论、插件唤醒这类新来的消息单独一张，等用户处理的事也各是一张。列表按行排版，每行画卡片的一段（`ReplyCard` 的 `first`、`last`）。我的消息和换 Agent 的分界不在卡片里。
- 插件、其他对话和委派的任务发来的消息（`origin`），以及主对话写的话题第一句（`replyFrom`），都不画成我的消息，写明来自谁。查不到名字时只写类别，不显示 ID。
- 委派的任务的第一句由派出它的 Agent 写，电脑没有标 `origin`，由 `Timeline.assignerOf` 按 `delegatedFrom` 认出。子 Agent 的会话里都是上级 Agent 写的。
- 插件唤醒的一轮里只有第一条是插件写的，之后是用户的插话（`Timeline.wakeOf`）。手里最早的一条前面还有内容时先当作用户写的，上一页接上后再定。
- 委派的任务请求批准时唤醒的那一条（`origin.kind` 为 `delegation`）只写哪个任务在请求批准，不显示原文，那是写给 Agent 的，带着各种 ID。
- 回复里的 Markdown 插图、图片链接和普通图片网址支持预览。对话所在电脑支持 `sessionImages` 时先取缩略图，点击后按相同版本分段取原图，全屏可双指缩放。支持 PNG、JPEG、GIF 和 WebP，单图最多 20 MiB。旧版电脑保留文字。外部网址标明域名，用户点按才由手机请求。仅连接 HTTP 或 HTTPS 默认端口的公网地址，最多跳转 3 次，每次重新校验，不允许 HTTPS 降级。长按图片标题可复制原地址。网页版无法固定目标 IP，外部图片保留为可复制的链接。
- 思考和工具调用的摘要在右侧叠放最近三步的图标，更多步骤用“+N”标出。展开后每一步有自己的图标，明细行高跟随桌面字号档位，整行可点。读图详情只在成功后展开时请求图片，工作目录外的读取以所属电脑核对的工具记录为准。新增和更新记忆显示当时提交的条目、项目及正文。编辑步骤点开看本轮补丁，保留行号、增减行和截断提示，不查询当前 Git 工作区。
- 子 Agent 启动时逐个显示卡片，展示名称、实时工具数和用时，各自结束后保留原位。点卡片查看只读执行详情。顶栏显示上级名称和子 Agent，底部显示只读提示和返回按钮。点上级名称或返回按钮逐层返回，保留父页的滚动和展开状态。
- 回复里的 `tenon://delegation/<ID>` 和 `tenon://session/<ID>` 显示成带标题和状态的标签（`chat_link.dart`），点击打开。委派的任务在当前对话里找，对话在全部电脑的列表里找，找不到时只显示文字。结论、回执和来信是其他对话写的原文（`MarkdownText.foreign`），里面委派的任务的 ID 在这里可能指到别的任务，只显示文字。标签的点击范围由 `ChatLinkTaps` 扩大到 44，不影响排版。
- 分叉出来的对话（`forkedFrom`）在开头标出“从这里分叉”，点它回到原对话，要往前翻的翻到头才出现。原对话归档后不在列表里，用 `GetSnapshot` 单独读。话题也带 `forkedFrom`，不标。手机不能新建分叉。
- 从一个对话打开另一个用 `SessionPage.open`，已经在下面某一页开着时退回那一页。
- 内容从悬浮的顶栏下面穿过。顶栏高度由 `TimelineView.inset` 传入，定位和“在不在画面里”都从它下面算起。
- 话题和委派的任务是带圆图标开头的卡片（`brief.dart`），点开头打开对应的对话。对话不在列表里时不能点，电脑没和手机配对时写明原因。结论太长时先收起一部分。
- 话题交回写明主对话是否已收到（`deliveredToTurnId`）。同一话题有新的一次交回后，旧的只留开头。
- 话题提议可以选 Agent 和模型再开始（`OpenTopic`，`topics`），没选时沿用主对话，权限不高于主对话（`topicConfig`，和桌面端一致）。旧版电脑只列出提议。
- 话题建好而第一句没发出去（`firstMessageStatus`）时可以重发，还没确认送达时只写明，不能重发。
- 顶栏第二行平时写项目、分支和电脑，Agent 有计划时改写做完几步和正在做的一步，标题的位置不变。点标题弹出全部步骤，被换掉的那行写在弹层里。弹层跟着顶栏更新，顶栏不再显示计划时自动关掉。
- 顶栏的计划只看最近一轮（`Timeline.plan`，和桌面端一致）：正常结束就收起，出错或中断时没做完的留到下一轮开始。做到一半的那步改成这一轮的结果（`stepsOf`），断线时写未同步，消息流里的计划同样处理。
- 橙色只表示等用户处理，红色只表示失败，选中用中性底。

状态只写确实知道的：

- Agent 卡片下方使用本机时间显示这一轮的结束时刻，随后显示用时。用时满一小时后只显示小时和分钟，舍去秒。处理中保留原有加载动画，每秒更新已用时长。最新一轮收到匹配的累计费用才显示，Pi 以本次运行为准。翻到旧消息时不重复显示当前金额，换运行时清除旧金额。
- 命令等用户批准时，“运行”的位置写“等待批准”，批准后才写运行、转圈和计时，用时不算等待（`Timeline.awaiting`、`startOf`）。
- 一轮结束而 `Session.background` 还在时，消息流末尾写明后台还在运行，不和正在处理混用。
- `Conversation.live` 说明内容是不是最新的。断线后到补齐 `Subscribed.highWater` 之前为 false，这时不转圈、不计时，写明是上次同步的状态。各行从 `RequestScope.live` 取。
- 提问带着 `submission` 表示已提交、Agent 还没确认。没送达就结束时留下用户写的内容，不当成已回答，也不自动重发。

断线和草稿：

- 断线时对话列表和打开过的会话保留最后的内容，标出离线，恢复后自动更新。这些内容只在内存里，重启 App 后要连上才能看。没打开过的会话断线时看不到内容。
- 断线期间不能发送，可以继续写。不会在恢复后自动发出。
- 输入框和新建页的文字由 `Drafts` 存进系统的安全存储，停下打字 300 毫秒后写入，切到后台时立即写。电脑确认收到后删除。
- 会话从电脑的列表里消失（归档或移除项目）时删除它的草稿，移除电脑时删除那台电脑的全部草稿。
- 提问卡、审批和表单填到一半的内容不写磁盘。

会话内容分页读取（`snapshotPaging`），合并规则见 `../protocol/docs/events.md` 的“分页”：

- 打开时取最近 50 条，往前翻由 `Conversation.loadOlder()` 每次再取 50 条，同一时间只取一页。断线后接着取，重取过首屏时迟到的页作废。
- 旧版电脑不能分页，会话页只提示升级那台电脑，不取整份历史。
- 等用户处理的事如果来自没加载的更早内容，会提到消息流末尾并注明来源，处理完才回到原位。
- 查条目用 `Timeline.item()`，它也包括没加载的那一段里仍要用到的条目。
- 审批、它的工具或派活授权被电脑截短时（`Timeline.incomplete()`），只能拒绝或取消，收到完整内容后才能允许。只是 diff 标了 `truncated` 时仍可允许，提示在按钮上方再写一次。
- 两页交界处的连续步骤分成两行显示，否则接上一页会改变正在看的那一行。

处理审批、提问和派活授权都走 `Conversation.respond(itemId, command)`，填写内容放在 `Conversation.replyTo(itemId)`：

- 填写内容只在内存里，卡片滚出画面、断线、离开页面都不丢，请求处理完就丢弃。密文不要放到别处，也不要写日志。
- 断线后用同一个请求 ID 核对。电脑返回 `NotPending` 表示别的设备已处理或已失效，不算出错，卡片随条目更新。
- 卡片刚移位的 300 毫秒内不接受提交，避免连按时批准了补上来的另一条。
- MCP 链接只在用户点按钮后打开，断线后核对出的结果不会自动打开。

提问卡的回答不走 `respond`，随用户的下一条消息发出。填写内容放在 `Conversation.batch`，和输入框里的话一起由 `send()` 发送：

- 被拒绝、断线或重新配对都不丢，卡片处理完才清掉。Agent 没收到消息、卡片恢复等待时，把交上去的回答填回来，离开会话期间恢复的在重新打开时填。
- 手机没有待发队列。Agent 不支持插话时，运行中作答会被拒绝并说明原因，回答留在卡上，等这一轮结束再发。
- 一题没答时按普通消息发送，电脑会把卡片记为已跳过。

## 对话页

规则见 `../docs/decisions.md` 的“侧栏”，读写见 `../protocol/docs/v4.md` 的“置顶、稍后提醒和分组”（`sessionOrganization`）。每次列表或摘要变化时由 `Tasks` 整体重新归类，两种视图和“需要你”共用结果。

- 旧版电脑没有 `sessionOrganization` 时只提供全局置顶，用 `pinned` 读写，不显示稍后提醒和分组。电脑离线时对话和分组不弹菜单，也不能左滑；项目的菜单只剩新建对话和编辑，点开后写明原因。
- 电脑不通知提醒到期。首页每分钟重新归类一次，有提醒先到期就提前，回到前台时立即归类。
- 看过到期的对话并返回后，`Computer.leave()` 清除提醒。没清成时仍算到期，下次看过再清。
- “未读”和“出错还没看过”由手机自己判断：App 在前台、会话页在最上面、停在末尾，而且手里的内容正好到摘要说的这一步时，记下最近一轮的状态和时间（`SessionPage`），之后有一项不同就是新的。摘要和消息流分开推送，摘要常常先到，所以用 `Timeline.matches()` 对最近一轮的状态和起止时间，不看连接状态。第一次读到一台电脑的列表时，已有的都算看过。只记在这台手机上，在电脑上看过的不会同步过来。
- 通过 Tenon 委派的独立子对话有待办时单独进“需要你”，上级留在自己的分区，收起时行尾标出来。提醒中的上级提前回来。原生子 Agent 不占对话行、不计入子对话数量，运行和待处理状态归到所属对话。子 Agent 出错由上级处理，不单独计未读或待办。
- Domo 委派的任务（`Task.behind`，隔着几层或从话题里派出的也算）不在两种视图里，也不挂在上一层对话下面，每个都列在 `Task.sent`，从 Domo 会话页的顶栏进去看。置顶后才出现在列表里，也才有稍后提醒和分组。要用户处理和出错还没看过的照常计入“需要你”，写明由谁派出。
- 委派的任务从会话列表得出，不读插件的任务清单。清单里还没变成会话的事，以及没和手机配对的电脑上的任务，手机看不到。
- 两种分组都可以跨电脑，状态视图里不显示。改名和解散发给每一台已连接的电脑。读到的名字不同时显示 `updatedAt` 最新的，并改正其余电脑。
- 对话分组放在哪一层由 `Tasks` 按全部成员算，置顶和提醒中的也算。成员不在一起时，各项目分别列出自己的。
- 能不能加入分组由手机检查（`Tasks.accepts()`），电脑不拒绝。同一仓库的几个 worktree 算一个项目，同一台电脑的“无项目”也算一个。从分组新建时换到不符合的项目，写明不会加入。
- 项目离开项目分组或分组解散前，先让 `Tasks.leaving()` 列出的对话退出跨项目的对话分组，全部成功后才改项目。离线电脑上的对话改不了，不计入件数。
- Domo 是绑定了协调插件的会话，或带着话题的会话。它自己要处理的事只标在自己那一行，不列进“需要你”，也不计入“N 件需要你”。它的话题、子 Agent 和委派的任务照常计入。
- “需要你”的数量按对话算，和桌面端一致：原生子 Agent 的审批和提问合并到所属对话，同一对话只占一行，有多项时标出待办数量。
- Domo 第二行直接显示 `ActivitySummary.text`，电脑没给文字时写电脑名。有话题时行尾写话题数，折叠箭头在名字右边。
- 归档前先发不带 `stopBackground` 的 `UpdateSession`，由电脑判断后台命令是否还在跑（`BackgroundRunning`，`sessionId` 是命令所在的会话，可能是下级）。用户确认后带上 `stopBackground` 重发。旧版电脑不返回这个错误，直接归档。所有电脑都没有 `sessionManagement` 时不显示“已归档”。
- 状态视图里的对话都是两行：项目头像和 Agent 图标，第二行写项目、分支和电脑，窄了先缩短分支。子对话点开后仍是单行。按项目时对话是单行。
- 选电脑只影响显示。`Computers.shown` 是当前显示的电脑，`Computers.tasks()` 只列出它们上面的对话，父子、派出和分组关系仍按全部电脑算，所以解散分组也会改到没显示的电脑。没显示的电脑有几件要处理用 `Tasks.needsOn()` 算，包括 Domo 自己的。
- 列表末尾留出悬浮按钮的高度，让最后一行能滚到它上面。

Domo 的头像见 `../design/README.md` 的“Domo 头像”：

- 状态取自这一行行尾的状态，不另外判断。看过的出错按闲置显示。收起时，话题里更要紧的状态也算。
- 动作按全局时间播放，相位由会话 ID 错开，所以列表重排、刷新或重建后都接着原来的位置。
- 每一帧由上一次绘制触发，没画出来就停：滚出屏幕、被别的页盖住或 App 进后台时都不再请求新的帧，重新画出来时接着动。
- 上传的图片在读到会话列表后用 `ReadAvatar` 读取，按图片 `id` 存在内存里，不再使用时删掉。没读到时显示默认形象，下次读列表时再读。项目的图片用 `ReadProjectAvatar`（`projectAvatars`），规则相同，没读到时显示字母。

添加项目（`directory_sheet.dart`）从新对话页的项目列表或首页电脑那一行打开：

- 用 `ListDirectory` 浏览，省略路径时从那台电脑的用户目录开始，列出哪些、怎么排由电脑决定，和桌面端一样。`AddProject` 对已经添加过的文件夹返回现有项目，手机直接选中它。
- 读不到时留在原来的文件夹，写明原因，可以接着选。电脑上的权限问题（`PermissionDenied`）单独说明。
- 需要 `sessionManagement` 和 `projectDirectories`（`Computer.browsable`）。基础中继下电脑不开放后者。离线、基础中继和旧版各有说明（`addProjectProblem()`）。弹层开着时恢复了就自动接着读。
- 从首页添加后，打开已选好这个项目的新对话页。

编辑项目从项目的长按菜单打开，协议见 `../protocol/docs/v4.md` 的“项目头像”：

- `UpdateProject` 只带改过的项。`icon` 和 `avatar` 只发一个，恢复默认时都传 `null`。`color` 是以前选过的背景色，不显示也不发。
- 旧版电脑没有 `projectAvatars` 时会忽略 `avatar` 却回答成功，所以不发，只提供名称、图标和表情。连 `displaySettings` 也没有，或电脑离线时，弹层锁住并写明原因。
- 图片在手机上裁成正方形，边长不超过 256、不超过 64 KB：PNG 放得下就用 PNG，否则用 JPEG，透明处填白。小图不放大。

对话列表的状态来自活动摘要（`sessionActivity`），不订阅会话，规则见 `../protocol/docs/v4.md` 的“活动摘要”：

- 用 `Computer.activityOf(id)` 取会话自身的摘要，用 `Computer.waitingIn(id)` 判断它或它的子 Agent 是否在等用户处理。
- 一轮结束后 `Session.background` 还在时归“运行中”，行尾是不动的沙漏，和正在回复的跳动点区分。
- 断线期间保留上次的摘要，界面标出“离线”，列表上面写明是上次同步的。断线前还在进行的改用 `TaskStatus.stale`，不再跳动，也不算“运行中”（`Task.running`）：状态视图里按时间归到最近或更早，委派的任务页里单列“未同步”。重连后要等读到新列表（`Computer.live`）才恢复，只看连接状态会让旧状态先跳动一下。
- 旧版电脑不提供摘要，对话不显示状态，也不计入“需要你”，界面提示升级。
- “需要你”按原生子 Agent 的归属合并待办，嵌套时归到最近的独立对话。弹层分别订阅有待办的会话，每张卡片用自己的会话和请求 ID 作答。即使上级对话还没收到子 Agent 卡片，也能处理。

“需要你”里点一行，在底部弹层里处理：

- 用弹层而不是就地展开：列表会随各台电脑的动静增减和换位，展开的卡片跟着移动容易点错。
- 只在弹层打开期间订阅那个会话，`Conversation.open(limit: 1)` 只取一条，等处理的条目不论多早都会一起给出。收起或进入会话时取消订阅，会话页再按 50 条重新取。这一条不盖掉会话页上次的内容，只把两边都有的条目更新成最新的，断线时进会话页仍看上次的整屏。弹层里有整屏没有的新内容时，最近一轮的状态和时间不更新（`Timeline.refresh`），否则没显示过的回复会被当成看过。
- 处理完的卡片在原处显示结果，仍占原来的高度，别的卡片不移位。都处理完后停 1.5 秒自动收起。
- 弹层没有输入框。会话里写了还没发的话会随提问卡的回答一起发出，卡片下面写明。

新建对话的状态从 `computer.newTask` 取，离开页面后仍保留：

- 没选过的项每次现推，不另外保存。项目取列表里的第一个，和桌面端一致，也可以选“无项目”，这时 `CreateSession` 不带 `projectId`。Agent、模型及其选项、权限和计划模式沿用这台手机上次发出的那套（`LastChoices`），规则见 `../docs/decisions.md` 的“选模型”。
- 创建时带上具体的模型和它的选项。权限没选过时省略，由 Agent 决定。
- 从分组的菜单新建时，建好后用 `UpdateSession` 加入分组。没加成不影响对话。
- 在模型的选择页里点“换 Agent”。Agent 列表在打开页面、点开它和重连时读取，还在检测的等它出结果。不能用的 Agent 列出原因，不能选，点开 Agent 时让电脑重新检测它们。
- 创建途中断线，连上后用同一个请求 ID 核对，不会建出两个。建好后第一条消息转到新会话的输入框，由 `Conversation.sendFirst()` 发出，没发出去也留在那里。
- 照片和文件选好就传，`UploadAttachment` 不需要会话，建好后随第一条消息带上。换电脑时在新的那台重新传。
- 提示都固定在输入区上面，不随内容滚动。小屏或字号很大时，打开键盘后收起输入区的下沿。
- 模型和思考深度用 `model_picker.dart` 选，搭档和话题提议也用它。换模型时保留新模型也有的选项和取值，其余用新模型的默认值。
- 协商到 `favoriteModels` 时，常用模型排在前面，其余收进“其他模型”，在 Agent 详情页勾选。
- 计划模式和各档权限列在一起，和桌面端一致。选它时原来的权限留着，同意方案后由电脑恢复。Agent 不支持时不显示。

搭档由各台电脑保存，规则见 `../docs/decisions.md` 的“搭档”，读写见 `../protocol/docs/v4.md` 的“搭档”（`partners`）：

- 每次连上和换途径时用 `ListPartners` 读取，之后的 `PartnersUpdated` 整体替换 `Computer.partners`。电脑离线或没有 `partners` 时，电脑页不显示这一组。
- 模型和思考深度必须写进配置。新建时填好这台手机上次用的模型和深度，没记过就用默认值。Agent 暂时不能用时读不到模型，保留原来的配置。
- 没存成时留在编辑页，内容不清空，新建的再存仍用同一个 ID。
- 输入框里点 @ 或键入 `@` 列出这台电脑上的搭档，规则见 `../docs/decisions.md` 的“`@` 弹层收起”，由 `mentionAt()` 判断。手机上还不能 `@会话`。@ 在加号菜单里，没有搭档时不显示。对话由其他电脑的 Agent 运行时也能用。
- 选中的搭档记在 `MessageInput.partners`，正文里的 `@名字` 删掉就去掉，和文字一起存草稿、一起随 `SendTurn` 或 `SteerTurn` 发出。新建对话时换电脑带走文字和附件，搭档是原来那台电脑上的，不带。
- 这一轮没有派活的工具时电脑返回 `TurnBusy`，搭档已删除时返回 `NotFound`，都没有送达，输入和 @ 留着，由用户再发。

对话的输入区（`composer.dart`）的规则见 `../docs/decisions.md` 的“手机端”：

- 改过的模型和权限先记在 `Conversation`，随下一条 `SendTurn` 带出，电脑收下后以会话自己的配置为准。没发送就离开对话或打开别的页面时恢复原样，弹层和切到后台不算，写好的内容留着。`SteerTurn` 不能带配置，留到下一轮，正在回复时选择页写明“这一轮结束后才生效”。自动批准单独发 `SetUnattended`，新建时随 `CreateSession.unattended` 带上，建好后恢复为关，不记成上次的选择。
- 附件 ID 用 UUID，按 512 KB 分段用 `UploadAttachment` 上传，断线后从电脑确认的位置接着传。太大的或模型不认的照片（例如 HEIC）先改成 JPEG 或 PNG，其余原样传。
- 带附件的消息发送途中断线，又只连上基础中继时核对不了：保留原请求，换到能传附件的途径后自动核对，用户也可以不等，内容留在输入框里。
- 基础中继不能传附件，也不能新开自动批准。没有协商到 `attachments` 的旧版电脑，点照片或文件时提示升级。
- 没发出的附件只在内存里，App 重启后不保留。

用量明细（`usage_sheet.dart`）的内容、算法和文案与桌面端一致，规则见 `../docs/decisions.md`：

- 请求历史由 `UsageHistory` 用 `ListUsageRequests` 读取，打开明细时才读，读过的留在 `Computer.usageOf`。开着时有新用量、一轮开始或结束、重连后再读，只读到已有的最新一条。
- 没有协商到 `usageHistory` 的旧版电脑只显示上下文和额度。
- 上下文和额度都没有、但有请求记录的 Agent（例如 Grok），用量按钮显示柱状图标。
- 整块图都能点，按手指所在的一列算，也可以左右滑。选中的按记录认，不按位置，有新请求时不变，快被挤出最近 24 次时图停在它那里。`_RequestsState` 里的 `current` 就是选中的 `UsageRecord`。
- 选中那次的说明按最长的一条留高度，换着看时抽屉不跳动。读屏时每一列是一个按钮，读出同样的说明。
- 小屏或大字号放不下时，token 用量改成每项一行，额度的恢复时间换到下一行。

移除电脑只删除手机上的记录。撤销配对的命令只能在电脑本机使用，手机不能撤销自己。

## 电脑设置

从“设置”里点一台电脑。各项保存在那台电脑上，进入页面和重连时按协商到的能力读取。只显示读到的值，点选后立即提交，失败时保留原值并显示原因。

- **改名和图标**（`displaySettings`）只在点“保存”时提交。名称留空恢复系统名称，图标可单独恢复，也能点“恢复默认”同时还原两项。握手、`UpdateDevice` 的回复和其他设备触发的 `DeviceUpdated` 都更新同一份配对信息。离线时显示最后的名称和图标，不能改，隐藏下面这些设置。
- **自动辅助**（`assistSettings`）可分别给自动命名和输入建议选“自动”“指定 Agent 和模型”或“关闭”。指定时用统一模型选择器，只列这台电脑的 Agent，agy、Grok、Cursor 和没列出模型的 Agent 不能选。输入建议还需要 `inputSuggestions`，手机只设置它，建议在桌面输入框里显示。
- **基础说明与提问**只改统一提问卡，需要 `instructionSettings`、`questionCards` 和 `questionBatches`。**网络**里的系统代理需要 `proxySettings`。
- **协作与审批**包括全局委派工具，以及普通对话和 Domo 各自的 Agent 审批（`agentApproval`）。`SetAgentApproval` 要同时传两个值，提交前先重读另一项。
- **Domo 自动整理上下文**（`contextRefresh`）可选 50% 到 95%，每档相差 5 个百分点，100% 表示关闭。电脑上设过的其他比例也会列出。

除名称和图标外，这些设置没有变更推送。要看其他设备的修改，重新进入电脑页即可。

## 用量

从设置的“此设备”进入“用量”。手机和分屏用紧凑布局，宽度达到 680 时展开平板工具栏，达到 1000 时趋势和排行并排。点左上角台数选择汇总的电脑。点缓存卡查看 7 天变化，点指标切换趋势，点排行筛选，点柱子查看时段。进入完整明细、应用隐藏或离开页面即停刷。刷新间隔默认 5 秒，可改成 3、10、30 秒或关闭，也能手动刷新。

- `lib/ui/usage_page.dart` 负责页面生命周期和主题。手机用 WebView，Web 验证版用无同源权限的 iframe。仅加载应用内置的 `assets/usage.html`，不执行配对电脑提供的代码。
- `lib/connection/plugin_panels.dart` 和 `lib/state/usage_hosts.dart` 通过协商好的插件通道读取每台电脑的内置用量插件。每次换连接都重新打开，处理完一条数据再补一条额度。离线、未启用和旧版电脑逐台标明原因，未计入汇总。
- 页面使用与桌面相同的去重和计价逻辑，按手机本地时间汇总。只有手动更新价格才访问 models.dev。仅在本机保存显示选项和手动下载的公开价格，不保存请求记录。

## 反馈

从“设置 → 此设备 → 反馈”打开，对话内的错误提示和连接失败提示旁也提供轻量入口，自动带上错误码、所在页面和 Agent。单向提交到 `https://feedback.tenon.fans`（可用 `--dart-define=TENON_FEEDBACK_URL=...` 覆盖），提交后仅显示“已收到”，不提供回复或历史列表。

- 仅描述必填，可附加最多 8 个图片（PNG/JPEG/WebP，单张 10 MB）、录屏（MP4/MOV/WebM，单个 50 MB，超限时提示剪短）和电脑日志，支持选填联系方式，自动附带版本、系统和连接方式（默认收起，点开可看全部）。大录屏流式上传，不整份读进内存。
- “附带电脑日志”默认勾选，经已有连接发 `ReadLogs`（`logExport`）取目标电脑最近 24 小时的 gzip 日志原样上传，多台电脑时可切换来源，离线或版本较旧时说明取不到且不影响提交；预览日志在后台 isolate 限量解压最后一段。
- 客户端生成 UUID v4 作为提交 ID，先发文字再逐个传附件，重试沿用同一 ID 去重；文字已收到但附件未传完时如实提示，可续传或直接结束。未提交草稿仅保留在内存里，不落盘。

## 外观

在“设置 → 外观”里选，立即生效，只存在这台手机上。

- 颜色按顺序叠加，后面的盖住前面的：各主题共用的颜色、内置主题当前浓淡和深浅的颜色、导入的主题、纯色背景、自选强调色，都在 `TenonColors` 里算。换主题时强调色和背景回到跟随主题，浓淡不变。
- 导入的主题没有浓的一档时固定用淡，“浓淡”不可改。旧版存的深色底调在读取时转换：深蓝转成浓，其余转成淡。
- 背景图片缩到长边不超过 1920 像素，压成 JPEG 存在 App 的支持目录，换成别的背景时删掉。
- 主题文件的格式和桌面端相同，见 `../desktop/README.md` 的“外观和主题文件”。手机不用圆角和字体，只检查写法，导出时也不写。只保留最近导入的一个。
- 自选强调色不改我的消息的底，算法在 `accentTokens`，取自设计稿：按钮上的白字和强调色文字不低于 4.5:1。

## 开发

需要 Flutter 3.50，并与 `protocol` 仓库并排检出。

```sh
flutter pub get
flutter analyze
flutter test
flutter build web
flutter run -d web-server --web-port 8080   # 打开 http://localhost:8080
```

改了 `../design/tokens/` 或 `../design/wall/` 后重新生成颜色和圆角、复制背景压印，加 `--check` 只检查是否过期。需要 Node 24，先在 `../design` 运行 `pnpm install`。平时构建不需要检出 `design`。

```sh
node ../design/build.mjs dart=lib/ui/tokens.gen.dart wall=assets/wall
```

改了 `../design/icons/` 后重新生成线条图标、复制彩色图标：

```sh
node ../design/build.mjs icons-dart=lib/ui/icons.gen.dart objects=assets/objects
node ../design/build.mjs icons-dart=lib/ui/icons.gen.dart objects=assets/objects --check   # 只检查是否过期
```

改了 `../design/domo/` 后重新复制头像，同样可以加 `--check`。增加形象时，还要在 `pubspec.yaml` 的 `assets` 里登记它的目录，Flutter 不会递归查找。

```sh
node ../design/build.mjs domo=assets/domo
```

用量页由相邻的 `plugins/usage` 生成，平时构建直接使用仓库内置资源。改动后在插件仓库运行 `node build-mobile.mjs`，加 `--check` 可核对同步。依赖和记录口径见插件仓的 README。

App 图标以桌面的 `../desktop/build/icon.svg` 为准，改了它以后在 macOS 上重新生成安卓、iOS 和网页版的图标，平时构建不需要检出 `desktop`。网页图标内容变了要在 `app-icon.swift`、`web/manifest.json` 和 `web/index.html` 里一起换文件名，否则已添加到主屏幕的可能不更新。

```sh
swift app-icon.swift ../desktop/build/icon.svg
```

### 网页版

给暂时装不了 App 的用户用，和 App 是同一套代码。布局按窗口大小判断，拖动窗口就能看手机和平板的样子。构建部署用的文件：

```sh
node build-web.mjs   # 输出在 build/web，引擎和字体都在里面，页面不请求第三方
```

- 引擎不能用系统字体（调用系统字体的接口还在实验，Safari 没有）。缺的字按片段从 `fonts/` 下载，中文每片约 26 KB，用到才下。清单跟着 Flutter 版本走，缓存在 `.dart_tool/web-fonts`。等宽字体是 `web/fonts/mono.woff2`。
- HTTPS 页面不能连局域网的 `ws://` 地址，电脑要开启中继，连上后照常尝试 WebRTC 直连。邀请里没有中继时直接说明。用 `http://localhost` 开发时可以直连。
- 配对页默认勾选保存，配对前弹框说明风险，用户同意后才存进浏览器，在公用或别人的设备上可以选“不保存”。没保存时密钥、电脑、草稿和设置都只在内存里，见 `Vault`。同意一次后，这个浏览器新添加的电脑也会保存，移除全部电脑后清空。没保存的配对仍留在电脑的已配对设备里，要在电脑上撤销。
- 保存的内容在 localStorage 里，同一来源的脚本都能读到，不能当作安全存储。所以要用单独的域名部署，`build-web.mjs` 还会在 `index.html` 里写入 CSP，只允许自己的脚本。新增外部接口时要一起改。
- 离线缓存在 `service-worker.js`，只有 `build-web.mjs` 会生成 `sw.js`，开发时没有。打开时先用本地的，新版本在后台下载完，下次打开生效。
- Safari 不能自己识别二维码，用 `scan/` 里的 zxing-wasm。版本由 `mobile_scanner` 指定，升级插件后要核对新文件并改 `build-web.mjs` 里的哈希。
- 同一浏览器开了几个标签页时，一页保存或移除电脑后，其他页会重新载入，避免互相覆盖。
- 背景图片存在 Cache Storage 的 `files` 里，和其他内容一起保存、一起清空。
- 在手机和平板的浏览器里打开，配对前先引导添加到主屏幕。iOS 的浏览器和主屏幕应用不共用数据，反过来做要配对两次。
- `index.html` 用 `viewport-fit=cover` 让页面画到 iPhone 底部横条后面，安全边距由 Flutter 提供。安卓 Chrome 装到主屏幕后不支持，手势条的颜色在安装时由 manifest 决定：写了 `theme_color` 就固定成那个颜色，所以不写，让它跟随系统深浅色。
- 安卓 Chrome 按浏览器历史返回时会多放一段截图动画，所以有 `CloseWatcher` 时用它接管返回手势，不使用浏览器历史，见 `setCanGoBack`。没有时按浏览器历史返回。
- 除 `localhost` 外必须用 HTTPS，否则浏览器不提供加密接口。
- 反馈服务只允许 `https://app.tenon.fans` 跨域提交，见 `../feedback/docs/api.md`。

官方网页版在 `app.tenon.fans`，静态文件放在 vps-hk，Caddy 配置见 [deploy/Caddyfile](deploy/Caddyfile)。每个版本一个目录，切换 `current` 上线，回退时把它指回旧目录：

```sh
V=$(sed -n 's/^const VERSION = "\(.*\)";/\1/p' build/web/sw.js)
COPYFILE_DISABLE=1 tar --no-xattrs -czf - -C build/web . | ssh vps-hk "mkdir -p /srv/tenon-app/$V && tar xzf - --no-same-owner -C /srv/tenon-app/$V && ln -sfn $V /srv/tenon-app/next && mv -T /srv/tenon-app/next /srv/tenon-app/current"
```
- 浏览器不能发 WebSocket ping，连不支持心跳的旧版电脑时，网络悄悄断开发现得比手机上慢。
- 浏览器无法区分信令入口不存在和限流。信令升级失败后仍会尝试一次业务通道，以兼容旧实例。业务通道升级失败后按限流处理，一分钟后再试。原生端收到明确的 429 时直接退避。
- 浏览器不能放弃还没连上的连接，拨号超时后要等浏览器自己结束。手机上会立即关闭。

手机上的密钥存在 iOS Keychain 和 Android Keystore。Android 关闭了系统备份，换手机后需要重新配对。
