import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'line_icon.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 现在不能在 [computer] 上添加项目的原因和怎么办，能添加时为 null。
String? addProjectProblem(Strings strings, Computer computer) => computer.browsable
    ? null
    : computer.status != ConnectionStatus.open
    ? strings.addProjectOffline(computer.host.name)
    : computer.client.ordinary
    ? strings.addProjectOrdinary
    : strings.addProjectOutdated(computer.host.name);

/// 从底部弹出，逐级浏览 [computer] 上的文件夹，选一个添加为项目。返回添加的或原来就有的项目，取消时为 null。
Future<Project?> showDirectorySheet(BuildContext context, Computer computer) => showModalBottomSheet<Project>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (_) => FractionallySizedBox(heightFactor: 0.85, child: _DirectorySheet(computer)),
);

class _DirectorySheet extends StatefulWidget {
  const _DirectorySheet(this.computer);

  final Computer computer;

  @override
  State<_DirectorySheet> createState() => _DirectorySheetState();
}

class _DirectorySheetState extends State<_DirectorySheet> {
  /// 正显示的文件夹。读不到别的文件夹时留在这里，可以接着选。
  ListDirectoryResult? _shown;
  bool _loading = false;
  bool _adding = false;
  String? _failure;

  Computer get _computer => widget.computer;

  @override
  void initState() {
    super.initState();
    _computer.addListener(_onComputer);
    _onComputer();
  }

  @override
  void dispose() {
    _computer.removeListener(_onComputer);
    super.dispose();
  }

  /// 打开时，以及连上或换到能浏览的途径后，从那台电脑的用户目录开始。
  void _onComputer() {
    if (_shown == null && !_loading && _failure == null && _computer.browsable) unawaited(_open());
  }

  /// 省略 [path] 时是用户目录。
  Future<void> _open([String? path]) async {
    setState(() {
      _loading = true;
      _failure = null;
    });
    ListDirectoryResult? next;
    String? failure;
    try {
      next = await _computer.client.request<ListDirectoryResult>(ListDirectory(path: path));
    } on Disconnected {
      // 弹层里会写明没连上。
    } on Exception catch (error) {
      if (!mounted) return;
      final strings = Strings.of(context);
      final name = path == null ? strings.folderHome : _nameOf(path);
      failure = error is RequestFailed && error.isCode('PermissionDenied')
          ? strings.folderDenied(name)
          : strings.folderFailed(name, '$error');
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _shown = next ?? _shown;
      _failure = failure;
    });
  }

  Future<void> _add() async {
    setState(() {
      _adding = true;
      _failure = null;
    });
    String? failure;
    try {
      final project = await _computer.addProject(_shown!.path);
      if (mounted) Navigator.pop(context, project);
      return;
    } on Disconnected {
      // 弹层里会写明没连上。连上后可以再点，不会重复添加。
    } on Exception catch (error) {
      if (!mounted) return;
      failure = Strings.of(context).addProjectFailed('$error');
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      _failure = failure;
    });
  }

  /// 路径的最后一段，Windows 用反斜杠。根目录写整个路径。
  static String _nameOf(String path) =>
      path.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty).lastOrNull ?? path;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _computer,
    builder: (context, _) {
      final strings = Strings.of(context);
      final colors = context.colors;
      final problem = addProjectProblem(strings, _computer);
      final busy = _loading || _adding;
      final enabled = problem == null && !busy;
      final shown = _shown;
      final notice = switch (problem ?? _failure) {
        null => null,
        final text => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(SpaceTokens.space12, SpaceTokens.space8, SpaceTokens.space12, 0),
          child: Semantics(
            liveRegion: true,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: 10),
              decoration: BoxDecoration(
                color: problem == null ? colors.errorSurface : colors.waitingSurface,
                borderRadius: TenonRadius.lg,
              ),
              child: Text(text, style: context.sizes.meta(colors.textPrimary)),
            ),
          ),
        ),
      };
      Widget button(String label, VoidCallback? onPressed) => Padding(
        padding: const EdgeInsets.fromLTRB(SpaceTokens.space12, SpaceTokens.space8, SpaceTokens.space12, 0),
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(minimumSize: Size(double.infinity, max(44, context.sizes.button))),
          child: Text(label, textAlign: TextAlign.center),
        ),
      );
      return Padding(
        padding: EdgeInsets.only(top: 8, bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space12),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: SpaceTokens.space16, right: SpaceTokens.space8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.addProjectOn(_computer.host.name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.title(colors.textPrimary),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                      style: const TextStyle(fontWeight: FontWeight.w400),
                    ),
                  ),
                ],
              ),
            ),
            if (shown == null) ...[
              if (notice != null) Flexible(child: notice),
              if (problem == null && _failure != null) button(strings.retry, _open),
              if (_loading)
                Expanded(
                  child: Center(child: CircularProgressIndicator(semanticsLabel: strings.folderLoading)),
                ),
            ] else ...[
              _pathRow(context, shown, enabled: enabled),
              Expanded(
                child: AbsorbPointer(
                  absorbing: !enabled,
                  child: Opacity(opacity: enabled ? 1 : 0.5, child: _list(context, shown)),
                ),
              ),
              if (notice != null)
                // 小屏加大字号时限高，滚动着看，给文件夹留出位置。
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3),
                  child: notice,
                ),
              button(strings.folderAdd, enabled ? _add : null),
            ],
          ],
        ),
      );
    },
  );

  Widget _pathRow(BuildContext context, ListDirectoryResult shown, {required bool enabled}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final parent = shown.parent;
    return Padding(
      padding: const EdgeInsets.only(left: SpaceTokens.space4, right: SpaceTokens.space16),
      child: Row(
        spacing: SpaceTokens.space4,
        children: [
          IconButton(
            onPressed: enabled && parent != null ? () => _open(parent) : null,
            tooltip: strings.folderUp,
            icon: LineIcon(LineIcons.arrowBendLeftUp, size: context.sizes.iconToolbar),
            style: IconButton.styleFrom(fixedSize: const Size.square(44), foregroundColor: colors.textSecondary),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              // 放不下时先露出末尾，往回滑看前面。
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Text(
                  shown.path,
                  semanticsLabel: '${strings.folderCurrent} ${shown.path}',
                  style: context.sizes.code(colors.textSecondary),
                ),
              ),
            ),
          ),
          if (_loading)
            SizedBox.square(
              dimension: context.sizes.icon,
              child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: strings.folderLoading),
            ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, ListDirectoryResult shown) {
    final strings = Strings.of(context);
    final directories = shown.directories;
    if (directories.isEmpty) {
      return Center(child: Text(strings.folderEmpty, style: context.sizes.ui(context.colors.textTertiary)));
    }
    return ListView.builder(
      // 换了文件夹从头看。
      key: ValueKey(shown.path),
      padding: EdgeInsets.zero,
      itemCount: directories.length,
      itemBuilder: (_, index) {
        final entry = directories[index];
        return SettingRow(
          entry.name,
          icon: LineIcons.folder,
          value: entry.isGitRepository ? strings.folderGit : null,
          onTap: () => _open(entry.path),
        );
      },
    );
  }
}
