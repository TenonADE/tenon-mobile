import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/message_input.dart';
import '../state/model_config.dart';
import '../state/new_task.dart';
import '../state/timeline.dart';
import '../state/uploads.dart';
import '../state/usage.dart';
import 'action_sheet.dart';
import 'agent_picker.dart';
import 'attachment_preview.dart';
import 'background_bar.dart';
import 'card.dart';
import 'choose.dart';
import 'context_hint.dart';
import 'domo_tasks_page.dart';
import 'handoff_hint.dart';
import 'harness_mark.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'mention_field.dart';
import 'model_picker.dart';
import 'queue_tray.dart';
import 'quota_bar.dart';
import 'round_button.dart';
import 'runtime_info.dart';
import 'session_links.dart';
import 'theme.dart';
import 'tokens.gen.dart';
import 'usage_sheet.dart';

/// 输入区里可以改的几项，已有对话和新对话各实现一份。选择页开着时，[changes] 通知后按最新的显示。
abstract class ComposerChoices {
  const ComposerChoices();

  Listenable get changes;

  /// 还没读到、没有能用的，或在没配对的电脑上时为 null。
  Runtime? get runtime;
  String? get remoteName => null;
  SessionConfig get config;
  void configure(SessionConfig config);

  /// 改动什么时候生效，写在选择页的标题旁边。
  String? note(Strings strings) => null;

  bool get showUnattended => true;
  bool get unattended;

  String unattendedHint(Strings strings);

  /// 开关自动批准，现在不能改时为 null。
  Future<void> Function(bool enabled)? get onUnattended;
}

/// 输入区：正文、加号、模型和发送嵌在托盘里，托盘下沿放 [rim]。
class Composer extends StatelessWidget {
  const Composer(
    this.computer,
    this.choices, {
    super.key,
    required this.draft,
    required this.uploads,
    required this.hint,
    required this.sending,
    required this.cramped,
    required this.onSend,
    this.sendLabel,
    this.chat,
    this.task,
    this.stop,
    this.onAgent,
    this.noAgent = '',
    this.locked = false,
    this.background,
    this.contextHint,
    this.rim,
  });

  final Computer computer;
  final ComposerChoices choices;
  final MessageInput draft;
  final Uploads uploads;
  final String hint;

  /// 在等结果，不能改内容，否则分不清哪些已经发出。
  final bool sending;

  /// 横屏手机打开键盘后剩下的高度很少，照片和文件并进按钮那一行，正文少显示几行。
  final bool cramped;

  /// 发送按钮现在做的事，不能发送时返回 null。
  final VoidCallback? Function() onSend;
  final String? sendLabel;
  final Conversation? chat;

  /// 还没建好的对话，这时没有 [chat]。
  final NewTask? task;

  /// 现在要代替发送的停止按钮。
  final Widget? Function()? stop;

  /// 模型选择页标题上的“换 Agent”。
  final VoidCallback? onAgent;

  /// 没有能用的 Agent 时，换 Agent 的按钮上写什么。
  final String noAgent;

  /// 模型现在不能改。
  final bool locked;
  final Widget? background;
  final Widget? contextHint;
  final Widget? rim;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final online = computer.usable;
    final conversation = chat;
    final queued = conversation != null && conversation.box.items.any((item) => !item.direct);
    final view = View.of(context);
    final height = MediaQuery.sizeOf(context).height - view.viewInsets.bottom / view.devicePixelRatio;
    final compact = cramped || queued && height < 320;
    final long = isLongText(draft.text);
    final pending = conversation?.box.items.where((item) => item.sent == null && !item.direct).firstOrNull;
    final issue = online
        ? computer.resourceIssue(draft.mentions) ?? (pending == null ? null : computer.resourceIssue(pending.mentions))
        : null;
    final mentionIssue = issue != null
        ? resourceMessage(strings, issue)
        : online && !draft.supported(computer.client, computer.host.deviceId)
        ? strings.mentionUpgrade
        : null;
    final blocked = !online
        ? (computer.showOffline ? strings.longOffline : null)
        : !uploads.supported
        ? (uploads.ordinary ? strings.attachOrdinary : strings.attachUpgrade)
        : uploads.files.length >= maxUploads
        ? strings.longCount
        : long && utf8.encode(draft.text).length > maxUploadSize
        ? strings.longLimit
        : null;
    void convert() {
      if (!uploads.addText(draft.text, strings.longFile)) return;
      draft.text = draft.names.map((name) => '@$name ').join();
    }

    void queue() {
      if (onSend() != null) conversation!.send(queue: true);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (queued && !compact) QueueTray(conversation, height: height),
        ?contextHint,
        MentionField(
          computer,
          draft,
          key: ObjectKey(conversation),
          enabled: !sending,
          chat: conversation,
          task: task,
          onQueue: conversation?.running == true ? queue : null,
          onSend: onSend,
          builder: (focus, mention, suggestion) => CardBox(
            radius: TenonRadius.xl,
            padding: const EdgeInsets.all(SpaceTokens.space4),
            color: colors['surface.tray'],
            child: Column(
              children: [
                ?background,
                if (conversation?.handoff.runtime != null) HandoffHint(conversation!),
                CardBox(
                  lift: false,
                  child: Column(
                    children: [
                      if (draft.card case final card?) SessionLink(computer, card, draft: draft, locked: sending),
                      if (draft.inline.isNotEmpty && !compact)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: SpaceTokens.space4,
                            children: [
                              for (final ref in draft.inline)
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.7),
                                  child: SessionLink(computer, ref, draft: draft, locked: sending),
                                ),
                            ],
                          ),
                        ),
                      if (uploads.files.isNotEmpty) ...[
                        if (!cramped) _Files(uploads, enabled: !sending),
                        if (online && !uploads.supported)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                uploads.ordinary ? strings.attachOrdinary : strings.attachUpgrade,
                                style: context.sizes.meta(colors.textSecondary),
                              ),
                            ),
                          ),
                      ],
                      ConstrainedBox(
                        // 行高跟随系统字号和正文档位，用 maxLines 限行，不能再用列表行高裁掉第二行。
                        constraints: const BoxConstraints(minHeight: 44),
                        child: TextField(
                          controller: draft,
                          inputFormatters: [
                            TextInputFormatter.withFunction((before, after) {
                              final inserted = pastedText(before, after);
                              if (inserted != null && online && uploads.addText(inserted, strings.longFile)) {
                                return before;
                              }
                              return after;
                            }),
                          ],
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          focusNode: focus,
                          readOnly: sending,
                          minLines: 1,
                          // 单行模式会在粘贴处理之前删掉换行。
                          maxLines: compact || long || queued && view.viewInsets.bottom > 0 ? 2 : 5,
                          style: context.sizes.input(
                            context.sizes.body(sending ? colors.textTertiary : colors.textPrimary),
                          ),
                          decoration: InputDecoration(
                            hintText: switch (draft.card?.kind) {
                              'todo' => strings.todoStartHint,
                              'note' => strings.noteTalkHint,
                              _ => suggestion?.text ?? hint,
                            },
                            hintStyle: TextStyle(color: colors.textTertiary),
                            hintMaxLines: compact || suggestion == null && draft.card == null ? 1 : 2,
                            suffixIcon: suggestion == null
                                ? null
                                : TextButton(
                                    onPressed: suggestion.accept,
                                    child: Text(
                                      strings.insertSuggestion,
                                      maxLines: 1,
                                      style: context.sizes.ui(colors.accent),
                                    ),
                                  ),
                            isDense: true,
                            contentPadding: compact || long
                                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 4)
                                : const EdgeInsets.fromLTRB(16, 12, 16, 8),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                      if (draft.card?.kind == 'note' && !sending && draft.text.trim().isEmpty)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              for (final (label, prompt) in [
                                (strings.noteSummarize, strings.noteSummaryPrompt),
                                if (task == null
                                    ? computer.projects.any(
                                        (p) => p.id == chat?.session?.projectId && p.kind != ProjectKind.scratch,
                                      )
                                    : task!.projectId != null)
                                  (strings.noteApply, strings.noteApplyPrompt),
                                (strings.noteToTodos, strings.noteTodosPrompt),
                              ])
                                TextButton(
                                  onPressed: () {
                                    draft.text = prompt;
                                    focus.requestFocus();
                                  },
                                  child: Text(label, style: context.sizes.meta(colors.link)),
                                ),
                            ],
                          ),
                        ),
                      if (long || mentionIssue != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  long ? blocked ?? strings.longHint : mentionIssue!,
                                  style: context.sizes.meta(colors.textSecondary),
                                ),
                              ),
                              if (online && long && blocked == null && !sending)
                                TextButton(onPressed: convert, child: Text(strings.longConvert)),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                        child: Row(
                          children: [
                            _AddButton(
                              uploads,
                              mentionLabel: computer.all().any((c) => c.todosEnabled)
                                  ? strings.mentionWorkbench
                                  : computer.all().any((c) => c.artifactsEnabled)
                                  ? strings.mentionMenuArtifacts
                                  : hasSessionOrFileLookup(computer)
                                  ? strings.mentionMenu
                                  : strings.mentionPartner,
                              mention: mention,
                              enabled: online && !sending,
                            ),
                            if (compact && queued) QueueTray(conversation),
                            if (cramped && uploads.files.isNotEmpty)
                              Expanded(child: _Files(uploads, enabled: !sending, small: true)),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: choices.runtime == null && onAgent == null
                                    ? null
                                    : _ModelButton(choices, onAgent: onAgent, noAgent: noAgent, enabled: !locked),
                              ),
                            ),
                            stop?.call() ??
                                _RoundAction(
                                  label: sendLabel ?? strings.send,
                                  color: colors.accent,
                                  iconColor: colors.accentText,
                                  onPressed: onSend(),
                                  onLongPress: conversation?.sendMode == SendMode.steer && onSend() != null
                                      ? () => showActionSheet(context, strings.send, [
                                          SheetItem(strings.steer, icon: LineIcons.arrowUp, onTap: onSend()),
                                          SheetItem(strings.queueAction, icon: LineIcons.clock, onTap: queue),
                                        ])
                                      : null,
                                  // 断线时没在发送，连上后才核对。
                                  child: sending && online
                                      ? const Spinner()
                                      : const LineIcon(LineIcons.arrowUp, size: 20),
                                ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                ?rim,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 已有对话的输入区，下沿是权限和用量。
///
/// 键盘打开时收起下沿，给对话多留一行。
class ChatComposer extends StatelessWidget {
  const ChatComposer(
    this.computer,
    this.conversation, {
    super.key,
    required this.session,
    required this.runtime,
    required this.typing,
    required this.cramped,
    required this.onSend,
  });

  final Computer computer;
  final Conversation conversation;

  /// 列表里最新的。
  final Session session;

  /// 对话用的 Agent，还没读到或在没配对的电脑上时为 null。
  final Runtime? runtime;

  /// 键盘开着。
  final bool typing;
  final bool cramped;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return ListenableBuilder(
      listenable: conversation.draft,
      builder: (context, _) {
        final Conversation(:running, :stopping, :sending, :timeline, :draft, :uploads) = conversation;
        final online = computer.usable;
        final choices = _ChatChoices(computer, conversation, session, runtime);
        return Composer(
          computer,
          choices,
          contextHint: session.readOnly ? null : ContextHint(computer, session, conversation),
          background: timeline == null
              ? null
              : Column(
                  children: [
                    BackgroundBar(computer, timeline, session.id, live: conversation.showLive),
                    if (session.topicOf == null && computer.coordinates(session)) UnstartedBar(computer, session),
                  ],
                ),
          draft: draft,
          chat: conversation,
          uploads: uploads,
          hint: computer.showOffline
              ? strings.inputHintOffline
              : timeline?.openBatch != null ||
                    conversation.supportsSkipping &&
                        conversation.sendMode == SendMode.steer &&
                        timeline?.questionToSkip != null
              ? strings.inputHintBatch
              : running && !conversation.steers
              ? strings.inputHintWait
              : running
              ? strings.inputHintRunning
              : strings.inputHint,
          sending: sending,
          cramped: cramped,
          onAgent: conversation.canSwitch
              ? () => chooseAgent(
                  context,
                  computer,
                  id: choices.runtime?.id,
                  remote: choices.remote,
                  onPick: conversation.pickAgent,
                  blocked: conversation.switchSupported ? null : strings.handoffOld,
                )
              : null,
          noAgent: strings.changeAssistant,
          locked: sending,
          onSend: () => online && conversation.canSend ? onSend : null,
          sendLabel: switch (conversation.sendMode) {
            SendMode.send => null,
            SendMode.steer => strings.steer,
            SendMode.queue => strings.queueAction,
          },
          // 没写字时是停止，写了字是发送。
          stop: () =>
              running &&
                  !sending &&
                  (conversation.handoff.runtime != null ||
                      draft.text.isEmpty && uploads.files.isEmpty ||
                      isLongText(draft.text)) &&
                  !conversation.canSend
              ? _RoundAction(
                  label: strings.stop,
                  color: colors.textPrimary,
                  iconColor: colors.raised,
                  onPressed: online && !stopping ? conversation.stop : null,
                  child: stopping && online ? const Spinner() : const LineIcon(LineIcons.stop, size: 20, filled: true),
                )
              : null,
          rim: typing
              ? null
              : LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      const SizedBox(width: 4),
                      // 放不下时用量先省去文字，权限的名称要看得到。
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: constraints.maxWidth - 4 - _UsageButton.minWidth),
                        child: PermissionButton(choices, enabled: !conversation.switching),
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _UsageButton(
                            timeline?.context,
                            runtime,
                            // 有的 Agent 不报告上下文和额度，有请求记录时也要能打开。
                            measured:
                                timeline?.usage != null &&
                                computer.client.supports((features) => features.usageHistory),
                            onPressed: () => UsageSheet.show(context, computer, conversation, session),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// 已有对话的模型和权限随下一条消息生效，自动批准马上生效。
class _ChatChoices extends ComposerChoices {
  const _ChatChoices(this.computer, this.conversation, this.session, this.original);

  final Computer computer;
  final Conversation conversation;
  final Session session;

  final Runtime? original;
  @override
  Runtime? get runtime => conversation.handoff.runtime ?? conversation.runtime ?? original;
  RemoteTarget? get remote => conversation.handoff.runtime == null ? _latest.remote : conversation.handoff.remote;
  @override
  String? get remoteName => remote == null ? null : computer.remoteName(remote!.peerId);

  Session get _latest => computer.sessions?.where((item) => item.id == session.id).firstOrNull ?? session;

  @override
  Listenable get changes => Listenable.merge([conversation, computer]);

  @override
  SessionConfig get config => conversation.configOf(_latest);

  @override
  void configure(SessionConfig config) => conversation.configure(_latest, config);

  @override
  String note(Strings strings) => conversation.running ? strings.permissionNextTurn : strings.permissionNext;

  /// 要交接到新对话时不沿用，这时打开会批准原对话的请求。
  @override
  bool get showUnattended => conversation.handoff.runtime == null || conversation.inPlace;

  @override
  bool get unattended => showUnattended && _latest.unattended == true;

  @override
  String unattendedHint(Strings strings) => strings.unattendedHint;

  @override
  Future<void> Function(bool enabled)? get onUnattended =>
      computer.status == ConnectionStatus.open ? (enabled) => computer.setUnattended(session.id, enabled) : null;
}

/// 停止和发送的圆按钮，不能点时是卡片底色。
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.label,
    required this.color,
    required this.iconColor,
    this.onLongPress,
    required this.onPressed,
    required this.child,
  });

  final String label;
  final Color color;
  final Color iconColor;
  final VoidCallback? onLongPress;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: context.colors.shadow1),
    child: IconButton(
      onPressed: onPressed,
      onLongPress: onLongPress,
      tooltip: label,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: color,
        foregroundColor: iconColor,
        disabledBackgroundColor: context.colors.raised,
        disabledForegroundColor: context.colors.textTertiary,
      ),
      icon: child,
    ),
  );
}

/// 加号：照片、文件和搭档。
class _AddButton extends StatelessWidget {
  const _AddButton(this.uploads, {required this.mentionLabel, required this.mention, required this.enabled});

  final Uploads uploads;
  final String mentionLabel;
  final VoidCallback? mention;
  final bool enabled;

  Future<void> _pick(BuildContext context, FileType type) async {
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void warn(Iterable<String> problems) => messenger.showSnackBar(SnackBar(content: Text(problems.join('\n'))));
    // 旧版电脑和基础中继都收不了，先说明，不让用户白选。
    if (!uploads.supported) return warn([uploads.ordinary ? strings.attachOrdinary : strings.attachUpgrade]);
    final problems = <String>{};
    try {
      for (final picked in await FilePicker.pickFiles(type: type)) {
        final name = picked.name;
        if (uploads.files.length >= maxUploads) {
          problems.add(strings.attachTooMany);
          break;
        }
        try {
          // 太大的不读进来。
          final size = await picked.length() ?? 0;
          final bytes = size > maxUploadSize ? null : await picked.readAsBytes();
          if (bytes == null || bytes.length > maxUploadSize) {
            problems.add(strings.attachTooLarge(name));
          } else if (bytes.isEmpty) {
            problems.add(strings.attachEmpty(name));
          } else {
            uploads.add(UploadFile(name, bytes));
          }
        } on Exception {
          problems.add(strings.attachUnreadable(name));
        }
      }
    } on Exception {
      problems.add(strings.attachPickFailed);
    }
    if (problems.isNotEmpty) warn(problems);
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return IconButton(
      tooltip: strings.composerAdd,
      onPressed: enabled
          ? () => showActionSheet(context, strings.composerAdd, [
              SheetItem(strings.composerPhoto, icon: LineIcons.image, onTap: () => _pick(context, FileType.image)),
              SheetItem(strings.composerFile, icon: LineIcons.paperclip, onTap: () => _pick(context, FileType.any)),
              if (mention case final mention?) SheetItem(mentionLabel, icon: LineIcons.at, onTap: mention),
            ])
          : null,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: context.colors.textSecondary,
      ),
      icon: LineIcon(LineIcons.plus, size: context.sizes.iconToolbar),
    );
  }
}

/// 选好的照片和文件。照片显示缩略图，文件显示名字。
class _Files extends StatelessWidget {
  const _Files(this.uploads, {required this.enabled, this.small = false});

  final Uploads uploads;
  final bool enabled;

  /// 横屏键盘打开时和按钮同高。
  final bool small;

  double get _size => small ? 44 : 60;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: small ? _size : _size + 12,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: small ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 12, 12, 0),
      itemCount: uploads.files.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) => _tile(context, uploads.files[index]),
    ),
  );

  void _preview(BuildContext context, UploadFile file) {
    final pictures = uploads.files.where((item) => item.image).toList();
    openPreview(context, [
      for (final UploadFile(:name, :bytes) in pictures) (name: name, load: () async => bytes),
    ], index: pictures.indexOf(file));
  }

  Widget _tile(BuildContext context, UploadFile file) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final tile = ClipRRect(
      borderRadius: TenonRadius.md,
      child: ColoredBox(
        color: colors.field,
        child: SizedBox(
          width: file.image ? _size : 150,
          height: _size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (file.image)
                Image.memory(
                  file.bytes,
                  fit: BoxFit.cover,
                  cacheHeight: 240,
                  gaplessPlayback: true,
                  opacity: AlwaysStoppedAnimation(file.progress == null ? 1 : 0.5),
                  errorBuilder: (context, _, _) => Center(
                    child: LineIcon(LineIcons.image, size: context.sizes.iconToolbar, color: colors.textSecondary),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 30, 0),
                  child: Row(
                    spacing: 8,
                    children: [
                      LineIcon(LineIcons.fileText, size: context.sizes.iconToolbar, color: colors.textSecondary),
                      Expanded(
                        child: Text(
                          file.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.sizes.meta(colors.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              if (file.failed)
                Semantics(
                  button: true,
                  label: strings.attachFailed(file.name),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: enabled
                        ? () => showActionSheet(context, file.name, [
                            SheetItem(strings.retry, icon: LineIcons.arrowClockwise, onTap: () => uploads.retry(file)),
                            if (file.image)
                              SheetItem(
                                strings.imageView(file.name),
                                icon: LineIcons.eye,
                                onTap: () => _preview(context, file),
                              ),
                            SheetItem(strings.remove, icon: LineIcons.x, onTap: () => uploads.remove(file)),
                          ])
                        : null,
                    child: ColoredBox(
                      color: colors.errorSurface.withValues(alpha: 0.8),
                      child: Center(
                        child: LineIcon(LineIcons.arrowClockwise, size: context.sizes.iconToolbar, color: colors.error),
                      ),
                    ),
                  ),
                )
              else if (file.progress case final progress?)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: LinearProgressIndicator(value: progress, minHeight: 3, backgroundColor: Colors.transparent),
                ),
              // 传失败的在菜单里移除，免得点重试时误点到。
              if (!file.failed && !file.image)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Semantics(
                    button: true,
                    label: strings.composerRemove(file.name),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: enabled ? () => uploads.remove(file) : null,
                      child: SizedBox.square(
                        dimension: 44,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Container(
                            margin: const EdgeInsets.all(4),
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(shape: BoxShape.circle, color: colors['surface.tooltip']),
                            child: LineIcon(LineIcons.x, size: 12, color: colors['text.tooltip']),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!file.image || file.failed) return tile;
    // 横屏方图只有 44，移除按钮单独占位，不覆盖预览热区。
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: strings.imageView(file.name),
          child: GestureDetector(onTap: () => _preview(context, file), child: tile),
        ),
        RoundButton(
          LineIcons.x,
          label: strings.composerRemove(file.name),
          onPressed: enabled ? () => uploads.remove(file) : null,
        ),
      ],
    );
  }
}

/// 现在的模型和思考深度，点开换。放不下时先省去箭头，再省去深度。没有能用的 Agent 时点开是 [onAgent]。
class _ModelButton extends StatelessWidget {
  const _ModelButton(this.choices, {required this.onAgent, required this.noAgent, required this.enabled});

  final ComposerChoices choices;
  final VoidCallback? onAgent;
  final String noAgent;
  final bool enabled;

  static const _gap = 5.0;
  static const _padding = 5.0;
  static const _arrow = 14.0;

  void _choose(BuildContext context) => chooseModel(
    context,
    current: () => switch (choices.runtime) {
      null => null,
      final runtime => (runtime, completeConfig(runtime, choices.config)),
    },
    listenable: choices.changes,
    onChanged: choices.configure,
    options: true,
    note: choices.note(Strings.of(context)),
    onAgent: onAgent,
  );

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final ComposerChoices(:runtime, :config) = choices;
    final model = findModel(runtime, config.modelId ?? runtime?.defaultModelId);
    final option = model?.optionDescriptors.where(isEffort).firstOrNull;
    final label = runtime == null ? noAgent : model?.label ?? config.modelId ?? strings.defaultModel;
    final name = choices.remoteName == null ? label : '$label · ${choices.remoteName}';
    final effort = option == null ? null : optionValue(strings, option, config.options?[option.id]);
    final style = context.sizes.ui(colors.textPrimary);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: '$name${effort ?? ''}', style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final full = painter.width + context.sizes.icon + _padding * 2 + _gap * 2;
        final fits = full <= constraints.maxWidth;
        final arrow = full + _gap + _arrow <= constraints.maxWidth;
        painter.dispose();
        return InkWell(
          borderRadius: TenonRadius.md,
          onTap: !enabled
              ? null
              : runtime == null
              ? onAgent
              : () => _choose(context),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: _padding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: _gap,
              children: [
                HarnessMark(runtime?.harness),
                Flexible(
                  child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                ),
                if (fits && effort != null) Text(effort, style: style.copyWith(color: colors.textTertiary)),
                if (arrow) LineIcon(LineIcons.caretDown, size: _arrow, color: colors.textTertiary),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 现在的权限。开着自动批准时后面多一个图标。
class PermissionButton extends StatelessWidget {
  const PermissionButton(this.choices, {super.key, this.enabled = true});

  final ComposerChoices choices;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final ComposerChoices(:runtime, :config) = choices;
    final mode = runtime == null ? config.permissionMode : modeFor(runtime, config.permissionMode);
    final plan = config.planMode == true;
    final full = !plan && mode == PermissionMode.fullAccess;
    final color = full ? colors.error : colors.textSecondary;
    return Semantics(
      button: true,
      label: strings.permission,
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap: !enabled
            ? null
            : () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
                builder: (_) =>
                    ListenableBuilder(listenable: choices.changes, builder: (_, _) => _PermissionSheet(choices)),
              ),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              LineIcon(
                modeIcon(mode, plan: plan),
                size: context.sizes.icon,
                color: color,
              ),
              Flexible(
                child: Text(
                  plan
                      ? strings.permissionMode('plan')
                      // 没有档位的 Agent 只剩自动批准可选。
                      : mode == null
                      ? strings.permission
                      : modeName(strings, mode),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.ui(color),
                ),
              ),
              if (choices.unattended)
                LineIcon(
                  LineIcons.shieldChecks,
                  size: context.sizes.icon,
                  // 红色旁边不放绿色。
                  color: full ? color : colors.success,
                  semanticLabel: strings.unattended,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 选权限，最下面是自动批准。
class _PermissionSheet extends StatefulWidget {
  const _PermissionSheet(this.choices);

  final ComposerChoices choices;

  @override
  State<_PermissionSheet> createState() => _PermissionSheetState();
}

class _PermissionSheetState extends State<_PermissionSheet> {
  bool _busy = false;
  String? _failure;

  Future<void> _setUnattended(Future<void> Function(bool enabled) change, bool enabled) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    String? failure;
    try {
      await change(enabled);
    } on Exception catch (error) {
      failure = '$error';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final choices = widget.choices;
    final on = choices.unattended;
    final divider = Divider(height: 9, thickness: 1, indent: 20, endIndent: 20, color: colors.borderSubtle);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              [strings.permission, ?choices.note(strings)].join(' · '),
              style: context.sizes.meta(colors.textTertiary, weight: FontWeight.w600),
            ),
          ),
          if (choices.runtime case final runtime?)
            for (final (icon, option) in permissionOptions(strings, runtime, choices.config, onPick: choices.configure))
              OptionRow(option, icon: icon),
          if (choices.showUnattended) divider,
          if (choices.showUnattended)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
                child: Row(
                  spacing: 12,
                  children: [
                    LineIcon(LineIcons.shieldChecks, size: context.sizes.iconToolbar, color: colors.textSecondary),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(strings.unattended, style: context.sizes.ui(colors.textPrimary)),
                          Text(choices.unattendedHint(strings), style: context.sizes.meta(colors.textSecondary)),
                          if (_failure case final failure?)
                            Semantics(
                              liveRegion: true,
                              child: Text(strings.changeFailed(failure), style: context.sizes.meta(colors.error)),
                            ),
                        ],
                      ),
                    ),
                    Switch(
                      value: on,
                      onChanged: switch (choices.onUnattended) {
                        final change? when !_busy => (enabled) => _setUnattended(change, enabled),
                        _ => null,
                      },
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 额度和上下文占用，点开看明细。没有数据的不显示。
class _UsageButton extends StatelessWidget {
  const _UsageButton(this.usage, this.runtime, {required this.measured, required this.onPressed});

  final ContextUsage? usage;
  final Runtime? runtime;

  /// 电脑上有这个对话的请求记录。
  final bool measured;
  final VoidCallback onPressed;

  static const _gap = 5.0;
  static const _padding = 10.0;

  /// 只剩两个图形时的宽度。
  static const minWidth = _padding * 2 + _Dial.size * 2 + _gap * 2 + 4;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final urgent = mostUrgentQuotaWindow(runtime?.quota?.windows ?? const []);
    final window = urgent?.usedRatio == null ? null : urgent;
    if (window == null && usage == null) {
      return measured
          ? IconButton(
              onPressed: onPressed,
              tooltip: strings.usageStatistics,
              icon: LineIcon(LineIcons.chartBar, size: context.sizes.icon, color: colors.textSecondary),
            )
          : const SizedBox(height: 44);
    }
    final style = context.sizes.meta(colors.textSecondary);
    final span = window == null ? null : quotaSpan(strings, window);
    final quota = window == null ? null : formatPercent(window.usedRatio!);
    final occupied = switch (usage) {
      null => null,
      final usage => formatPercent(usage.ratio),
    };
    return InkWell(
      borderRadius: TenonRadius.md,
      onTap: onPressed,
      child: Semantics(
        label: [?span, ?quota, if (occupied != null) '${strings.contextUsage} $occupied'].join(' '),
        button: true,
        excludeSemantics: true,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: _padding),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 依次试：额度的时段和占比、只有占比、只有图形。
              final (first, second) = [(quota == null ? null : '$span $quota', occupied), (quota, occupied)].firstWhere(
                (texts) => _widthOf(context, texts, style) <= constraints.maxWidth,
                orElse: () => (null, null),
              );
              return Row(
                mainAxisSize: MainAxisSize.min,
                spacing: _gap,
                children: [
                  if (window != null) ...[_Dial(window.usedRatio!), if (first != null) Text(first, style: style)],
                  if (window != null && usage != null) const SizedBox(width: 4),
                  if (usage case final usage?) ...[
                    _Dial(usage.ratio, pie: true),
                    if (second != null) Text(second, style: style),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static double _widthOf(BuildContext context, (String?, String?) texts, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
        text: '${texts.$1 ?? ''}${texts.$2 ?? ''}',
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    // 两个图形、中间的空和各处间隔。
    return width + _Dial.size * 2 + 4 + _gap * 4;
  }
}

/// 占比图形，圆环是额度，扇形是上下文。
class _Dial extends StatelessWidget {
  const _Dial(this.ratio, {this.pie = false});

  final num ratio;
  final bool pie;

  static const size = 14.0;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(size),
    painter: _DialPainter(ratio.clamp(0, 1).toDouble(), quotaColor(context.colors, ratio), pie: pie),
  );
}

class _DialPainter extends CustomPainter {
  const _DialPainter(this.ratio, this.color, {required this.pie});

  final double ratio;
  final Color color;
  final bool pie;

  static const _stroke = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final area = (Offset.zero & size).deflate(pie ? 0 : _stroke / 2);
    final paint = Paint()
      ..style = pie ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = _stroke;
    canvas
      ..drawOval(area, paint..color = color.withValues(alpha: 0.25))
      ..drawArc(area, -pi / 2, 2 * pi * ratio, pie, paint..color = color);
  }

  @override
  bool shouldRepaint(_DialPainter old) => old.ratio != ratio || old.color != color || old.pie != pie;
}
