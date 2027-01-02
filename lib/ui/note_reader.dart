import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/todos.dart';
import '../state/notes.dart';
import 'confirm.dart';
import 'line_icon.dart';
import 'markdown.dart';
import 'round_button.dart';
import 'section.dart';
import 'theme.dart';

class NoteBody extends StatelessWidget {
  NoteBody(String text, {this.header, this.inset = EdgeInsets.zero, super.key}) : blocks = markdownSections(text);
  final List<String> blocks;
  final Widget? header;

  /// 被顶栏和系统横条盖住的部分，正文能滚到下面去。
  final EdgeInsets inset;

  @override
  Widget build(BuildContext context) => PageArea(
    child: ListView.separated(
      padding: const EdgeInsets.all(18) + inset,
      itemCount: blocks.length + (header == null ? 0 : 1),
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, index) {
        if (index == 0 && header != null) return header;
        return MarkdownText(blocks[index - (header == null ? 0 : 1)], note: true, foreign: true, images: true);
      },
    ),
  );
}

/// 未送达的笔记只读本地待发正文，不向电脑查版本。
Future<void> showPendingNote(BuildContext context, Computers computers, Computer? c, PendingNote item) =>
    Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (context) {
          final s = Strings.of(context);
          final box = computers.todoOutbox;
          return Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  PageBar(item.summary.title, flat: true),
                  ListenableBuilder(
                    listenable: computers,
                    builder: (context, _) {
                      if (!box.notes.contains(item)) return const SizedBox.shrink();
                      final busy = box.sending.contains(item.id);
                      return Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(box.errors[item.id] ?? (c == null ? s.todoRemoved(item.name) : s.noteQueued)),
                          if (!busy && c?.workbenchEnabled == true)
                            TextButton(onPressed: () => box.send(c!), child: Text(s.retry)),
                          if (!busy)
                            RoundButton(
                              LineIcons.trash,
                              label: s.noteDiscard,
                              onPressed: () async {
                                if (await showConfirm(
                                          context,
                                          title: s.noteDiscard,
                                          body: s.noteDiscardPrompt,
                                          action: s.noteDiscard,
                                          danger: true,
                                        ) !=
                                        true ||
                                    box.sending.contains(item.id)) {
                                  return;
                                }
                                await box.discard(item.id);
                                if (context.mounted) Navigator.pop(context);
                              },
                            ),
                        ],
                      );
                    },
                  ),
                  Expanded(child: NoteBody(noteContent(item.command.markdown, item.summary.title))),
                ],
              ),
            ),
          );
        },
      ),
    );

class EditNotePage extends StatefulWidget {
  const EditNotePage(this.edit, {super.key});
  final NoteEdit edit;

  @override
  State<EditNotePage> createState() => _EditNotePageState();
}

class _EditNotePageState extends State<EditNotePage> {
  NoteEdit get edit => widget.edit;
  late final _title = TextEditingController(text: edit.title);
  late final _body = TextEditingController(text: edit.markdown);
  String? _error;
  bool _busy = false;

  void _changed(String _) {
    final changed = edit.changed;
    edit.update(_title.text, _body.text);
    if (changed != edit.changed || _error != null) setState(() => _error = null);
  }

  Future<void> _discard() async {
    final s = Strings.of(context);
    final confirmed = await showConfirm(
      context,
      title: s.noteDiscardChanges,
      body: s.noteDiscardChangesPrompt,
      action: s.noteDiscardChanges,
      danger: true,
    );
    if (!mounted || confirmed != true) return;
    edit.discard();
    Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<bool> _confirm(ArtifactDetail latest) async {
    if (!mounted) return false;
    final s = Strings.of(context);
    final overwrite = await showConfirm(
      context,
      title: s.noteChanged,
      body: s.noteConflict(latest.latestVersion),
      decline: s.noteViewLatest,
      action: s.noteSaveLatest,
    );
    if (!mounted || overwrite == null) return false;
    if (overwrite) return true;
    await _preview(latest);
    return false;
  }

  Future<void> _preview(ArtifactDetail latest) async {
    if (!mounted) return;
    final c = edit.computer;
    final file = await readArtifactFile(
      c.client,
      status: () => c.status,
      artifactId: latest.id,
      artifactVersion: latest.latestVersion,
      path: latest.entry,
    );
    if (!mounted) return;
    final body = NoteBody(noteContent(utf8.decode(file.bytes), latest.title));
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                PageBar('${latest.title} · v${latest.latestVersion}', flat: true),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _run({bool preview = false}) async {
    final s = Strings.of(context);
    if (!preview &&
        (edit.title.trim().isEmpty ||
            edit.markdown.trim().isEmpty ||
            edit.title.trim().runes.length > 200 ||
            edit.markdown.runes.length > 131072)) {
      setState(() => _error = s.noteLimit);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (preview) {
        await _preview(await getArtifact(edit.computer.client, edit.opened.id));
      } else if (await edit.save(_confirm) && mounted) {
        Navigator.pop(context, true);
      }
    } on Exception catch (e) {
      _error = s.changeFailed('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    return PopScope<bool>(
      canPop: !_busy,
      child: Scaffold(
        body: SafeArea(
          child: PageArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                spacing: 10,
                children: [
                  ListenableBuilder(
                    listenable: edit.computer,
                    builder: (context, _) {
                      final enabled = !_busy && edit.computer.workbenchEnabled;
                      final notice = [if (edit.restored) s.noteRestored, if (edit.newer) s.noteChanged];
                      return Column(
                        children: [
                          PageBar(
                            s.noteEdit,
                            flat: true,
                            onBack: () => Navigator.maybePop(context),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (edit.changed)
                                  TextButton(
                                    onPressed: _busy ? null : _discard,
                                    child: Text(s.noteDiscardChanges, style: context.sizes.ui(colors.error)),
                                  ),
                                FilledButton(onPressed: enabled && edit.changed ? _run : null, child: Text(s.save)),
                              ],
                            ),
                          ),
                          if (notice.isNotEmpty)
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    notice.join(' · '),
                                    style: context.sizes.meta(edit.newer ? colors.waiting : colors.textSecondary),
                                  ),
                                ),
                                if (edit.newer)
                                  TextButton(
                                    onPressed: enabled ? () => _run(preview: true) : null,
                                    child: Text(s.noteViewLatest),
                                  ),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
                  if (_error != null) Text(_error!, style: context.sizes.meta(colors.error)),
                  TextField(
                    controller: _title,
                    readOnly: _busy,
                    onChanged: _changed,
                    style: context.sizes.input(context.sizes.title(colors.textPrimary)),
                    decoration: colors.inputDecoration(hint: s.todoTitle),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _body,
                      readOnly: _busy,
                      onChanged: _changed,
                      style: context.sizes.input(context.sizes.body(colors.textBody)),
                      expands: true,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: colors.inputDecoration(hint: s.noteBody),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
