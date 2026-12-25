# mobile

Tenon 的手机客户端，Flutter 编写，直连电脑上的 daemon，直连不通时走用户自建的 relay，再尽量换成 WebRTC 直连。协议类型和加密握手来自 `../protocol/dart`，不在这里重写。

底部有对话、需要你、设置三个页签。界面上“任务”只指 Domo 派出去的事，其余都叫对话。现在能配对和移除电脑、断线自动重连、在直连、WebRTC 和 relay 之间切换、按文件夹或活动查看各台电脑上的对话，置顶、稍后提醒、分组、改名、归档和恢复，查看 Domo 派出的任务，改项目的名称和头像，新建对话，在“需要你”里直接审批、回答和处理派活授权，进入会话看消息、发消息、插话和停止，处理审批、提问、话题的提问卡和派活授权。助手自带的子助手可以点开查看，只能处理它的审批和提问，不能发消息。

## 目录

| 路径 | 内容 |
| --- | --- |
| `lib/connection/dial.dart` | 同时连接多个地址和 relay，完成加密握手，返回一条 `Link`，失败时给出原因 |
| `lib/connection/webrtc.dart` | 经 relay 协商 WebRTC 直连，在 DataChannel 上分片收发，返回一条 `Link` |
| `lib/connection/connection.dart` | 一条连接：`Hello`/`Welcome`、请求与响应匹配、心跳 |
| `lib/connection/daemon_client.dart` | 一台电脑的业务连接：各条途径的拨号和重试、换到更优的途径、会话订阅 |
| `lib/connection/identity.dart` | 这台手机的长期身份 |
| `lib/state/vault.dart` | 身份、已配对电脑、草稿、看过的结果、显示设置和外观的保存 |
| `lib/state/drafts.dart` | 各台电脑上没发出的草稿，改动后自动写到磁盘 |
| `lib/state/computers.dart` | 已配对的全部电脑，负责配对和移除，以及跨电脑的项目分组和对话分组改名和解散 |
| `lib/state/computer.dart` | 一台电脑的连接状态、项目、会话列表和活动摘要 |
| `lib/state/needs_you.dart` | 所有电脑上等用户处理的会话 |
| `lib/state/tasks.dart` | 各台电脑上的对话在某一刻的归类：Domo、置顶、稍后提醒、项目、两种分组、活动分区、父子层级，以及 Domo 派出的任务 |
| `lib/state/seen.dart` | 在这台手机上看过的结果 |
| `lib/state/view_settings.dart` | 对话页的视图、最近范围和收起的内容 |
| `lib/state/appearance.dart` | 这台手机上的外观：深浅、深色底调、字号、主题、强调色和背景 |
| `lib/state/picture.dart` | 读出用户选的图片，缩小并压成 JPEG；项目头像的裁剪和压缩 |
| `lib/state/local_file.dart` | App 自己目录里的文件，现在只有背景图片。网页版不保存 |
| `lib/state/timeline.dart` | 一个会话的条目，由最近一段快照、事件和往前翻的页得出，负责合并和去重 |
| `lib/state/conversation.dart` | 一个会话的输入内容，以及往前翻页、发送、插话、停止和断线后的核对 |
| `lib/state/new_task.dart` | 在一台电脑上新建对话：第一条消息、默认选择、创建和断线后的核对 |
| `lib/state/reply.dart` | 对一条审批、提问或派活授权的填写内容、提交和断线后的核对 |
| `lib/state/batch_draft.dart` | 提问卡填到一半的回答 |
| `lib/ui/home_page.dart` | 悬浮的底栏、三个页签和角标。三页在 `sessions_page.dart`、`needs_you_page.dart`、`settings_page.dart` |
| `lib/ui/new_task_page.dart` | 新建对话页：第一条消息，选电脑、项目、助手、模型及其选项、权限和计划模式 |
| `lib/ui/task_row.dart` | 按文件夹时的单行：缩进、箭头、连线和行尾状态 |
| `lib/ui/tall_row.dart` | 带头像的两行，有大小两档：Domo 和搜索结果用大的，活动视图、稍后提醒、更早、“需要你”和 Domo 派出的任务用小的 |
| `lib/ui/domo_tasks_page.dart` | Domo 派出的任务和状态，以及 Domo 会话页顶栏里的入口 |
| `lib/ui/project_face.dart` | 项目的头像和单行列表里的项目图标，自动分配的颜色和字母在这里算 |
| `lib/ui/glass.dart` | 悬浮的玻璃底，以及列表在它下面逐渐隐去 |
| `lib/ui/domo_avatar.dart` | Domo 的头像：内置形象的动画，以及上传的图片。形象、底色和动作的计算在 `avatar_set.dart` |
| `lib/ui/project_sheet.dart` | 编辑项目的底部弹层：名称、四种头像和背景色 |
| `lib/ui/task_menus.dart` | 长按对话、分组和项目的菜单，左滑的操作。底部菜单在 `action_sheet.dart`，提醒时间在 `snooze.dart` |
| `lib/ui/session_list_page.dart` | 搜索页和已归档页 |
| `lib/ui/needs_you_sheet.dart` | 从“需要你”点开的底部弹层，用会话里的卡片处理一个会话的事 |
| `lib/ui/session_page.dart` | 会话页：悬浮的顶栏、消息流、输入栏 |
| `lib/ui/wall.dart` | 会话页的背景 |
| `lib/ui/reply_card.dart` | 背景上的卡片，一张可以分成几行画 |
| `lib/ui/timeline_view.dart` | 消息流的滚动：在底部时跟随，上翻后不动，离开头不到一屏时取更早一页 |
| `lib/ui/item_rows.dart` | 每种条目怎么显示。工具调用在 `step_rows.dart`，审批和派活授权在 `request_rows.dart`，话题的提议和交回在 `topic_rows.dart`，派出的任务在 `delegation_brief.dart`，提问和 MCP 表单、链接在 `question_card.dart`，提问卡在 `question_batch_card.dart` |
| `lib/ui/appearance_page.dart` | 设置 → 外观。取色在 `color_sheet.dart`，主题文件的校验和导出在 `theme_file.dart` |
| `lib/ui/theme.dart` | 主题：按外观设置算出颜色、字号和尺寸，接到 Flutter。组件用 `context.colors` 和 `context.sizes` 取，不写数值 |
| `lib/ui/place_icon.dart` | 电脑和项目的图标，以及内置图标的名字。界面图标都取自 `phosphoricons_flutter`，官方的 `phosphor_flutter` 停更且在 Flutter 3.50 上编译不过 |
| `lib/ui/tokens.gen.dart` | 由 `../design`（`tenon-design` 仓库）的设计 token 生成，提交进仓库，不要手改 |
| `lib/ui/` 其余文件 | 其他页面和共用组件 |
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

## 直连、WebRTC 和 relay

协议规则见 `../protocol/docs/connection.md` 的“经 relay 连接”“WebRTC 直连”“更新主机地址”和 `../relay/docs/protocol.md`。途径由 `Transport` 列出，越靠前越优先。

- 直连和 relay 同时拨，各按自己的间隔重试。先完成加密握手和 `Hello`/`Welcome` 的先用。先用上直连时放弃 relay。
- 先用上 relay 时，直连继续拨，失败后隔 30 秒、1 分钟、2 分钟、5 分钟重试。App 回到前台、手机换了网络或电脑换了地址时立即试一次。
- 换途径只在 `DaemonClient._adopt()`：新请求和订阅立即转到新连接，订阅从处理到的位置接上。旧连接等在途的请求都有结果后关闭，提前断开时用原来的请求 ID 在新连接上重发。界面状态保持已连接，`onStatus` 会再次以 `open` 调用，用来重读按连接订阅的列表。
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

用上 relay 且电脑支持 `directChannel` 时，在后台协商 WebRTC，成功后换过去，relay 随后断开。

- 先给直连 2 秒，没连上再协商。失败后隔 30 秒、1 分钟、2 分钟、5 分钟重试。回到前台立即试一次，手机换了网络或电脑换了地址时重新协商。直连照常重试，成功时换到直连，放弃在建的协商。
- 电脑回答不支持（`PeerUnsupported`）、加载不了（`DirectChannelUnavailable`），或手机自己加载不了时不再试，直到重新连上。
- STUN 同时用 relay 的主机名和它的公网地址（`stunAddress`，随 relay 一起推送和保存），端口固定为 UDP 3478。没有公网地址时只用主机名，两者相同时只传一个。只有公网地址变化时不重拨，下次协商用新的。
- 最多收集 3 秒，30 秒没打开就放弃。STUN 不通时仍会用本机地址试，打不通就继续用 relay。
- WebRTC 断开后，直连和 relay 立即同时拨。用上不满 1 分钟就断的，下次协商按上面的间隔继续拉长，避免来回切换。
- 发送缓冲满 256 KiB 时暂停。收到不合规的分片就关闭。
- 切换、断开、移除电脑、取代和超时都由 `webrtc.dart` 的 `close()` 释放 PeerConnection 和 DataChannel。
- offer、answer 和候选地址含内外网地址，不显示，也不写日志。库的报错可能带有这些内容，只转成固定的失败原因。
- 测试用 `test/fake_peer.dart` 代替 `flutter_webrtc`，超时和重试用假时钟。

原生端：

- 只用 DataChannel，不申请相机和麦克风权限。Android 需要 `ACCESS_NETWORK_STATE`，`flutter_webrtc` 的音频依赖带来的蓝牙和音频设置权限已在 `AndroidManifest.xml` 里去掉。
- iOS 用 Swift Package Manager 集成，不需要 Podfile。局域网打洞沿用已有的本地网络权限说明。
- 第三方许可证见 [NOTICE](NOTICE)。

### 配对

配对时直连和 relay 也同时拨，但逐个握手，因为邀请只能用一次。电脑收到首包就算用掉邀请，答复丢失后再试会得到“已用过”，这时改用手机的身份连一次，能连上就算配对成功。

## 心跳

断线靠心跳发现（`heartbeat`），规则见 `../protocol/docs/compatibility.md` 的“心跳”：每 15 秒发 `Ping`，45 秒没收到任何消息就重连。App 切到后台停掉计时，这时完成的连接也不计时，回来立即发 `Ping`，10 秒没有回音就重连。旧版电脑不支持时仍用 WebSocket 自带的 ping。

## 会话

会话页的状态从 `computer.conversation(sessionId)` 取，离开页面后仍保留，重新配对同一台电脑也不丢。增量只通知 `Timeline` 里对应的那一行，不重建整个列表。

消息流的样式：

- 一轮回复是一张卡片，不属于任何一轮的说明跟着上一轮。交回主对话的话题结论、插件唤醒这类新来的消息单独一张，等用户处理的事也各是一张。列表按行排版，每行画卡片的一段（`ReplyCard` 的 `first`、`last`）。我的消息和换助手的分界不在卡片里。
- 插件、其他对话和派出的任务发来的消息（`origin`），以及主对话写的话题第一句（`replyFrom`），都不画成我的消息，写明来自谁。查不到名字时只写类别，不显示 ID。
- 回复里的 `tenon://delegation/<ID>` 和 `tenon://session/<ID>` 显示成带标题和状态的标签（`chat_link.dart`），点击打开。派出的任务在当前对话里找，对话在全部电脑的列表里找，找不到时只显示文字。结论、回执和来信是其他对话写的原文（`MarkdownText.foreign`），里面派出的任务的 ID 在这里可能指到别的任务，只显示文字。标签的点击范围由 `ChatLinkTaps` 扩大到 44，不影响排版。
- 从一个对话打开另一个用 `SessionPage.open`，已经在下面某一页开着时退回那一页。
- 内容从悬浮的顶栏下面穿过。顶栏高度由 `TimelineView.inset` 传入，定位和“在不在画面里”都从它下面算起。
- 话题和派出的任务是带圆图标开头的卡片（`brief.dart`），点开头打开对应的对话。对话不在列表里时不能点，电脑没和手机配对时写明原因。结论太长时先收起一部分。
- 话题交回写明主对话是否已收到（`deliveredToTurnId`）。同一话题有新的一次交回后，旧的只留开头。
- 话题提议可以选助手和模型再开始（`OpenTopic`，`topics`），没选时沿用主对话，权限不高于主对话（`topicConfig`，和桌面端一致）。旧版电脑只列出提议。
- 话题建好而第一句没发出去（`firstMessageStatus`）时可以重发，还没确认送达时只写明，不能重发。
- 橙色只表示等用户处理，红色只表示失败，选中用强调色。

状态只写确实知道的：

- 命令等用户批准时写“等待批准”，批准后才转圈和计时，用时不算等待（`Timeline.awaiting`、`startOf`）。
- 一轮结束而 `Session.background` 还在时，消息流末尾写明后台还在跑，不和正在处理混用。
- `Conversation.live` 说明内容是不是最新的。断线后到补齐 `Subscribed.highWater` 之前为 false，这时不转圈、不计时，写明是上次同步的状态。各行从 `RequestScope.live` 取。
- 提问带着 `submission` 表示已提交、助手还没确认。没送达就结束时留下用户写的内容，不当成已回答，也不自动重发。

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

- 被拒绝、断线或重新配对都不丢，卡片处理完才清掉。助手没收到消息、卡片恢复等待时，把交上去的回答填回来，离开会话期间恢复的在重新打开时填。
- 手机没有待发队列。助手不支持插话时，运行中作答会被拒绝并说明原因，回答留在卡上，等这一轮结束再发。
- 一题没答时按普通消息发送，电脑会把卡片记为已跳过。

## 对话页

规则见 `../docs/decisions.md` 的“侧栏”，读写见 `../protocol/docs/v4.md` 的“置顶、稍后提醒和分组”（`sessionOrganization`）。每次列表或摘要变化时由 `Tasks` 整体重新归类，两种视图和“需要你”共用结果。

- 旧版电脑没有 `sessionOrganization` 时只提供全局置顶，用 `pinned` 读写，不显示稍后提醒和分组。电脑离线时对话和分组不弹菜单，也不能左滑；项目的菜单只剩编辑，点开后写明原因。
- 电脑不通知提醒到期。首页每分钟重新归类一次，有提醒先到期就提前，回到前台时立即归类。
- 看过到期的对话并返回后，`Computer.leave()` 清除提醒。没清成时仍算到期，下次看过再清。
- “未读”和“出错还没看过”由手机自己判断：App 在前台、会话页在最上面、停在末尾，而且手里的内容正好到摘要说的这一步时，记下最近一轮的状态和时间（`SessionPage`），之后有一项不同就是新的。摘要和消息流分开推送，摘要常常先到，所以用 `Timeline.matches()` 对最近一轮的状态和起止时间，不看连接状态。第一次读到一台电脑的列表时，已有的都算看过。只记在这台手机上，在电脑上看过的不会同步过来。
- 子对话要用户处理时单独进“需要你”，上级留在自己的分区，收起时行尾标出来。提醒中的上级提前回来。子助手出错由上级处理，不计入“需要你”。
- Domo 派出的任务（`Task.behind`，隔着几层或从话题里派出的也算）不在两种视图里，也不挂在上一层对话下面，每个都列在 `Task.sent`，从 Domo 会话页的顶栏进去看。置顶后才出现在列表里，也才有稍后提醒和分组。要用户处理和出错还没看过的照常计入“需要你”，写明由谁派出。
- 派出的任务从会话列表得出，不读插件的任务清单。清单里还没变成会话的事，以及没和手机配对的电脑上的任务，手机看不到。
- 两种分组都可以跨电脑，活动视图里不显示。改名和解散发给每一台已连接的电脑。读到的名字不同时显示 `updatedAt` 最新的，并改正其余电脑。
- 对话分组放在哪一层由 `Tasks` 按全部成员算，置顶和提醒中的也算。成员不在一起时，各项目分别列出自己的。
- 能不能加入分组由手机检查（`Tasks.accepts()`），电脑不拒绝。同一仓库的几个 worktree 算一个项目，同一台电脑的“无项目”也算一个。从分组新建时换到不符合的项目，写明不会加入。
- 项目离开项目分组或分组解散前，先让 `Tasks.leaving()` 列出的对话退出跨项目的对话分组，全部成功后才改项目。离线电脑上的对话改不了，不计入件数。
- Domo 是绑定了协调插件的会话，或带着话题的会话。它自己要处理的事只标在自己那一行和“对话”页签的角标，不列进“需要你”，也不计入“N 件需要你”。它的话题、子助手和派出的任务照常计入。
- “需要你”的数量和页签角标都按对话算，和桌面端一致：一个对话有几件要处理也只算一个，子助手单独算。
- Domo 第二行直接显示 `ActivitySummary.text`，电脑没给文字时写电脑名。有话题时行尾写话题数，折叠箭头在名字右边。
- 归档前先发不带 `stopBackground` 的 `UpdateSession`，由电脑判断后台命令是否还在跑（`BackgroundRunning`，`sessionId` 是命令所在的会话，可能是下级）。用户确认后带上 `stopBackground` 重发。旧版电脑不返回这个错误，直接归档。所有电脑都没有 `sessionManagement` 时不显示“已归档”。
- 活动视图是灰底上的卡片，对话都是两行：项目头像和助手图标，第二行写项目、分支和电脑，窄了先缩短分支。子对话点开后仍是单行。按文件夹是整片底色，对话是单行。
- 列表从悬浮的底栏下面穿过，各页自己在末尾留空。底栏的高度含在 `MediaQuery.paddingOf(context).bottom` 里。

Domo 的头像见 `../design/README.md` 的“Domo 头像”：

- 状态取自这一行行尾的状态，不另外判断。看过的出错按闲置显示。收起时，话题里更要紧的状态也算。
- 动作按全局时间播放，相位由会话 ID 错开，所以列表重排、刷新或重建后都接着原来的位置。
- 每一帧由上一次绘制触发，没画出来就停：滚出屏幕、切到别的页签或 App 进后台时都不再请求新的帧，重新画出来时接着动。
- 上传的图片在读到会话列表后用 `ReadAvatar` 读取，按图片 `id` 存在内存里，不再使用时删掉。没读到时显示默认形象，下次读列表时再读。项目的图片用 `ReadProjectAvatar`（`projectAvatars`），规则相同，没读到时显示字母。

编辑项目从项目的长按菜单打开，协议见 `../protocol/docs/v4.md` 的“项目头像”：

- `UpdateProject` 只带改过的项。`icon` 和 `avatar` 只发一个，换种类时不带 `color`。恢复默认时三项都传 `null`。
- 旧版电脑没有 `projectAvatars` 时会忽略 `avatar` 和 `color` 却回答成功，所以不发，只提供名称、图标和表情。连 `displaySettings` 也没有，或电脑离线时，弹层锁住并写明原因。
- 图片在手机上裁成正方形，边长不超过 256、不超过 64 KB：PNG 放得下就用 PNG，否则用 JPEG，透明处填白。小图不放大。

对话列表的状态来自活动摘要（`sessionActivity`），不订阅会话，规则见 `../protocol/docs/v4.md` 的“活动摘要”：

- 用 `Computer.activityOf(id)` 取会话自身的摘要，用 `Computer.waitingIn(id)` 判断它或它的子助手是否在等用户处理。
- 一轮结束后 `Session.background` 还在时归“运行中”，行尾是不动的沙漏，和正在回复的跳动点区分。
- 断线期间保留上次的摘要，界面标出“离线”，列表上面写明是上次同步的。断线前还在进行的改用 `TaskStatus.stale`，不再跳动，也不算“运行中”（`Task.running`）：活动视图里按时间归到最近或更早，派出的任务页里单列“未同步”。重连后要等读到新列表（`Computer.live`）才恢复，只看连接状态会让旧状态先跳动一下。
- 旧版电脑不提供摘要，对话不显示状态，也不计入“需要你”，界面提示升级。
- “需要你”把子助手单独列出，直接处理它的会话。助手没给子助手任务文字时，上级会话里要等子助手结束才有它那一行。子助手没有自己的名字，一个对话有多个时按开始的先后编号。

“需要你”里点一行，在底部弹层里处理：

- 用弹层而不是就地展开：列表会随各台电脑的动静增减和换位，展开的卡片跟着移动容易点错。
- 只在弹层打开期间订阅那个会话，`Conversation.open(limit: 1)` 只取一条，等处理的条目不论多早都会一起给出。收起或进入会话时取消订阅，会话页再按 50 条重新取。这一条不盖掉会话页上次的内容，只把两边都有的条目更新成最新的，断线时进会话页仍看上次的整屏。弹层里有整屏没有的新内容时，最近一轮的状态和时间不更新（`Timeline.refresh`），否则没显示过的回复会被当成看过。
- 处理完的卡片在原处显示结果，仍占原来的高度，别的卡片不移位。都处理完后停 1.5 秒自动收起。
- 弹层没有输入框。会话里写了还没发的话会随提问卡的回答一起发出，卡片下面写明。

新建对话的状态从 `computer.newTask` 取，离开页面后仍保留：

- 没选过的项每次现推，不另外保存。项目取列表里的第一个，和桌面端一致。助手、模型及其选项、权限和计划模式取用户在这个项目里最近新建的对话（派出的任务、话题和在其他电脑上运行的不算），没有就用第一个可用的助手和它报告的默认值。
- 上次的权限比助手的默认值更高时不沿用，回到默认，要用得重新选。助手没报告默认值时，只沿用“每一步都问我”。
- 创建时只带用户选过的项，省略的由助手决定。
- 从分组的菜单新建时，建好后用 `UpdateSession` 加入分组。没加成不影响对话。
- 助手列表在打开页面、点开助手和重连时读取，还在检测的等它出结果。不能用的助手列出原因，不能选，点开助手时让电脑重新检测它们。
- 创建途中断线，连上后用同一个请求 ID 核对，不会建出两个。建好后第一条消息转到新会话的输入框，由 `Conversation.sendFirst()` 发出，没发出去也留在那里。
- 思考深度等模型选项只在选了具体模型后显示，协议要求选项和模型一起指定。换模型时保留新模型也有的选项和取值。
- 计划模式和各档权限列在一起，和桌面端一致。选它时原来的权限留着，同意方案后由电脑恢复。助手不支持时不显示。

移除电脑只删除手机上的记录。撤销配对的命令只能在电脑本机使用，手机不能撤销自己。

## 外观

在“设置 → 外观”里选，立即生效，只存在这台手机上。

- 颜色按顺序叠加，后面的盖住前面的：深浅和深色底调、内置主题、导入的主题、纯色背景、自选强调色，都在 `TenonColors` 里算。换主题时强调色和背景回到跟随主题。
- 背景图片缩到长边不超过 1920 像素，压成 JPEG 存在 App 的支持目录，换成别的背景时删掉。
- 主题文件的格式和桌面端相同，见 `../desktop/README.md` 的“外观和主题文件”。手机不用圆角和字体，只检查写法，导出时也不写。只保留最近导入的一个。
- 自选强调色的算法在 `accentTokens`，取自设计稿：按钮上的白字和强调色文字不低于 4.5:1。

## 开发

需要 Flutter 3.50，并与 `protocol` 仓库并排检出。

```sh
flutter pub get
flutter analyze
flutter test
flutter build web
flutter run -d web-server --web-port 8080   # 打开 http://localhost:8080
```

改了 `../design/tokens/` 后重新生成颜色和圆角，加 `--check` 只检查是否过期。需要 Node 24，先在 `../design` 运行 `pnpm install`。平时构建不需要检出 `design`。

```sh
node ../design/build.mjs dart=lib/ui/tokens.gen.dart
```

改了 `../design/domo/` 后重新复制头像，同样可以加 `--check`。增加形象时，还要在 `pubspec.yaml` 的 `assets` 里登记它的目录，Flutter 不会递归查找。

```sh
node ../design/build.mjs domo=assets/domo
```

网页版只用于开发验证，不发布：

- 密钥和已配对电脑存在浏览器的 localStorage 里，同一来源的脚本都能读到，不能当作安全存储。
- 只能用 `localhost` 打开，其他 `http` 地址下浏览器不提供加密接口。
- 浏览器不能发 WebSocket ping，连不支持心跳的旧版电脑时，网络悄悄断开发现得比手机上慢。
- 浏览器分不清 relay 限流和连不上，两种都隔 1 分钟再试，所以 relay 重启后恢复得比手机上慢。
- 浏览器不能放弃还没连上的连接，拨号超时后要等浏览器自己结束。手机上会立即关闭。

手机上的密钥存在 iOS Keychain 和 Android Keystore。Android 关闭了系统备份，换手机后需要重新配对。
