import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/model_config.dart';
import '../state/usage.dart';
import 'agent_picker.dart';
import 'choose.dart';
import 'handoff_entries.dart';
import 'item_rows.dart';
import 'runtime_info.dart';
import 'theme.dart';
import 'tokens.gen.dart';

class HandoffHint extends StatelessWidget {
  const HandoffHint(this.chat, {super.key});
  final Conversation chat;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final computer = chat.computer!;
    final next = chat.handoff.runtime!;
    final peer = chat.handoff.remote?.peerId;
    final agent = runtimeDisplayName(next, computer.runtimes);
    final name = peer == null ? agent : s.handoffRemoteName(computer.remoteName(peer) ?? s.otherComputer, agent);
    final online = computer.usable && chat.live;
    final problem = !computer.buffering && (!computer.usable || !chat.showLive)
        ? s.attachmentOffline
        : !chat.switchSupported
        ? s.handoffOld
        : online && !computer.refreshingRemotes && !chat.targetAvailable && !chat.switching
        ? remoteProblem(s, computer) ?? s.remoteMissing
        : chat.switchBusy && !chat.switching
        ? s.handoffBusy(name)
        : null;
    final hint =
        problem ??
        (!chat.inPlace
            ? s.handoffHint(name)
            : chat.timeline?.spoken == true
            ? s.handoffSwitch(name)
            : s.handoffSwitchBlank(name));
    final session = chat.session;
    final before = chat.handoff.before ?? session?.config;
    final after = session == null ? null : chat.configOf(session);
    final mode = modeFor(next, after?.permissionMode);
    final from = chat.runtime;
    final previous = before?.permissionMode;
    final changed =
        (from == null ? previous : modeFor(from, previous)) != mode ||
        (before?.planMode == true) != (after?.planMode == true);
    final permission = after?.planMode == true ? s.permissionMode('plan') : modeName(s, mode);
    final style = context.sizes.meta(context.colors.textSecondary);
    final button = TextButton.styleFrom(
      minimumSize: const Size(48, 36),
      padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space8, vertical: SpaceTokens.space4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.only(left: SpaceTokens.space8),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                text: hint,
                children: [
                  if (changed && problem == null)
                    TextSpan(
                      text: ' · ${s.handoffPermission(permission)}',
                      style: style.copyWith(color: context.colors.error),
                    ),
                ],
              ),
              style: style,
            ),
          ),
          if (!chat.inPlace && online && chat.switchSupported)
            TextButton(
              style: button,
              onPressed: chat.sending ? null : () => _preview(context),
              child: Text(s.handoffPreview),
            ),
          TextButton(
            style: button,
            onPressed: chat.sending ? null : chat.keepAgent,
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
        ],
      ),
    );
  }

  void _preview(BuildContext context) {
    final s = Strings.of(context);
    final computer = chat.computer!;
    final preview = computer.client.request<HandoffPreview>(PreviewHandoff(sessionId: chat.sessionId));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: FutureBuilder(
          future: preview,
          builder: (context, result) {
            final value = result.data;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(SpaceTokens.space16),
              children: [
                Text(s.handoffPreviewTitle, style: context.sizes.title(context.colors.textPrimary)),
                const SizedBox(height: SpaceTokens.space8),
                if (result.hasError)
                  Text(s.handoffPreviewFailed('${result.error}'), style: context.sizes.meta(context.colors.error))
                else if (value == null)
                  const Center(child: Spinner())
                else ...[
                  Text(
                    s.handoffPreviewHint(compactTokens(value.estimatedTokens)),
                    style: context.sizes.meta(context.colors.textSecondary),
                  ),
                  const SizedBox(height: SpaceTokens.space8),
                  ContextSections(computer, value.sections),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
