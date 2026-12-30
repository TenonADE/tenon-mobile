import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'line_icon.dart';
import 'project_sheet.dart';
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

enum _Edit { path, newFolder, filter }

class _DirectorySheet extends StatefulWidget {
  const _DirectorySheet(this.computer);

  final Computer computer;

  @override
  State<_DirectorySheet> createState() => _DirectorySheetState();
}

class _DirectorySheetState extends State<_DirectorySheet> {
  /// 正显示的文件夹。读不到别的文件夹时留在这里，可以接着选。
  ListDirectoryResult? _shown;
  ProjectPreview? _preview;
  final _input = TextEditingController();
  _Edit? _edit;
  String _filter = '';
  int _selected = -1;
  final _focus = FocusNode();
  final _rows = <String, GlobalKey>{};

  void _startEdit(_Edit? mode) {
    setState(() {
      _failure = null;
      _edit = mode;
      _input.text = mode == _Edit.path ? _shown?.path ?? '' : '';
      _input.selection = TextSelection(baseOffset: 0, extentOffset: _input.text.length);
      _filter = '';
      _selected = -1;
    });
  }

  void _submit() {
    final text = _input.text.trim();
    if (_loading || _adding || text.isEmpty) return;
    if (_edit == _Edit.newFolder) {
      if (text == '.' || text == '..' || text.contains(RegExp(r'[/\\]'))) {
        setState(() => _failure = Strings.of(context).folderBadName);
        return;
      }
      unawaited(_open(_shown!.path, text));
    } else if (_edit == _Edit.path) {
      final home = _shown?.home;
      final path = home != null && RegExp(r'^~([/\\]|$)').hasMatch(text) ? home + text.substring(1) : text;
      unawaited(_open(path));
    }
  }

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
    _focus.dispose();
    _input.dispose();
    super.dispose();
  }

  /// 上次的父目录不可用时从目标机的用户目录开始。
  void _onComputer() {
    if (_shown == null && !_loading && _failure == null && _computer.browsable) {
      unawaited(_open(_computer.choices.parentOf(_computer.host.id)));
    }
  }

  /// 省略 [path] 时是用户目录。
  Future<void> _open([String? path, String? newFolder]) async {
    setState(() {
      _loading = true;
      _failure = null;
    });
    ListDirectoryResult? next;
    String? failure;
    try {
      next = await _computer.client.request<ListDirectoryResult>(
        newFolder == null ? ListDirectory(path: path) : CreateDirectory(parent: path!, name: newFolder),
      );
    } on Disconnected {
      // 弹层里会写明没连上。
    } on Exception catch (error) {
      if (!mounted) return;
      final strings = Strings.of(context);
      if (path != null && _shown == null) return _open();
      final name = path == null ? strings.folderHome : _nameOf(path);
      failure = error is RequestFailed && error.isCode('AlreadyExists')
          ? strings.folderExists
          : error is RequestFailed && error.isCode('PermissionDenied')
          ? strings.folderDenied(name)
          : strings.folderFailed(name, '$error');
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (next != null) {
        _edit = null;
        _filter = '';
        _selected = -1;
        _rows.clear();
        _focus.requestFocus();
      }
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
      final shown = _shown!;
      if (_computer.projectSetup && !_computer.projects.any((item) => item.path == shown.path)) {
        final preview = await _computer.client.request<ProjectPreview>(PreviewProject(path: shown.path));
        if (!mounted) return;
        if (!preview.existing) {
          setState(() {
            _preview = preview;
            _adding = false;
          });
          return;
        }
      }
      final project = await _computer.addProject(shown.path);
      if (shown.parent case final parent?) _computer.choices.rememberParent(_computer.host.id, parent);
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
      if (_preview case final preview?) {
        void back() => setState(() => _preview = null);
        return PopScope<Project>(
          canPop: false,
          onPopInvokedWithResult: (popped, result) {
            if (!popped) back();
          },
          child: projectSetupForm(_computer, preview, back, _shown?.parent),
        );
      }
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
      return CallbackShortcuts(
        bindings: {
          if (shown != null && enabled) ...{
            const SingleActivator(LogicalKeyboardKey.keyL, meta: true): () => _startEdit(_Edit.path),
            const SingleActivator(LogicalKeyboardKey.keyL, control: true): () => _startEdit(_Edit.path),
            if (_edit != null) const SingleActivator(LogicalKeyboardKey.escape): () => _startEdit(null),
            if (_edit == null && shown.parent != null)
              const SingleActivator(LogicalKeyboardKey.backspace): () => _open(shown.parent),
          },
        },
        child: Padding(
          padding: EdgeInsets.only(
            top: 8,
            bottom:
                max(MediaQuery.paddingOf(context).bottom, MediaQuery.viewInsetsOf(context).bottom) +
                SpaceTokens.space12,
          ),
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
                if (_edit == null || _edit == _Edit.filter)
                  button(
                    _computer.projects.any((item) => item.path == shown.path)
                        ? strings.folderOpen
                        : _computer.projectSetup
                        ? strings.folderNext
                        : strings.folderAdd,
                    enabled ? _add : null,
                  ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _pathRow(BuildContext context, ListDirectoryResult shown, {required bool enabled}) {
    final s = Strings.of(context);
    final colors = context.colors;
    final root = RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+\\?|/)').firstMatch(shown.path)?.group(0) ?? '/';
    final sep = root == '/' ? '/' : '\\';
    final crumbs = [root];
    for (final name in shown.path.substring(root.length).split(sep).where((part) => part.isNotEmpty)) {
      crumbs.add(crumbs.last + (crumbs.last.endsWith(sep) ? '' : sep) + name);
    }
    Widget action(LineIconData icon, String label, VoidCallback? onPressed) => IconButton(
      tooltip: label,
      onPressed: enabled ? onPressed : null,
      icon: LineIcon(icon, size: context.sizes.iconToolbar),
      style: IconButton.styleFrom(fixedSize: const Size.square(44), foregroundColor: colors.textSecondary),
    );
    final homeAt = shown.home == null ? -1 : crumbs.indexOf(shown.home!);
    if (homeAt > 0) crumbs.removeRange(0, homeAt);
    final editing = _edit;
    if (editing != null) {
      final label = switch (editing) {
        _Edit.path => s.folderEdit,
        _Edit.filter => s.folderFilter,
        _Edit.newFolder => s.folderNameHint,
      };
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: ValueKey(editing),
                controller: _input,
                style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
                autofocus: true,
                enabled: enabled,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: label,
                  isDense: true,
                  filled: true,
                  fillColor: colors.field,
                  border: const OutlineInputBorder(borderRadius: TenonRadius.md, borderSide: BorderSide.none),
                ),
                onChanged: editing == _Edit.filter
                    ? (value) => setState(() {
                        _filter = value;
                        _selected = -1;
                      })
                    : null,
                onSubmitted: (_) => _submit(),
              ),
            ),
            if (editing != _Edit.filter)
              TextButton(
                onPressed: enabled ? _submit : null,
                child: Text(editing == _Edit.path ? s.folderGo : s.folderCreate),
              ),
            action(LineIcons.x, MaterialLocalizations.of(context).cancelButtonLabel, () => _startEdit(null)),
          ],
        ),
      );
    }
    return Row(
      children: [
        PopupMenuButton<String>(
          enabled: enabled,
          tooltip: s.folderPlaces,
          icon: LineIcon(LineIcons.house, size: context.sizes.iconToolbar),
          itemBuilder: (_) => [
            PopupMenuItem(value: '', child: Text(s.folderHome)),
            PopupMenuItem(value: root, child: Text(s.folderRoot)),
            for (final volume in shown.volumes ?? const <String>[])
              PopupMenuItem(value: volume, child: Text(_nameOf(volume))),
          ],
          onSelected: (path) => _open(path.isEmpty ? null : path),
        ),
        action(LineIcons.arrowUp, s.folderUp, shown.parent == null ? null : () => _open(shown.parent)),
        Expanded(
          child: Semantics(
            label: '${s.folderCurrent} ${shown.path}',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: [
                  for (final (index, part) in crumbs.indexed) ...[
                    if (index > 0) LineIcon(LineIcons.caretRight, size: context.sizes.icon, color: colors.textTertiary),
                    InkWell(
                      onTap: enabled ? () => _open(part) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 12),
                        child: Text(
                          part == shown.home ? '~' : _nameOf(part),
                          style: context.sizes.code(colors.textSecondary),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (_loading || _adding)
          SizedBox.square(
            dimension: context.sizes.icon,
            child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: s.folderLoading),
          )
        else ...[
          action(LineIcons.pencilSimple, s.folderEdit, () => _startEdit(_Edit.path)),
          action(LineIcons.magnifyingGlass, s.folderFilter, () => _startEdit(_Edit.filter)),
          if (_computer.projectSetup) action(LineIcons.folderPlus, s.folderNew, () => _startEdit(_Edit.newFolder)),
        ],
      ],
    );
  }

  Widget _list(BuildContext context, ListDirectoryResult shown) {
    final strings = Strings.of(context);
    final directories = shown.directories
        .where((entry) => entry.name.toLowerCase().contains(_filter.toLowerCase()))
        .toList();
    if (directories.isEmpty) {
      return Center(
        child: Text(
          _filter.isEmpty ? strings.folderEmpty : strings.folderNoMatch,
          style: context.sizes.ui(context.colors.textTertiary),
        ),
      );
    }
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent || _loading || _adding || _edit != null) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.enter && _selected >= 0) {
          unawaited(_open(directories[_selected].path));
        } else if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
          setState(
            () => _selected = (_selected + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(
              0,
              directories.length - 1,
            ),
          );
          final row = _rows[directories[_selected].path]?.currentContext;
          if (row != null) unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: ListView.builder(
        // 换了文件夹从头看。
        key: ValueKey(shown.path),
        padding: EdgeInsets.zero,
        itemCount: directories.length,
        itemBuilder: (_, index) {
          final entry = directories[index];
          return SettingRow(
            entry.name,
            icon: LineIcons.folder,
            key: _rows.putIfAbsent(entry.path, GlobalKey.new),
            selected: _selected == index,
            value: _computer.projects.any((p) => p.path == entry.path)
                ? strings.folderAlready
                : entry.isGitRepository
                ? strings.folderGit
                : null,
            onTap: () => _open(entry.path),
          );
        },
      ),
    );
  }
}
