import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'theme.dart';

/// 分叉出来的对话的开头，写明从哪个对话分出，点开回到那里。
class ForkMark extends StatefulWidget {
  const ForkMark(this.from, {super.key});

  final ForkedFrom from;

  @override
  State<ForkMark> createState() => _ForkMarkState();
}

class _ForkMarkState extends State<ForkMark> {
  /// 原对话归档后不在列表里，单独读到的。
  Session? _unlisted;

  late final Computer _computer = SessionScope.of(context).computer;

  /// 连上后再读一次，之前可能没读到。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (RequestScope.of(context).online && _unlisted == null && _computer.find(widget.from.sessionId) == null) _read();
  }

  Future<void> _read() async {
    try {
      final page = await _computer.client.request<Snapshot>(GetSnapshot(sessionId: widget.from.sessionId, limit: 1));
      if (mounted) setState(() => _unlisted = page.entities.whereType<Session>().firstOrNull);
    } on Exception catch (error) {
      debugPrint('读取原对话失败: $error');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _computer,
    builder: (context, _) {
      final strings = Strings.of(context);
      final colors = context.colors;
      final listed = _computer.find(widget.from.sessionId);
      final session = listed?.session ?? _unlisted;
      final title = session?.title ?? '';
      return Center(
        child: Material(
          color: colors.glass,
          borderRadius: TenonRadius.xl,
          child: InkWell(
            borderRadius: TenonRadius.xl,
            onTap: session == null ? null : () => SessionPage.open(context, listed?.computer ?? _computer, session),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(PhosphorIcons.gitBranch, size: 16, color: colors.textSecondary),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(strings.forkHere, style: context.sizes.meta(colors.textPrimary, weight: FontWeight.w600)),
                        Text(
                          title.isEmpty ? strings.forkUnnamed : strings.fromChat(title),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.sizes.meta(colors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (session != null) Icon(PhosphorIcons.caretRight, size: 14, color: colors.textTertiary),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
