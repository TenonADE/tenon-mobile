import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/outbox.dart';
import 'action_sheet.dart';
import 'card.dart';
import 'line_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 可用高度很少时，从按钮行打开同一个队列，不挤掉输入框。
class QueueTray extends StatelessWidget {
  const QueueTray(this.chat, {super.key, this.height});

  final Conversation chat;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    if (height == null) {
      return IconButton(
        tooltip: strings.queueTitle,
        icon: LineIcon(LineIcons.clock, size: context.sizes.iconToolbar, color: context.colors.textSecondary),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          builder: (context) => SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge([chat, chat.computer]),
              builder: (context, _) {
                if (chat.box.items.every((item) => item.direct)) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (context.mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
                  });
                }
                return _list(context);
              },
            ),
          ),
        ),
      );
    }
    final rows = (height! / 240).floor().clamp(1, 3);
    return Padding(
      padding: const EdgeInsets.only(bottom: SpaceTokens.space8),
      child: CardBox(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: rows * max(48.0, context.sizes.button)),
          child: _list(context),
        ),
      ),
    );
  }

  Widget _action(BuildContext context, String label, VoidCallback? onTap) => Semantics(
    button: true,
    enabled: onTap != null,
    child: InkWell(
      onTap: onTap,
      borderRadius: TenonRadius.md,
      child: Container(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space8),
        alignment: Alignment.center,
        child: Text(
          label,
          style: context.sizes.meta(
            onTap == null ? context.colors.textTertiary : context.colors.link,
            weight: FontWeight.w600,
          ),
        ),
      ),
    ),
  );

  Widget _list(BuildContext context) {
    final strings = Strings.of(context);
    final items = chat.box.items.where((item) => !item.direct).toList();
    final paused = chat.box.paused;
    return Semantics(
      label: strings.queueTitle,
      child: ListView.builder(
        primary: false,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: items.length + (paused ? 1 : 0),
        itemBuilder: (context, index) {
          if (paused && index == 0) {
            return Padding(
              padding: const EdgeInsets.only(left: SpaceTokens.space12),
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: strings.queuePaused,
                      child: Text(
                        MediaQuery.textScalerOf(context).scale(300) > MediaQuery.sizeOf(context).width
                            ? strings.queueTitle
                            : strings.queuePaused,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.meta(context.colors.textSecondary),
                      ),
                    ),
                  ),
                  _action(context, strings.queueResume, chat.live ? () => chat.pump(resume: true) : null),
                ],
              ),
            );
          }
          final item = items[paused ? index - 1 : index];
          return _row(context, item);
        },
      ),
    );
  }

  Widget _row(BuildContext context, Queued item) {
    final colors = context.colors;
    final sizes = context.sizes;
    final strings = Strings.of(context);
    final mode = chat.mode(item.text, item.needsSteerReferences, startsTodo: item.startsTodo);
    final text = [
      for (final m in item.mentions.where((m) => m.pinned)) m.title,
      if (item.answers case final answers?) strings.queueAnswers(answers.answered),
      if (item.text.isNotEmpty) item.text else if (item.files.isNotEmpty) item.files.first.name,
    ].join(' · ');
    final action = mode == SendMode.steer ? strings.queueNow : strings.queueSend;
    final status = !chat.showLive
        ? strings.queueUnconfirmed
        : item.sent is SteerTurn
        ? strings.queueSteering
        : strings.queueSending;
    final canSend = chat.canPost(item);
    final edit = chat.switching ? null : () => chat.remove(item, edit: true);
    void remove() => chat.remove(item);
    void send() => chat.sendNow(item);
    void menu() => showActionSheet(context, strings.queueTitle, [
      if (mode != SendMode.queue) SheetItem(action, icon: LineIcons.arrowUp, onTap: canSend ? send : null),
      SheetItem(strings.queueEdit, icon: LineIcons.pencilSimple, onTap: edit),
      SheetItem(strings.remove, icon: LineIcons.x, onTap: remove),
    ], detail: text);
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < MediaQuery.textScalerOf(context).scale(300);
        return InkWell(
          onTap: item.sent == null ? menu : null,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.only(left: SpaceTokens.space12, right: SpaceTokens.space4),
            child: Row(
              children: [
                LineIcon(LineIcons.clock, size: sizes.icon, color: colors.textSecondary),
                const SizedBox(width: SpaceTokens.space8),
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sizes.meta(colors.textPrimary),
                  ),
                ),
                if (item.files.isNotEmpty) ...[
                  LineIcon(LineIcons.paperclip, size: sizes.icon, color: colors.textSecondary),
                  Text('${item.files.length}', style: sizes.meta(colors.textSecondary)),
                ],
                if (item.sent != null)
                  Flexible(
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sizes.meta(colors.textSecondary),
                    ),
                  )
                else if (narrow)
                  IconButton(
                    tooltip: strings.queueTitle,
                    onPressed: menu,
                    icon: LineIcon(LineIcons.dotsThree, size: sizes.iconToolbar, color: colors.textSecondary),
                  )
                else ...[
                  if (mode != SendMode.queue) _action(context, action, canSend ? send : null),
                  IconButton(
                    tooltip: strings.queueEdit,
                    onPressed: edit,
                    icon: LineIcon(LineIcons.pencilSimple, size: sizes.icon, color: colors.textSecondary),
                  ),
                  IconButton(
                    tooltip: strings.remove,
                    onPressed: remove,
                    icon: LineIcon(LineIcons.x, size: sizes.icon, color: colors.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
