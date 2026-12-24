import 'package:material_ui/material_ui.dart';

import 'domo_avatar.dart';
import 'task_row.dart';
import 'theme.dart';

/// 头像到名字的距离，也是话题的缩进：话题的图标对齐 Domo 的名字。
const agentStep = DomoAvatar.size + 10;

/// 任务页里的一个 Domo，两种视图共用。前面是头像，后面两行。
class AgentRow extends StatelessWidget {
  const AgentRow({
    required this.x,
    required this.avatar,
    required this.name,
    required this.unread,
    required this.trailing,
    super.key,
    this.text,
    this.count,
    this.open,
    this.toggle,
    this.toggleLabel,
    this.dim = false,
    this.onTap,
    this.onLongPress,
  });

  final double x;
  final Widget avatar;
  final String name;
  final bool unread;

  /// 第一行行尾的电脑名、状态或时间。
  final List<Widget> trailing;

  /// 第二行：要决定什么、出错原因、正在做什么或最近的回复，由电脑取好。
  final String? text;

  /// 第二行行尾的话题数或派出数。没有 [text] 时写在第二行开头，两样都没有时只留第一行。
  final String? count;
  final bool? open;
  final VoidCallback? toggle;
  final String? toggleLabel;
  final bool dim;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final second = text ?? count;
    return RowFrame(
      x: x,
      padding: const EdgeInsets.symmetric(vertical: 9),
      open: open,
      toggle: toggle,
      toggleLabel: toggleLabel,
      toggleHeight: null,
      dim: dim,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Row(
        children: [
          SizedBox(
            width: agentStep,
            child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: avatar),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 1,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: unread ? FontWeight.w600 : null,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    RowEnd(trailing),
                  ],
                ),
                if (second != null)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          second,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: colors.textTertiary),
                        ),
                      ),
                      if (text != null && count != null) RowEnd([RowNote(count!)]),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
