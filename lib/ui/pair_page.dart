import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/connection.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/web_page.dart';
import 'app_shell.dart';
import 'away_page.dart';
import 'confirm.dart';
import 'card.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'scan_invite.dart';
import 'section.dart';
import 'theme.dart';
import 'workbench_page.dart';

/// 扫码和粘贴共用一次性邀请的校验和握手。扫码内容不写入输入框。
class PairPage extends StatefulWidget {
  const PairPage(this.computers, {this.invitation, super.key});

  final Computers computers;
  final String? invitation;

  @override
  State<PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<PairPage> {
  final _link = TextEditingController();
  final _pasteFocus = FocusNode();
  bool _busy = false;
  bool _keep = true;
  PairingFailure? _failure;
  bool _received = false;

  @override
  void initState() {
    super.initState();
    if (widget.invitation case final link?) _receive(link);
  }

  // 外部链接和剪贴板只预填，明确点确认才向电脑发一次性邀请。
  void _receive(String value) {
    _received = false;
    _link.clear();
    try {
      final link = PairingLink.parse(value.trim());
      if (kIsWeb && link.relay == null && !canDialLan) throw PairingFailure.needsRelay;
      _link.text = value.trim();
      _received = true;
      _failure = null;
    } on FormatException {
      _failure = PairingFailure.invalid;
    } on PairingFailure catch (failure) {
      _failure = failure;
    }
  }

  Future<void> _paste() async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Exception {
      // 没有剪贴板权限时仍可长按输入框粘贴。
    }
    if (!mounted || _busy) return;
    if (text != null && text.trim().isNotEmpty) setState(() => _receive(text!));
    if (!_received) _pasteFocus.requestFocus();
  }

  @override
  void dispose() {
    _pasteFocus.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    _pasteFocus.unfocus();
    final value = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ScanInvitePage()));
    if (!mounted || value == null) return;
    if (value.isEmpty) {
      _pasteFocus.requestFocus();
      return;
    }
    await _submit(value);
  }

  Future<void> _submit([String? scan]) async {
    if (_busy) return;
    if (_keep && !widget.computers.vault.keeps) {
      final strings = Strings.of(context);
      final keep = await showConfirm(
        context,
        title: strings.pairKeepAsk,
        body: strings.pairKeepAskBody,
        decline: strings.pairKeepDecline,
        action: strings.pairKeepAccept,
      );
      if (!mounted || keep == null) return;
      _keep = keep;
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      final strings = Strings.of(context);
      final computers = widget.computers;
      final computer = await computers.pair(scan ?? _link.text, keep: _keep);
      // 第一台电脑配对后首页自己会换成任务列表。用户可以直接开始对话，也可以稍后验证。
      if (mounted && navigator.canPop()) navigator.pop();
      if (!messenger.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 8),
          content: Text(strings.awayPaired(computer.host.name)),
          action: SnackBarAction(
            label: strings.awayTitle,
            onPressed: () {
              if (navigator.mounted && computers.all.contains(computer)) {
                navigator.push(MaterialPageRoute<void>(builder: (_) => AwayPage(computer)));
              }
            },
          ),
        ),
      );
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
    final body = context.sizes.meta(colors.textSecondary);
    final canScan = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                Row(
                  spacing: 12,
                  children: [
                    if (Navigator.canPop(context) && AppShell.backOf(context))
                      RoundButton(
                        LineIcons.caretLeft,
                        label: strings.back,
                        raised: true,
                        onPressed: () => Navigator.pop(context),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: PageTitle(strings.pairTitle),
                      ),
                    ),
                  ],
                ),
                if (widget.computers.all.isEmpty && widget.computers.pendingTodos.isNotEmpty)
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(builder: (_) => WorkbenchPage(widget.computers)),
                    ),
                    child: Text('${strings.workbench} · ${strings.todoQueued}'),
                  ),
                if (_received) ...[
                  PageCard(
                    child: ListTile(
                      leading: const LineIcon(LineIcons.linkSimple),
                      title: Text(strings.pairReceived),
                      trailing: TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _link.clear();
                                _received = false;
                                _failure = null;
                              }),
                        child: Text(strings.pairReplace),
                      ),
                    ),
                  ),
                ] else ...[
                  Text(switch (canScan) {
                    true when kIsWeb => strings.pairWebScanHelp,
                    true => strings.pairSteps,
                    false when kIsWeb => strings.pairWebHelp,
                    false => strings.pasteOnlyHelp,
                  }, style: body),
                  if (canScan) ...[
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      icon: const LineIcon(LineIcons.qrCode),
                      label: Text(strings.pairScan),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                      onPressed: _busy ? null : _scan,
                    ),
                  ],
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _paste,
                    icon: const LineIcon(LineIcons.linkSimple),
                    label: Text(strings.pairPaste),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  ),
                  const SizedBox(height: 12),
                  PageCard(
                    child: TextField(
                      controller: _link,
                      focusNode: _pasteFocus,
                      enabled: !_busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: (_) => setState(() => _failure = null),
                      style: context.sizes.input(context.sizes.meta(colors.textPrimary)),
                      decoration: InputDecoration(
                        hintText: strings.pairLinkLabel,
                        hintStyle: TextStyle(color: colors.textTertiary),
                        border: const OutlineInputBorder(borderRadius: TenonRadius.lg, borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Text(strings.pairLimits, style: context.sizes.meta(colors.textTertiary)),
                if (_failure case final failure?) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.md),
                      child: Text(_describe(strings, failure), style: body.copyWith(color: colors.error)),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                PageCard(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Text(strings.pairGrants, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
                        for (final grant in [strings.pairGrantTasks, strings.pairGrantProjects, strings.pairGrantReach])
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: LineIcon(LineIcons.check, size: 17, color: colors.link),
                              ),
                              Expanded(child: Text(grant, style: body)),
                            ],
                          ),
                        Text(strings.pairDenies, style: context.sizes.meta(colors.textTertiary)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy || _link.text.trim().isEmpty ? null : () => _submit(),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    disabledBackgroundColor: colors.raised,
                  ),
                  child: Text(_busy ? strings.pairBusy : strings.pairSubmit),
                ),
                if (widget.computers.vault case final vault when vault.askFirst) ...[
                  const SizedBox(height: 16),
                  if (vault.keeps)
                    Text(strings.pairKept, style: context.sizes.meta(colors.textTertiary))
                  else
                    PageCard(
                      child: CheckboxListTile(
                        value: _keep,
                        onChanged: _busy ? null : (keep) => setState(() => _keep = keep!),
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          strings.pairKeep,
                          style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                        ),
                        subtitle: Text(strings.pairKeepRisk, style: body),
                      ),
                    ),
                ],
              ],
            ),
          ),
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
    PairingFailure.unreachable => strings.pairConnectFailed,
    PairingFailure.relayUnreachable => strings.relayUnreachable,
    PairingFailure.relayLimited => strings.relayLimited,
    PairingFailure.relayUnsupported => strings.relayUnsupported,
    PairingFailure.offline => strings.computerOffline,
    PairingFailure.needsRelay => strings.pairNeedsRelay,
  };
}
