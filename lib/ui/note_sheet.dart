import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/notes.dart';
import '../state/todos.dart';
import 'card.dart';
import 'line_icon.dart';
import 'note_reader.dart';
import 'question_card.dart';
import 'round_button.dart';
import 'theme.dart';
import 'todo_sheet.dart';

Future<bool> showNoteSheet(
  BuildContext context,
  Computers computers, {
  (Computer, TodoSummary)? source,
  String? link,
}) async {
  final target = source == null
      ? computers.todoOutbox.initial(computers.todoHosts, note: true)
      : (source.$1, projectOf(source.$1, source.$2.projectId));
  if (target == null) return false;
  return await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: double.infinity),
        builder: (_) => _Capture(computers, target, source?.$2.id, link),
      ) ??
      false;
}

class _Capture extends StatefulWidget {
  const _Capture(this.computers, this.target, this.todoId, this.link);
  final Computers computers;
  final TodoTarget target;
  final String? todoId;
  final String? link;

  @override
  State<_Capture> createState() => _CaptureState();
}

class _CaptureState extends State<_Capture> {
  late TodoTarget _target = widget.target;
  late final _input = TextEditingController(text: widget.link);
  final _fetch = NoteFetch();
  Timer? _timer;
  String? _original;
  String? _error;
  bool _saving = false;
  bool _expanded = false;
  String? get _url {
    final text = _input.text.trim();
    if (_original != null || text.contains(RegExp(r'\s')) || safeUrl(text) == null) return null;
    return text;
  }

  @override
  void initState() {
    super.initState();
    if (widget.link != null) _load();
  }

  @override
  void dispose() {
    _cancel();
    _input.dispose();
    super.dispose();
  }

  void _cancel() {
    _timer?.cancel();
    _fetch.cancel();
  }

  void _changed() {
    _cancel();
    _error = null;
    if (_url != null) {
      _expanded = false;
      if (_target.$1.todosEnabled) _timer = Timer(const Duration(milliseconds: 400), _load);
    }
    setState(() {});
  }

  Future<void> _load([NoteFetchMethod? method]) async {
    _timer?.cancel();
    final url = _url;
    if (url == null) return;
    final result = _fetch.fetch(_target.$1, url, use: method);
    if (mounted) setState(() {});
    await result;
    if (mounted) setState(() {});
  }

  Future<void> _record({bool onlyLink = false}) async {
    if (_saving || !widget.computers.todoHosts.contains(_target.$1)) return;
    final (c, p) = _target;
    final preview = onlyLink ? null : _fetch.preview;
    final markdown = onlyLink || preview != null ? null : _input.text.trim();
    if ((markdown?.runes.length ?? 0) > 131072) {
      setState(() => _error = Strings.of(context).noteLimit);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.computers.todoOutbox.recordNote(
        c,
        SaveNote(
          noteId: newUuid(),
          title: preview?.title,
          draftId: preview?.draftId,
          markdown: markdown,
          url: onlyLink ? _url : _original,
          projects: p == null ? null : [noteProject(c, p)],
        ),
        todoId: widget.todoId,
        link: widget.link ?? (preview == null ? null : _url),
      );
      if (mounted) Navigator.pop(context, true);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = Strings.of(context).changeFailed('$error');
        });
      }
    }
  }

  String _reason(Strings s, Exception error) => switch (error) {
    RequestFailed(error: CommandError(:final code)) => switch (code) {
      'NoteLoginRequired' => s.noteLogin,
      'NoteNoContent' => s.noteNoContent,
      'NoteUnreachable' => s.noteUnreachable,
      'FirecrawlNotConfigured' => s.noteFirecrawl,
      _ => s.changeFailed('$error'),
    },
    Disconnected() => s.noteOffline,
    _ => s.changeFailed('$error'),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.computers,
    builder: (context, _) {
      final s = Strings.of(context);
      final colors = context.colors;
      final (c, _) = _target;
      final online = c.todosEnabled;
      final url = _url;
      final preview = _fetch.preview;
      final busy = online && (_fetch.busy || _timer?.isActive == true);
      final onlyLink = url != null && (!online || _fetch.error != null);
      final ready =
          widget.computers.todoHosts.contains(c) &&
          (url == null ? _input.text.trim().isNotEmpty : onlyLink || preview != null);
      final field = TextField(
        controller: _input,
        readOnly: widget.link != null && _original == null,
        autofocus: widget.link == null || _original != null,
        expands: _expanded,
        minLines: _expanded ? null : 2,
        maxLines: _expanded ? null : 6,
        textAlignVertical: TextAlignVertical.top,
        onChanged: (_) => _changed(),
        style: context.sizes.input(context.sizes.body(colors.textBody)),
        decoration: colors.inputDecoration(
          hint: _original == null ? s.noteHint : s.notePaste,
          fill: colors.popoverInput,
        ),
      );
      final form = Column(
        mainAxisSize: _expanded ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          if (_original case final link?)
            Text(link, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.sizes.meta(colors.link)),
          if (_expanded) Expanded(child: field) else field,
          if (url != null && !_expanded) ...[
            if (!online)
              Text(s.noteOffline)
            else if (busy)
              Row(
                children: [
                  Expanded(child: Text(s.noteFetching)),
                  TextButton(
                    onPressed: () => setState(_cancel),
                    child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
                  ),
                ],
              )
            else if (preview != null)
              Row(
                spacing: 12,
                children: [
                  if (preview.coverPath case final path?)
                    SizedBox.square(
                      dimension: 68,
                      child: ClipRRect(
                        borderRadius: TenonRadius.md,
                        child: NoteImage(c, path, draftId: preview.draftId, cover: true),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          preview.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                        ),
                        if (preview.summary case final text?)
                          Text(
                            text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.meta(colors.textSecondary),
                          ),
                        Text(
                          [preview.site ?? safeUrl(url)!.host, s.noteImages(preview.imageCount)].join(' · '),
                          style: context.sizes.meta(colors.textTertiary),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            else if (_fetch.error case final error?)
              Text(_reason(s, error), style: context.sizes.ui(colors.error)),
            if (!busy)
              Wrap(
                children: [
                  if (online && preview == null && _fetch.error == null)
                    TextButton(onPressed: _load, child: Text(s.noteFetch)),
                  if (online && (preview != null || _fetch.error != null))
                    TextButton(onPressed: () => _load(_fetch.alternative), child: Text(s.noteOther)),
                  if (preview == null || !online)
                    TextButton(
                      onPressed: () {
                        _original = url;
                        _input.clear();
                        _changed();
                      },
                      child: Text(s.notePaste),
                    ),
                  if (!onlyLink) TextButton(onPressed: () => _record(onlyLink: true), child: Text(s.noteUrlOnly)),
                ],
              ),
          ],
          if (_error != null) Text(_error!, style: context.sizes.meta(colors.error)),
          WorkbenchControls(
            computers: widget.computers,
            target: _target,
            fixedHost: widget.todoId != null,
            onTarget: (next) {
              final previous = _target;
              setState(() => _target = next);
              if (previous.$1 != next.$1) _changed();
            },
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (url == null)
                  RoundButton(
                    _expanded ? LineIcons.arrowsInSimple : LineIcons.arrowsOutSimple,
                    plain: true,
                    label: _expanded ? s.noteFold : s.noteExpand,
                    onPressed: () => setState(() => _expanded = !_expanded),
                  ),
                FilledButton(
                  onPressed: ready ? () => _record(onlyLink: onlyLink) : null,
                  child: Text(onlyLink ? s.noteUrlOnly : s.noteSave),
                ),
              ],
            ),
          ),
        ],
      );
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: _expanded ? double.infinity : 600),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: CardBox(
                  radius: TenonRadius.xl,
                  color: colors['surface.popover'],
                  padding: const EdgeInsets.all(12),
                  child: AbsorbPointer(
                    absorbing: _saving,
                    child: _expanded ? form : SingleChildScrollView(child: form),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
