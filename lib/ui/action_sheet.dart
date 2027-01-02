import 'package:material_ui/material_ui.dart';

import 'line_icon.dart';
import 'theme.dart';

/// 底部菜单里的一项。有 [items] 时点开下一层，否则收起菜单并执行 [onTap]。
class SheetItem {
  const SheetItem(
    this.label, {
    this.icon,
    this.leading,
    this.trailing,
    this.note,
    this.checked = false,
    this.toggled,
    this.enabled = true,
    this.divided = false,
    this.danger = false,
    this.items,
    this.detail,
    this.onTap,
  });

  final String label;
  final LineIconData? icon;

  /// 代替 [icon] 的图标，和跟在名字后面的内容。
  final Widget? leading;
  final Widget? trailing;

  /// 写在行尾的补充，例如提醒时间。
  final String? note;
  final bool checked;

  /// 行尾显示成开关，点整行切换。
  final bool? toggled;
  final bool enabled;

  /// 上面有一条分隔线。
  final bool divided;

  /// 删除这类不能撤销的。
  final bool danger;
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
            MergeSemantics(
              child: InkWell(
                onTap: item.enabled ? () => _tap(item) : null,
                borderRadius: TenonRadius.md,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    spacing: 14,
                    children: [
                      ?item.leading,
                      if (item.icon case final icon?)
                        LineIcon(
                          icon,
                          size: context.sizes.iconToolbar,
                          color: item.danger && item.enabled ? colors.error : colors.textSecondary,
                        ),
                      Expanded(
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 14,
                          children: [
                            Text(
                              item.label,
                              style: item.enabled
                                  ? context.sizes.ui(item.danger ? colors.error : colors.textPrimary)
                                  : small,
                            ),
                            if (item.note case final note?) Text(note, style: small),
                            ?item.trailing,
                          ],
                        ),
                      ),
                      if (item.items != null) LineIcon(LineIcons.caretRight, size: 16, color: colors.textTertiary),
                      if (item.checked) LineIcon(LineIcons.check, size: context.sizes.icon, color: colors.link),
                      if (item.toggled case final on?)
                        ExcludeFocus(
                          child: IgnorePointer(
                            child: Switch(value: on, onChanged: item.enabled ? (_) {} : null),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
