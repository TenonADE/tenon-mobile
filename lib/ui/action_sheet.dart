import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'theme.dart';

/// 底部菜单里的一项。有 [items] 时点开下一层，否则收起菜单并执行 [onTap]。
class SheetItem {
  const SheetItem(
    this.label, {
    this.icon,
    this.note,
    this.checked = false,
    this.divided = false,
    this.items,
    this.detail,
    this.onTap,
  });

  final String label;
  final IconData? icon;

  /// 写在行尾的补充，例如提醒时间。
  final String? note;
  final bool checked;

  /// 上面有一条分隔线。
  final bool divided;
  final List<SheetItem>? items;

  /// 点开后写在标题下面的说明。
  final String? detail;
  final VoidCallback? onTap;
}

/// 从底部弹出菜单，[detail] 是标题下面的说明。
Future<void> showActionSheet(BuildContext context, String title, List<SheetItem> items, {String? detail}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => _ActionSheet(title, detail, items),
    );

class _ActionSheet extends StatefulWidget {
  const _ActionSheet(this.title, this.detail, this.items);

  final String title;
  final String? detail;
  final List<SheetItem> items;

  @override
  State<_ActionSheet> createState() => _ActionSheetState();
}

class _ActionSheetState extends State<_ActionSheet> {
  /// 点开的那一项，为 null 时在第一层。
  SheetItem? _opened;

  void _tap(SheetItem item) {
    if (item.items != null) return setState(() => _opened = item);
    Navigator.pop(context);
    item.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final small = context.sizes.ui(colors.textTertiary);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Text(
              _opened?.label ?? widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small.copyWith(fontWeight: FontWeight.w500),
            ),
          ),
          if (_opened == null ? widget.detail : _opened!.detail case final detail?)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Text(detail, style: small),
            ),
          for (final item in _opened?.items ?? widget.items) ...[
            if (item.divided) Divider(height: 9, thickness: 1, indent: 14, endIndent: 14, color: colors.borderSubtle),
            InkWell(
              onTap: () => _tap(item),
              borderRadius: TenonRadius.md,
              child: Container(
                constraints: const BoxConstraints(minHeight: 50),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  spacing: 14,
                  children: [
                    if (item.icon case final icon?)
                      Icon(icon, size: context.sizes.iconToolbar, color: colors.textSecondary),
                    Expanded(
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 14,
                        children: [
                          Text(item.label, style: context.sizes.ui(colors.textPrimary)),
                          if (item.note case final note?) Text(note, style: small),
                        ],
                      ),
                    ),
                    if (item.items != null) Icon(PhosphorIcons.caretRight, size: 14, color: colors.textTertiary),
                    if (item.checked) Icon(PhosphorIcons.check, size: context.sizes.icon, color: colors.link),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
