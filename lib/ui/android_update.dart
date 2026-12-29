import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../l10n/strings.dart';
import '../state/android_update.dart';
import '../state/apk_web.dart' if (dart.library.io) '../state/apk_io.dart';
import 'action_sheet.dart';
import 'confirm.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

class AndroidUpdateSection extends StatelessWidget {
  const AndroidUpdateSection(this.updates, {super.key});
  final AndroidUpdates updates;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => Section(
        title: strings.appUpdates,
        divided: true,
        children: [
          SettingRow(
            updates.checking ? strings.appChecking : strings.runtimeCheckUpdate,
            onTap: updates.checking ? null : () => checkAndroidUpdate(context, updates),
          ),
          SettingRow(
            strings.appChannel,
            value: strings.appChannelName(updates.channel.name),
            onTap: () => showActionSheet(context, strings.appChannel, [
              for (final channel in UpdateChannel.values)
                SheetItem(
                  strings.appChannelName(channel.name),
                  checked: channel == updates.channel,
                  onTap: () => updates.save(selected: channel),
                ),
            ]),
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
            title: Text(strings.appAutoCheck, style: context.sizes.ui(context.colors.textPrimary)),
            subtitle: Text(strings.appAutoHint, style: context.sizes.meta(context.colors.textSecondary)),
            value: updates.automatic,
            onChanged: (enabled) => updates.save(enabled: enabled),
          ),
        ],
      ),
    );
  }
}

String _reason(Strings strings, Object error, String fallback) => switch (error) {
  UpdateFailure.manifest || FormatException() => strings.appInvalidManifest,
  UpdateFailure.size => strings.appWrongSize,
  UpdateFailure.checksum => strings.appWrongHash,
  UpdateFailure.package => strings.appWrongPackage,
  UpdateFailure.installer => strings.appInstallFailed,
  _ => fallback,
};

Future<void> checkAndroidUpdate(BuildContext context, AndroidUpdates updates, {bool startup = false}) async {
  if (updates.checking) return;
  final channel = updates.channel;
  final strings = Strings.of(context);
  final messenger = ScaffoldMessenger.of(context);
  updates.setChecking(true);
  final client = http.Client();
  AndroidRelease? release;
  try {
    if (startup && !await updates.claimStartup(DateTime.now())) return;
    final app = await PackageInfo.fromPlatform();
    release = await AndroidRelease.latest(
      client,
      channel,
      app.version,
      int.parse(app.buildNumber),
    ).timeout(const Duration(seconds: 30));
  } catch (error) {
    if (!startup && context.mounted && channel == updates.channel) {
      messenger.showSnackBar(SnackBar(content: Text(_reason(strings, error, strings.appCheckFailed))));
    }
    return;
  } finally {
    client.close();
    updates.setChecking(false);
  }
  if (!context.mounted || channel != updates.channel || (startup && !updates.automatic)) return;
  if (release == null) {
    if (!startup) messenger.showSnackBar(SnackBar(content: Text(strings.appCurrent)));
    return;
  }
  final accepted = await showConfirm(
    context,
    title: strings.appAvailable(release.version),
    body: strings.appInstallHint,
    action: strings.appUpdateAction,
  );
  if (accepted != true || !context.mounted) return;
  final reason = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DownloadDialog(release!),
  );
  if (reason != null && messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(reason)));
}

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog(this.release);
  final AndroidRelease release;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  final _cancel = Completer<void>();
  int _percent = 0;

  @override
  void initState() {
    super.initState();
    _download();
  }

  Future<void> _download() async {
    String? reason;
    try {
      await installUpdate(widget.release, _cancel, (progress) {
        final percent = (progress * 100).floor();
        if (mounted && percent != _percent) setState(() => _percent = percent);
      });
    } catch (error) {
      if (mounted && !_cancel.isCompleted) {
        final strings = Strings.of(context);
        reason = _reason(strings, error, strings.appDownloadFailed);
      }
    }
    if (mounted) Navigator.pop(context, reason);
  }

  @override
  void dispose() {
    if (!_cancel.isCompleted) _cancel.complete();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(SpaceTokens.space16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: SpaceTokens.space12,
            children: [
              Text(
                _percent == 100 ? strings.appVerifying : strings.appDownloadProgress(_percent),
                style: context.sizes.ui(context.colors.textPrimary),
              ),
              LinearProgressIndicator(value: _percent / 100, color: context.colors.accent),
              TextButton(
                onPressed: _cancel.isCompleted ? null : () => setState(() => _cancel.complete()),
                child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
