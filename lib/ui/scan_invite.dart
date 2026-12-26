import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/strings.dart';
import 'section.dart';
import 'theme.dart';

/// 仅在本页存在时持有相机。用插件自带控制器随前后台和页面销毁启停。
class ScanInvitePage extends StatelessWidget {
  const ScanInvitePage({super.key});

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PageBar(strings.pairScan),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: TenonRadius.lg,
                        child: MobileScanner(
                          onDetect: (capture) {
                            // 返回动画中仍可能收到下一帧，不能把下层页面一起弹出。
                            if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
                            for (final code in capture.barcodes) {
                              if (code.format != BarcodeFormat.qrCode) continue;
                              final value = code.rawValue;
                              if (value == null || value.isEmpty) continue;
                              Navigator.pop(context, value);
                              return;
                            }
                          },
                          // 仅在预览可用时显示对准提示，拒绝相机权限时保留粘贴入口。
                          overlayBuilder: (_, _) => IgnorePointer(
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.raised.withValues(alpha: 0.92),
                                    borderRadius: TenonRadius.md,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    child: Text(
                                      strings.pairScanNote,
                                      style: sizes.meta(colors.textPrimary),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          errorBuilder: (_, error) => ColoredBox(
                            color: colors.raised,
                            child: Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  error.errorCode == MobileScannerErrorCode.permissionDenied
                                      ? strings.pairCameraDenied
                                      : strings.pairNoCamera,
                                  style: sizes.ui(colors.textPrimary),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              icon: const Icon(PhosphorIcons.linkSimple),
              label: Text(strings.pairPaste),
              style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
              onPressed: () => Navigator.pop(context, ''),
            ),
          ],
        ),
      ),
    );
  }
}
