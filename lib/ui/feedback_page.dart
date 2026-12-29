import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/feedback_api.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/feedback.dart';
import '../state/feedback_platform.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'choose.dart';
import 'connection_notice.dart';
import 'line_icon.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 单向用户反馈页：描述、图片与录屏、电脑日志（可预览）、联系方式、自动附带信息。
/// 离开页面再回来保留内存草稿，提交后仅显示“已收到”。
class FeedbackPage extends StatefulWidget {
  const FeedbackPage(this.computers, {super.key, this.initial});

  final Computers computers;
  final FeedbackSeed? initial;

  /// 从任意页面或错误提示打开反馈页。若当前在底部弹层内，先收起弹层再打开。
  static void open(
    BuildContext context, {
    Computer? computer,
    String? page,
    String? errorCode,
    String? harness,
  }) {
    final shell = AppShell.maybeOf(context);
    if (shell == null) return;
    final widget = FeedbackPage(
      shell.widget.computers,
      initial: FeedbackSeed(computerId: computer?.host.id, page: page, errorCode: errorCode, harness: harness),
    );
    if (ModalRoute.of(context) is ModalBottomSheetRoute) {
      Navigator.of(context).pop();
      shell.navigator.push(ShellRoute(widget));
      return;
    }
    AppShell.open(context, widget);
  }

  @override
  State<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends State<FeedbackPage> {
  final _package = PackageInfo.fromPlatform();
  late final _text = TextEditingController();
  late final _contact = TextEditingController();

  bool _infoExpanded = false;
  bool _previewingLog = false;
  String? _appVersion;

  FeedbackStore get _store => widget.computers.feedback;

  @override
  void initState() {
    super.initState();
    _store.prepareForOpen(widget.computers, widget.initial, notify: false);
    _text.text = _store.text;
    _contact.text = _store.contact;
    _store.addListener(_syncControllers);
    _package.then((info) {
      if (!mounted) return;
      setState(() => _appVersion = '${info.version} (${info.buildNumber})');
    });
  }

  void _syncControllers() {
    if (_text.text != _store.text) {
      _text.value = TextEditingValue(text: _store.text, selection: TextSelection.collapsed(offset: _store.text.length));
    }
    if (_contact.text != _store.contact) {
      _contact.value = TextEditingValue(
        text: _store.contact,
        selection: TextSelection.collapsed(offset: _store.contact.length),
      );
    }
  }

  @override
  void dispose() {
    _store.removeListener(_syncControllers);
    _text.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<String> _resolveAppVersion() async {
    if (_appVersion case final version?) return version;
    try {
      final info = await _package;
      final formatted = '${info.version} (${info.buildNumber})';
      if (mounted) setState(() => _appVersion = formatted);
      return formatted;
    } on Exception {
      return 'unknown';
    }
  }

  Future<void> _submit({bool textOnly = false}) async {
    final version = await _resolveAppVersion();
    await _store.submit(widget.computers, appVersion: version, textOnly: textOnly);
  }

  Future<void> _pickAttachment() async {
    final strings = Strings.of(context);
    await showActionSheet(context, strings.feedbackAttachmentsPickTitle, [
      SheetItem(
        strings.feedbackPickMedia,
        icon: LineIcons.image,
        onTap: () => _pickWith(FileType.media),
      ),
      SheetItem(
        strings.feedbackPickFile,
        icon: LineIcons.paperclip,
        onTap: () => _pickWith(FileType.any),
      ),
    ]);
  }

  Future<void> _pickWith(FileType type) async {
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(type: type);
    } on Exception {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.feedbackPickFailed)));
      return;
    }
    if (picked.isEmpty) return;
    final issues = await _store.addPickedFiles(picked, widget.computers);
    if (!mounted || issues.isEmpty) return;
    final messages = {
      for (final issue in issues)
        switch (issue.kind) {
          FeedbackPickIssueKind.tooMany => strings.feedbackIssueTooMany,
          FeedbackPickIssueKind.empty => strings.feedbackIssueEmpty(issue.name),
          FeedbackPickIssueKind.unsupportedType => strings.feedbackIssueUnsupported(issue.name),
          FeedbackPickIssueKind.imageTooLarge => strings.feedbackIssueImageTooLarge(issue.name),
          FeedbackPickIssueKind.videoTooLarge => strings.feedbackIssueVideoTooLarge(issue.name),
          FeedbackPickIssueKind.unreadable => strings.feedbackIssueUnreadable(issue.name),
        },
    };
    messenger.showSnackBar(SnackBar(content: Text(messages.join('\n'))));
  }

  Future<void> _pickLogComputer() async {
    final strings = Strings.of(context);
    await choose(
      context,
      strings.feedbackLogSource,
      () {
        final current = _store.selectedComputer(widget.computers);
        return [
          for (final computer in widget.computers.all)
            (
              title: computer.host.name,
              detail: computer.canExportLogs
                  ? computerConnectionState(strings, computer)
                  : computer.status != ConnectionStatus.open
                  ? strings.statusOffline
                  : strings.feedbackLogOld(computer.host.name),
              selected: computer.host.id == current?.host.id,
              danger: false,
              onTap: () => _store.selectLogComputer(computer.host.id),
            ),
        ];
      },
      listenable: Listenable.merge([widget.computers, _store]),
    );
  }

  Future<void> _previewLog(Computer computer) async {
    if (_previewingLog) return;
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _previewingLog = true);
    try {
      final preview = await _store.previewLogs(computer);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        builder: (context) => _LogPreviewSheet(
          computerName: computer.host.name,
          text: preview.text,
          truncated: preview.truncated,
          sizeBytes: preview.sizeBytes,
        ),
      );
    } on UnsupportedError {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.feedbackLogPreviewUnsupported)));
    } on Exception {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.feedbackLogPreviewFailed)));
    } finally {
      if (mounted) setState(() => _previewingLog = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.computers, _store]),
          builder: (context, _) => Column(
            children: [
              PageBar(strings.feedback),
              Expanded(
                child: switch (_store.done) {
                  final outcome? => _receivedView(context, outcome),
                  null => _formView(context),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 提交完成视图：单向收集，只告知“已收到”，没有回复和历史记录。
  Widget _receivedView(BuildContext context, FeedbackOutcome outcome) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final canPop = AppShell.backOf(context) && Navigator.canPop(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        SpaceTokens.space12,
        SpaceTokens.space24,
        SpaceTokens.space12,
        MediaQuery.paddingOf(context).bottom + SpaceTokens.space24,
      ),
      children: [
        Section(
          children: [
            Padding(
              padding: const EdgeInsets.all(SpaceTokens.space24),
              child: Column(
                spacing: SpaceTokens.space12,
                children: [
                  LineIcon(LineIcons.checkCircle, size: 40, color: colors.success),
                  Text(
                    strings.feedbackReceivedTitle,
                    style: context.sizes.page(colors.textPrimary),
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    strings.feedbackReceivedBody,
                    style: context.sizes.ui(colors.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                  if (outcome.partial && outcome.skippedFiles > 0)
                    Text(
                      strings.feedbackReceivedPartial(outcome.skippedFiles),
                      style: context.sizes.meta(colors.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                  if (outcome.logSkipped)
                    Text(
                      strings.feedbackReceivedNoLog,
                      style: context.sizes.meta(colors.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                  const SizedBox(height: SpaceTokens.space8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: SpaceTokens.space12,
                    children: [
                      TextButton(
                        onPressed: _store.startAnother,
                        child: Text(strings.feedbackWriteAnother),
                      ),
                      if (canPop)
                        FilledButton(
                          onPressed: () => Navigator.maybePop(context),
                          child: Text(strings.feedbackDone),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _formView(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final computer = _store.selectedComputer(widget.computers);
    final editable = _store.editable;
    final textLength = _store.text.trim().runes.length;
    final contactLength = _store.contact.trim().runes.length;
    final maxUser = _store.maxUserAttachments(widget.computers);
    final hasAnyAttachments =
        _store.attachments.isNotEmpty || (_store.includeLog && (computer?.canExportLogs ?? false));

    return ListView(
      padding: EdgeInsets.only(
        top: SpaceTokens.space4,
        bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24,
      ),
      children: [
        if (_store.failure case final failure?) _failureBanner(context, failure, hasAnyAttachments: hasAnyAttachments),
        Section(
          title: strings.feedbackDescription,
          trailing: textLength > feedbackMaxTextLength * 0.8
              ? Padding(
                  padding: const EdgeInsets.only(right: SpaceTokens.space12),
                  child: Text(
                    '$textLength / $feedbackMaxTextLength',
                    style: context.sizes.meta(
                      textLength > feedbackMaxTextLength ? colors.error : colors.textTertiary,
                    ),
                  ),
                )
              : null,
          children: [
            TextField(
              controller: _text,
              readOnly: !editable,
              onChanged: _store.setText,
              minLines: 4,
              maxLines: 10,
              style: context.sizes.input(
                context.sizes.body(editable ? colors.textPrimary : colors.textSecondary),
              ),
              decoration: InputDecoration(
                hintText: strings.feedbackDescriptionHint,
                hintMaxLines: 3,
                hintStyle: TextStyle(color: colors.textTertiary),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: SpaceTokens.space16,
                  vertical: SpaceTokens.space12,
                ),
              ),
            ),
          ],
        ),
        Section(
          title: strings.feedbackAttachments,
          divided: true,
          trailing: _store.attachments.isEmpty
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: SpaceTokens.space12),
                  child: Text(
                    '${_store.attachments.length} / $maxUser',
                    style: context.sizes.meta(colors.textTertiary),
                  ),
                ),
          children: [
            for (final item in _store.attachments) _attachmentRow(context, item, editable: editable),
            if (editable && _store.attachments.length < maxUser)
              SettingRow(
                strings.feedbackAttachmentsAdd,
                icon: LineIcons.plus,
                onTap: _pickAttachment,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SpaceTokens.space16,
                SpaceTokens.space8,
                SpaceTokens.space16,
                SpaceTokens.space8,
              ),
              child: Text(
                strings.feedbackAttachmentsLimitHint,
                style: context.sizes.meta(colors.textTertiary),
              ),
            ),
          ],
        ),
        _logSection(context, computer, editable: editable),
        Section(
          title: strings.feedbackContact,
          trailing: contactLength > feedbackMaxContactLength
              ? Padding(
                  padding: const EdgeInsets.only(right: SpaceTokens.space12),
                  child: Text(
                    '$contactLength / $feedbackMaxContactLength',
                    style: context.sizes.meta(colors.error),
                  ),
                )
              : null,
          children: [
            TextField(
              controller: _contact,
              readOnly: !editable,
              onChanged: _store.setContact,
              maxLines: 1,
              textInputAction: TextInputAction.done,
              style: context.sizes.input(context.sizes.ui(editable ? colors.textPrimary : colors.textSecondary)),
              decoration: InputDecoration(
                hintText: strings.feedbackContactHint,
                hintStyle: TextStyle(color: colors.textTertiary),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: SpaceTokens.space16,
                  vertical: SpaceTokens.space12,
                ),
              ),
            ),
          ],
        ),
        _autoInfoSection(context, computer),
        if (_store.progress case final progress?) _progressCard(context, progress),
        Padding(
          padding: const EdgeInsets.fromLTRB(SpaceTokens.space16, SpaceTokens.space4, SpaceTokens.space16, 0),
          child: FilledButton(
            onPressed: _store.canSubmit ? () => _submit() : null,
            child: Text(_store.textSubmitted ? strings.feedbackRetryFiles : strings.feedbackSubmit),
          ),
        ),
      ],
    );
  }

  Widget _failureBanner(BuildContext context, FeedbackFailure failure, {required bool hasAnyAttachments}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final reason = _errorMessage(strings, failure.error);
    final partial = failure.textAlreadyReceived;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(SpaceTokens.space12, 0, SpaceTokens.space12, SpaceTokens.space12),
        padding: const EdgeInsets.fromLTRB(SpaceTokens.space16, SpaceTokens.space12, SpaceTokens.space12, SpaceTokens.space8),
        decoration: BoxDecoration(
          color: partial ? colors.waitingSurface : colors.errorSurface,
          borderRadius: TenonRadius.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpaceTokens.space8,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpaceTokens.space8,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: LineIcon(
                    LineIcons.warningCircle,
                    size: context.sizes.icon,
                    color: partial ? colors.waiting : colors.error,
                  ),
                ),
                Expanded(
                  child: Text(
                    partial
                        ? strings.feedbackPartialFailed(failure.failedFiles, reason)
                        : strings.feedbackFailed(reason),
                    style: context.sizes.meta(colors.textPrimary),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: SpaceTokens.space8,
              children: [
                TextButton(
                  onPressed: _store.submitting ? null : () => _submit(),
                  child: Text(partial ? strings.feedbackRetryFiles : strings.retry),
                ),
                if (partial)
                  TextButton(
                    onPressed: _store.submitting ? null : _store.finishWithoutRemainingFiles,
                    child: Text(strings.feedbackFinishPartial),
                  )
                else if (hasAnyAttachments)
                  TextButton(
                    onPressed: _store.submitting ? null : () => _submit(textOnly: true),
                    child: Text(strings.feedbackSendTextOnly),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _attachmentRow(BuildContext context, FeedbackAttachment item, {required bool editable}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final isImage = item.kind == FeedbackFileKind.image;
    final statusLabel = item.uploaded
        ? strings.feedbackUploaded
        : item.failed
        ? strings.feedbackUploadFailed
        : null;
    final statusColor = item.uploaded ? colors.success : colors.error;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: max(56, context.sizes.rowTall)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SpaceTokens.space16, SpaceTokens.space8, SpaceTokens.space4, SpaceTokens.space8),
        child: Row(
          spacing: SpaceTokens.space12,
          children: [
            ClipRRect(
              borderRadius: TenonRadius.md,
              child: ColoredBox(
                color: colors.field,
                child: SizedBox.square(
                  dimension: 44,
                  child: isImage && item.thumbnailBytes != null
                      ? Image.memory(
                          item.thumbnailBytes!,
                          fit: BoxFit.cover,
                          cacheHeight: 160,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Center(
                            child: LineIcon(LineIcons.image, size: context.sizes.iconToolbar, color: colors.textSecondary),
                          ),
                        )
                      : Center(
                          child: LineIcon(
                            // 没有专用视频图标，复用现有的播放图标表示录屏。
                            isImage ? LineIcons.image : LineIcons.play,
                            size: context.sizes.iconToolbar,
                            color: colors.textSecondary,
                          ),
                        ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.ui(colors.textPrimary),
                  ),
                  Row(
                    spacing: SpaceTokens.space8,
                    children: [
                      Text(formatBytes(item.size), style: context.sizes.meta(colors.textTertiary)),
                      if (statusLabel != null)
                        Text(statusLabel, style: context.sizes.meta(statusColor, weight: FontWeight.w600)),
                    ],
                  ),
                ],
              ),
            ),
            if (editable)
              IconButton(
                tooltip: strings.feedbackRemoveFile(item.name),
                onPressed: () => _store.removeAttachment(item),
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: LineIcon(LineIcons.x, size: context.sizes.icon, color: colors.textTertiary),
              ),
          ],
        ),
      ),
    );
  }

  Widget _logSection(BuildContext context, Computer? computer, {required bool editable}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final messenger = ScaffoldMessenger.of(context);
    final canExport = computer?.canExportLogs ?? false;
    final subtitle = switch (computer) {
      null => strings.feedbackLogNoComputer,
      final target when target.canExportLogs => strings.feedbackLogDesc(target.host.name),
      final target when target.status != ConnectionStatus.open => strings.feedbackLogOffline(target.host.name),
      final target => strings.feedbackLogOld(target.host.name),
    };
    final cached = _store.cachedLog?.computerId == computer?.host.id ? _store.cachedLog : null;
    return Section(
      divided: true,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(SpaceTokens.space16, SpaceTokens.space8, SpaceTokens.space12, SpaceTokens.space8),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpaceTokens.space4,
                  children: [
                    Text(strings.feedbackLogTitle, style: context.sizes.ui(colors.textPrimary)),
                    Text(subtitle, style: context.sizes.meta(colors.textSecondary)),
                  ],
                ),
              ),
              Switch(
                value: _store.includeLog,
                onChanged: editable
                    ? (enabled) {
                        if (!_store.setIncludeLog(enabled, widget.computers)) {
                          messenger.showSnackBar(SnackBar(content: Text(strings.feedbackLogTooManyFiles)));
                        }
                      }
                    : null,
              ),
            ],
          ),
        ),
        if (_store.includeLog && widget.computers.all.length > 1 && computer != null)
          SettingRow(
            strings.feedbackLogSource,
            value: computer.host.name,
            onTap: editable ? _pickLogComputer : null,
          ),
        if (_store.includeLog && canExport && computer != null)
          SettingRow(
            strings.feedbackLogPreview,
            icon: LineIcons.fileText,
            value: _previewingLog ? strings.loadingAssistants : (cached == null ? null : formatBytes(cached.bytes.length)),
            onTap: _previewingLog ? null : () => _previewLog(computer),
          ),
      ],
    );
  }

  Widget _autoInfoSection(BuildContext context, Computer? computer) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final ctx = _store.buildContext(widget.computers);
    final rows = <(String, String)>[
      if (_appVersion case final version?) (strings.feedbackInfoAppVersion, version),
      if (ctx?.daemonVersion case final daemonVersion?) (strings.feedbackInfoDaemonVersion, daemonVersion),
      (strings.feedbackInfoOs, currentOsVersion()),
      if (ctx?.page case final page?) (strings.feedbackInfoPage, strings.feedbackPageName(page)),
      if (computer != null) (strings.feedbackInfoConnection, computerConnectionState(strings, computer)),
      if (ctx?.errorCode case final code?) (strings.feedbackInfoErrorCode, code),
      if (ctx?.harness case final harness?) (strings.feedbackInfoAgent, capitalize(harness)),
    ];
    return Section(
      divided: _infoExpanded,
      children: [
        SettingRow(
          strings.feedbackAutoInfo,
          icon: LineIcons.info,
          expanded: _infoExpanded,
          onTap: () => setState(() => _infoExpanded = !_infoExpanded),
        ),
        if (_infoExpanded)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
            child: Column(
              spacing: SpaceTokens.space8,
              children: [
                for (final (label, value) in rows)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: SpaceTokens.space12,
                    children: [
                      Text(label, style: context.sizes.meta(colors.textTertiary)),
                      Expanded(
                        child: Text(
                          value,
                          textAlign: TextAlign.end,
                          style: context.sizes.meta(colors.textSecondary),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _progressCard(BuildContext context, FeedbackProgress progress) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final label = switch (progress.phase) {
      FeedbackPhase.fetchingLogs => strings.feedbackSubmittingLogs,
      FeedbackPhase.submittingText => strings.feedbackSubmittingText,
      FeedbackPhase.uploadingFile => strings.feedbackUploadingFile(
        progress.fileIndex,
        progress.fileTotal,
        progress.fileName ?? '',
      ),
    };
    final percent = progress.fraction == null ? null : '${(progress.fraction! * 100).round()}%';
    return Section(
      children: [
        Padding(
          padding: const EdgeInsets.all(SpaceTokens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: SpaceTokens.space8,
            children: [
              Row(
                spacing: SpaceTokens.space8,
                children: [
                  Expanded(child: Text(label, style: context.sizes.meta(colors.textSecondary))),
                  if (percent != null) Text(percent, style: context.sizes.meta(colors.textTertiary)),
                ],
              ),
              LinearProgressIndicator(value: progress.fraction, minHeight: 4, borderRadius: TenonRadius.full),
            ],
          ),
        ),
      ],
    );
  }

  String _errorMessage(Strings strings, FeedbackApiException error) {
    if (error.rateLimited) return strings.feedbackErrorRateLimited;
    if (error.tooLarge) return strings.feedbackErrorTooLarge;
    if (error.storageFull) return strings.feedbackErrorStorageFull;
    if (error.invalid) return strings.feedbackErrorInvalid;
    return strings.feedbackErrorNetwork;
  }
}

/// 电脑日志最后一段的只读预览弹层。
class _LogPreviewSheet extends StatelessWidget {
  const _LogPreviewSheet({
    required this.computerName,
    required this.text,
    required this.truncated,
    required this.sizeBytes,
  });

  final String computerName;
  final String text;
  final bool truncated;
  final int sizeBytes;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizeText = formatBytes(sizeBytes);
    final subtitle = truncated ? strings.feedbackLogPreviewTruncated(sizeText) : strings.feedbackLogPreviewNote(sizeText);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SpaceTokens.space16, SpaceTokens.space16, SpaceTokens.space16, SpaceTokens.space12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: SpaceTokens.space12,
          children: [
            Row(
              spacing: SpaceTokens.space8,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        '${strings.feedbackLogPreviewTitle} · $computerName',
                        style: context.sizes.title(colors.textPrimary),
                      ),
                      Text(subtitle, style: context.sizes.meta(colors.textSecondary)),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(strings.feedbackClose),
                ),
              ],
            ),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(SpaceTokens.space12),
                decoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.lg),
                child: text.trim().isEmpty
                    ? Center(child: Text(strings.feedbackLogPreviewEmpty, style: context.sizes.meta(colors.textTertiary)))
                    : SingleChildScrollView(
                        reverse: true,
                        child: SelectableText(
                          text,
                          style: context.sizes.code(colors.textPrimary),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
