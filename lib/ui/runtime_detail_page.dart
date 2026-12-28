import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/model_config.dart';
import 'harness_mark.dart';
import 'line_icon.dart';
import 'model_picker.dart';
import 'quota_bar.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// Agent 详情页（第 3 级）：身份与探测、额度窗口与刷新、程序更新、可用模型。
class RuntimeDetailPage extends StatefulWidget {
  const RuntimeDetailPage(this.computer, this.runtimeId, {super.key, this.initialRuntime});

  final Computer computer;
  final String runtimeId;
  final Runtime? initialRuntime;

  @override
  State<RuntimeDetailPage> createState() => _RuntimeDetailPageState();
}

enum _BusyAction { redetect, quota, checkUpdate, update }

class _RuntimeDetailPageState extends State<RuntimeDetailPage> {
  _BusyAction? _busy;
  RuntimeUpdateInfo? _updateInfo;
  String? _updatedNotice;
  String? _updateError;
  bool _showUpdateError = true;

  Runtime? get _runtime => widget.computer.runtimeById(widget.runtimeId) ?? widget.initialRuntime;

  Future<void> _redetect() async {
    if (_busy != null) return;
    setState(() => _busy = _BusyAction.redetect);
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.computer.refreshRuntime(widget.runtimeId);
    } on Exception catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.refreshFailed('$error'))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _refreshQuota() async {
    if (_busy != null) return;
    setState(() => _busy = _BusyAction.quota);
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.computer.refreshQuota(widget.runtimeId);
    } on Exception catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.runtimeRefreshQuotaFailed('$error'))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _checkUpdate() async {
    if (_busy != null) return;
    setState(() {
      _busy = _BusyAction.checkUpdate;
      _updateError = null;
      _updatedNotice = null;
    });
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final info = await widget.computer.checkRuntimeUpdate(widget.runtimeId);
      if (mounted) setState(() => _updateInfo = info);
    } on Exception catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.runtimeCheckUpdateFailed('$error'))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _runUpdate() async {
    if (_busy != null) return;
    setState(() {
      _busy = _BusyAction.update;
      _updateError = null;
    });
    final strings = Strings.of(context);
    try {
      final next = await widget.computer.updateRuntime(widget.runtimeId);
      if (mounted) {
        setState(() {
          _updateInfo = null;
          _updatedNotice = (next.cliVersion?.isNotEmpty ?? false)
              ? strings.runtimeUpdatedTo(next.cliVersion!)
              : strings.runtimeUpdated;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _updateError = '$error';
          _showUpdateError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.computer,
          builder: (context, _) {
            final runtime = _runtime;
            if (runtime == null) {
              return Column(
                children: [
                  PageBar(strings.assistant),
                  Expanded(
                    child: Center(
                      child: Text(strings.noAssistants, style: context.sizes.meta(context.colors.textSecondary)),
                    ),
                  ),
                ],
              );
            }
            final displayName = runtimeDisplayName(runtime, widget.computer.runtimes);
            final status = discoveryOf(runtime);
            final online = widget.computer.status == ConnectionStatus.open;
            final showUpdateCard =
                status != RuntimeDiscoveryStatus.notInstalled && status != RuntimeDiscoveryStatus.discovering;
            return Column(
              children: [
                PageBar(displayName),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.only(
                      top: SpaceTokens.space4,
                      bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24,
                    ),
                    children: [
                      _identitySection(context, runtime, displayName, status, online: online),
                      if (status == RuntimeDiscoveryStatus.ready) _quotaSection(context, runtime, online: online),
                      if (showUpdateCard) _updateSection(context, runtime, online: online),
                      if (runtime.models.isNotEmpty) _Models(widget.computer, runtime),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _identitySection(
    BuildContext context,
    Runtime runtime,
    String displayName,
    RuntimeDiscoveryStatus status, {
    required bool online,
  }) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final notInstalled = status == RuntimeDiscoveryStatus.notInstalled;
    final (pillBg, pillFg) = switch (status) {
      RuntimeDiscoveryStatus.ready => (colors.successSurface, colors.success),
      RuntimeDiscoveryStatus.discovering => (colors.field, colors.textSecondary),
      RuntimeDiscoveryStatus.notLoggedIn => (colors.waitingSurface, colors.waiting),
      RuntimeDiscoveryStatus.failed => (colors.errorSurface, colors.error),
      RuntimeDiscoveryStatus.notInstalled => (colors.field, colors.textTertiary),
    };
    final metaParts = [
      '${runtime.harness}/${runtime.accountId}',
      if (runtime.cliVersion case final version? when version.isNotEmpty) 'v$version',
    ];
    final hint = switch (status) {
      RuntimeDiscoveryStatus.notInstalled when runtime.harness == 'cursor' =>
        '${strings.discoveryHintNotInstalled('Cursor')}\nhttps://cursor.com/cli',
      RuntimeDiscoveryStatus.notLoggedIn when runtime.harness == 'cursor' =>
        '${strings.discoveryHintNotLoggedIn('Cursor')}\ncursor-agent login',
      RuntimeDiscoveryStatus.notInstalled => strings.discoveryHintNotInstalled(runtime.harness),
      RuntimeDiscoveryStatus.notLoggedIn => strings.discoveryHintNotLoggedIn(runtime.harness),
      RuntimeDiscoveryStatus.failed =>
        (runtime.discoveryError?.isNotEmpty ?? false) ? runtime.discoveryError! : strings.discoveryFailed,
      RuntimeDiscoveryStatus.ready || RuntimeDiscoveryStatus.discovering => null,
    };

    return Section(
      children: [
        Padding(
          padding: const EdgeInsets.all(SpaceTokens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpaceTokens.space12,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                spacing: SpaceTokens.space12,
                children: [
                  HarnessMark(runtime.harness, size: context.sizes.avatarMedium, dim: notInstalled),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: SpaceTokens.space4,
                      children: [
                        Row(
                          spacing: SpaceTokens.space8,
                          children: [
                            Flexible(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.sizes.title(colors.textPrimary),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: SpaceTokens.space8,
                                vertical: SpaceTokens.space4 / 2,
                              ),
                              decoration: BoxDecoration(color: pillBg, borderRadius: TenonRadius.full),
                              child: Text(
                                discoveryLabel(strings, status),
                                style: context.sizes.micro(pillFg, weight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        Text(metaParts.join(' · '), style: context.sizes.meta(colors.textTertiary)),
                      ],
                    ),
                  ),
                ],
              ),
              if (hint != null)
                status == RuntimeDiscoveryStatus.failed
                    ? Container(
                        padding: const EdgeInsets.all(SpaceTokens.space12),
                        decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.md),
                        child: Text(hint, style: context.sizes.meta(colors.error)),
                      )
                    : Text(hint, style: context.sizes.meta(colors.textSecondary)),
              if (!online) Text(strings.runtimeOfflineHint, style: context.sizes.meta(colors.textSecondary)),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: online && _busy == null ? _redetect : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: SpaceTokens.space8,
                    children: [
                      if (_busy == _BusyAction.redetect)
                        SizedBox.square(
                          dimension: context.sizes.icon,
                          child: const CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        LineIcon(LineIcons.arrowsClockwise, size: context.sizes.icon),
                      Text(strings.runtimeRedetect),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _quotaSection(BuildContext context, Runtime runtime, {required bool online}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final supports = supportsRuntimeQuota(runtime);
    final canRefresh = runtime.capabilities.refreshQuota ?? false;
    final windows = runtime.quota?.windows;

    return Section(
      title: strings.runtimeQuota,
      divided: true,
      trailing: supports && canRefresh
          ? TextButton(
              onPressed: online && _busy == null ? _refreshQuota : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: SpaceTokens.space8,
                children: [
                  if (_busy == _BusyAction.quota)
                    SizedBox.square(
                      dimension: context.sizes.icon,
                      child: const CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    LineIcon(LineIcons.arrowsClockwise, size: context.sizes.icon),
                  Text(strings.runtimeRefreshQuota),
                ],
              ),
            )
          : null,
      children: [
        if (!supports)
          Padding(
            padding: const EdgeInsets.all(SpaceTokens.space16),
            child: Text(strings.runtimeQuotaUnsupported, style: context.sizes.meta(colors.textSecondary)),
          )
        else ...[
          if (windows == null)
            Padding(
              padding: const EdgeInsets.all(SpaceTokens.space16),
              child: Text(strings.runtimeNoData, style: context.sizes.meta(colors.textSecondary)),
            )
          else if (windows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(SpaceTokens.space16),
              child: Text(strings.runtimeNoWindows, style: context.sizes.meta(colors.textSecondary)),
            )
          else
            for (final window in windows) _QuotaWindowRow(window),
          if (!canRefresh)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space12),
              child: Text(strings.runtimeQuotaPassiveOnly, style: context.sizes.meta(colors.textTertiary)),
            ),
        ],
      ],
    );
  }

  Widget _updateSection(BuildContext context, Runtime runtime, {required bool online}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final canCheck = runtime.capabilities.checkCliUpdate ?? false;
    final canNativeUpdate = runtime.capabilities.updateCli ?? false;

    if (!canCheck) {
      return Section(
        title: strings.runtimeCliUpdate,
        children: [
          Padding(
            padding: const EdgeInsets.all(SpaceTokens.space16),
            child: Text(strings.runtimeCheckUpdateUnsupported, style: context.sizes.meta(colors.textSecondary)),
          ),
        ],
      );
    }

    final info = _updateInfo;
    final hasNewer = info != null && info.currentVersion != info.latestVersion;
    final statusText = switch ((info, _updatedNotice)) {
      (final info?, _) when hasNewer => strings.runtimeUpdateNewer(info.latestVersion, info.currentVersion),
      (final info?, _) => strings.runtimeUpdateUpToDate(info.currentVersion),
      (null, final updated?) => updated,
      (null, null) => (runtime.cliVersion?.isNotEmpty ?? false) ? 'v${runtime.cliVersion}' : null,
    };
    final showNativeButton =
        info != null && info.canUpdate && info.method == RuntimeUpdateInfoMethod.native && canNativeUpdate;
    final manualInstructions =
        info != null && info.method == RuntimeUpdateInfoMethod.manual && (info.instructions?.isNotEmpty ?? false)
        ? info.instructions!
        : null;

    return Section(
      title: strings.runtimeCliUpdate,
      children: [
        Padding(
          padding: const EdgeInsets.all(SpaceTokens.space16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: SpaceTokens.space12,
            children: [
              Row(
                spacing: SpaceTokens.space12,
                children: [
                  Expanded(
                    child: statusText == null
                        ? const SizedBox.shrink()
                        : Text(statusText, style: context.sizes.ui(colors.textPrimary)),
                  ),
                  TextButton(
                    onPressed: online && _busy == null ? _checkUpdate : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: SpaceTokens.space8,
                      children: [
                        if (_busy == _BusyAction.checkUpdate)
                          SizedBox.square(
                            dimension: context.sizes.icon,
                            child: const CircularProgressIndicator(strokeWidth: 2),
                          ),
                        Text(strings.runtimeCheckUpdate),
                      ],
                    ),
                  ),
                ],
              ),
              if (manualInstructions != null)
                Container(
                  padding: const EdgeInsets.all(SpaceTokens.space12),
                  decoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.md),
                  child: SelectableText(manualInstructions, style: context.sizes.code(colors.textSecondary)),
                ),
              if (showNativeButton)
                FilledButton(
                  onPressed: online && _busy == null ? _runUpdate : null,
                  style: FilledButton.styleFrom(minimumSize: Size(double.infinity, max(44, context.sizes.button))),
                  child: Text(_busy == _BusyAction.update ? strings.runtimeUpdating : strings.runtimeUpdate),
                ),
              if (_updateError case final failure?)
                Container(
                  decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.md),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        onTap: () => setState(() => _showUpdateError = !_showUpdateError),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: SpaceTokens.space12,
                              vertical: SpaceTokens.space8,
                            ),
                            child: Row(
                              spacing: SpaceTokens.space8,
                              children: [
                                LineIcon(
                                  _showUpdateError ? LineIcons.caretDown : LineIcons.caretRight,
                                  size: context.sizes.icon,
                                  color: colors.error,
                                ),
                                Expanded(
                                  child: Text(
                                    strings.runtimeUpdateFailed,
                                    style: context.sizes.meta(colors.error, weight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_showUpdateError)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            SpaceTokens.space12,
                            0,
                            SpaceTokens.space12,
                            SpaceTokens.space12,
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(SpaceTokens.space8),
                            decoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.sm),
                            child: SelectableText(failure, style: context.sizes.code(colors.textPrimary)),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 可用模型，勾选常用的。勾选存在电脑上，桌面和手机用同一份。
class _Models extends StatefulWidget {
  const _Models(this.computer, this.runtime);

  final Computer computer;
  final Runtime runtime;

  @override
  State<_Models> createState() => _ModelsState();
}

class _ModelsState extends State<_Models> {
  String _query = '';
  bool _busy = false;

  Future<void> _set(String id, bool on) async {
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final favorites = widget.runtime.favoriteModelIds ?? const <String>[];
    setState(() => _busy = true);
    try {
      await widget.computer.setFavoriteModels(widget.runtime.id, [
        // 顺便去掉已经下架的。
        for (final model in listedModels(widget.runtime))
          if (model.id == id ? on : favorites.contains(model.id)) model.id,
      ]);
    } on Exception catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.changeFailed('$error'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final runtime = widget.runtime;
    final models = listedModels(runtime);
    final favorites = runtime.favoriteModelIds ?? const <String>[];
    final favoring = widget.computer.favoring;
    final needle = _query.trim().toLowerCase();
    return Section(
      title: strings.runtimeModels,
      divided: true,
      children: [
        if (favoring)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space12),
            child: Text(strings.runtimeFavoritesHint, style: context.sizes.meta(colors.textSecondary)),
          ),
        if (models.length >= searchModelsFrom) ModelSearch(onChanged: (value) => setState(() => _query = value)),
        for (final RuntimeModel(:id, :label) in models)
          if ('$label\n$id'.toLowerCase().contains(needle))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space12),
              child: Row(
                spacing: SpaceTokens.space12,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: SpaceTokens.space4 / 2,
                      children: [
                        Text(label, style: context.sizes.ui(colors.textPrimary)),
                        if (id != label) Text(id, style: context.sizes.meta(colors.textTertiary)),
                      ],
                    ),
                  ),
                  if (id == runtime.defaultModelId)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: SpaceTokens.space8,
                        vertical: SpaceTokens.space4 / 2,
                      ),
                      decoration: BoxDecoration(color: colors.field, borderRadius: TenonRadius.full),
                      child: Text(
                        strings.runtimeDefaultBadge,
                        style: context.sizes.micro(colors.textSecondary, weight: FontWeight.w600),
                      ),
                    ),
                  if (favoring)
                    Semantics(
                      label: strings.runtimeFavorite(label),
                      child: Switch(value: favorites.contains(id), onChanged: _busy ? null : (on) => _set(id, on)),
                    ),
                ],
              ),
            ),
      ],
    );
  }
}

class _QuotaWindowRow extends StatelessWidget {
  const _QuotaWindowRow(this.window);

  final QuotaWindow window;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final ratio = window.usedRatio;
    final remainingText = switch (window.remaining) {
      null => null,
      final amount => strings.quotaRemaining(formatQuotaAmount(amount, window.unit)),
    };
    final updatedTime = formatQuotaTime(strings, window.updatedAt);
    final metaParts = [
      if (ratio != null && remainingText != null) remainingText,
      if (window.resetsAt case final resetsAt?) strings.quotaResetsAt(formatQuotaTime(strings, resetsAt)),
      window.source == QuotaWindowSource.query
          ? strings.quotaQueriedAt(updatedTime)
          : strings.quotaReportedAt(updatedTime),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpaceTokens.space8,
        children: [
          Row(
            spacing: SpaceTokens.space8,
            children: [
              Expanded(
                child: Text(window.label, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
              ),
              if (ratio != null)
                Text(
                  strings.quotaUsed((ratio * 100).round()),
                  style: context.sizes.meta(quotaColor(colors, ratio), weight: FontWeight.w600),
                )
              else if (remainingText != null)
                Text(remainingText, style: context.sizes.meta(colors.textSecondary)),
            ],
          ),
          if (ratio != null) QuotaBar(ratio: ratio),
          Text(metaParts.join(' · '), style: context.sizes.meta(colors.textTertiary)),
        ],
      ),
    );
  }
}
