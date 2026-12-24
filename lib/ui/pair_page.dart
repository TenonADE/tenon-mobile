import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import 'theme.dart';

/// 粘贴邀请链接配对。链接只留在输入框里，不保存也不写日志。
class PairPage extends StatefulWidget {
  const PairPage(this.computers, {super.key});

  final Computers computers;

  @override
  State<PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<PairPage> {
  final _link = TextEditingController();
  bool _busy = false;
  PairingFailure? _failure;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await widget.computers.pair(_link.text);
      // 第一台电脑配对后首页自己会换成任务列表。
      if (mounted) await Navigator.maybePop(context);
    } on PairingFailure catch (failure) {
      if (mounted) setState(() => _failure = failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final body = TextStyle(fontSize: 13, height: 1.6, color: colors.textSecondary);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                if (Navigator.canPop(context))
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: strings.back,
                    icon: Icon(Icons.chevron_left, color: colors.textPrimary),
                  ),
                Text(
                  strings.pairTitle,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: colors.textPrimary),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(strings.pairSteps, style: body),
            const SizedBox(height: 16),
            TextField(
              controller: _link,
              enabled: !_busy,
              minLines: 3,
              maxLines: 5,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() => _failure = null),
              style: TextStyle(fontSize: 13, color: colors.textPrimary),
              decoration: InputDecoration(
                labelText: strings.pairLinkLabel,
                floatingLabelBehavior: FloatingLabelBehavior.always,
                hintText: 'tenon://pair?…',
                hintStyle: TextStyle(color: colors.textTertiary),
                filled: true,
                fillColor: colors.sunken,
                border: const OutlineInputBorder(borderRadius: TenonRadius.xl),
                enabledBorder: OutlineInputBorder(
                  borderRadius: TenonRadius.xl,
                  borderSide: BorderSide(color: colors.borderDefault),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(strings.pairLimits, style: body.copyWith(fontSize: 12, color: colors.textTertiary)),
            if (_failure case final failure?) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.xl),
                  child: Text(_describe(strings, failure), style: body.copyWith(color: colors.error)),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: TenonRadius.xxl,
                border: Border.all(color: colors.borderDefault),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Text(
                    strings.pairGrants,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: colors.textPrimary),
                  ),
                  for (final grant in [strings.pairGrantTasks, strings.pairGrantProjects, strings.pairGrantReach])
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(Icons.check, size: 15, color: colors.accent),
                        ),
                        Expanded(child: Text(grant, style: body)),
                      ],
                    ),
                  Text(strings.pairDenies, style: body.copyWith(fontSize: 12, color: colors.textTertiary)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy || _link.text.trim().isEmpty ? null : _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                shape: const RoundedRectangleBorder(borderRadius: TenonRadius.xl),
              ),
              child: Text(_busy ? strings.pairBusy : strings.pairSubmit),
            ),
          ],
        ),
      ),
    );
  }

  static String _describe(Strings strings, PairingFailure failure) => switch (failure) {
    PairingFailure.invalid => strings.pairInvalid,
    PairingFailure.expired => strings.pairExpired,
    PairingFailure.used => strings.pairUsed,
    PairingFailure.revoked => strings.pairRevoked,
    PairingFailure.refused => strings.pairRefused,
    PairingFailure.incompatible => strings.pairIncompatible,
    PairingFailure.unreachable => strings.pairUnreachable,
    PairingFailure.relayUnreachable => strings.relayUnreachable,
    PairingFailure.relayLimited => strings.relayLimited,
    PairingFailure.relayUnsupported => strings.relayUnsupported,
    PairingFailure.offline => strings.computerOffline,
  };
}
