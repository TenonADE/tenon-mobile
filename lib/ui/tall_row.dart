import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import '../state/tasks.dart';
import 'avatar_set.dart';
import 'domo_avatar.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'task_row.dart';
import 'theme.dart';

/// 头像到文字的距离。
const tallGap = 12.0;

/// 前面是头像的两行：Domo，活动视图里的对话，和“需要你”里的事。
class TallRow extends StatelessWidget {
  const TallRow({
    required this.x,
    required this.avatar,
    required this.name,
    required this.below,
    super.key,
    this.beside,
    this.time,
    this.end = const [],
    this.open = false,
    this.toggle,
    this.toggleLabel,
    this.dim = false,
    this.onTap,
    this.onLongPress,
  });

  /// 头像的左缘。
  final double x;
  final Widget avatar;
  final String name;

  /// 跟在名字后面的小字，地方太窄时不写。
  final String? beside;
  final String? time;

  /// 第二行。
  final Widget below;

  /// 第二行行尾的状态和小图标。
  final List<Widget> end;

  /// 展开子对话，不为 null 时行尾有箭头，点整个右侧都算。
  final VoidCallback? toggle;
  final String? toggleLabel;
  final bool open;
  final bool dim;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final meta = sizes.meta(colors.textTertiary);
    final row = RowFrame(
      x: x,
      height: sizes.rowTall,
      padding: const EdgeInsets.symmetric(vertical: 8),
      dim: dim,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Row(
        spacing: tallGap,
        children: [
          avatar,
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 1,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, constraints) => Row(
                          spacing: 6,
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                              ),
                            ),
                            if (beside case final beside? when constraints.maxWidth > 160)
                              ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.45),
                                child: Text(beside, maxLines: 1, overflow: TextOverflow.ellipsis, style: meta),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (time case final time?)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(time, style: meta),
                      ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: DefaultTextStyle.merge(
                        style: meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        child: below,
                      ),
                    ),
                    if (end.isNotEmpty || toggle != null)
                      RowEnd([
                        ...end,
                        if (toggle != null)
                          Icon(
                            open ? PhosphorIcons.caretDown : PhosphorIcons.caretRight,
                            size: 14,
                            color: colors.textTertiary,
                          ),
                      ]),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (toggle == null) return row;
    return Stack(
      children: [
        row,
        Positioned(
          top: 0,
          bottom: 0,
          right: 0,
          width: 76,
          child: Semantics(
            button: true,
            expanded: open,
            label: toggleLabel,
            child: InkWell(onTap: toggle),
          ),
        ),
      ],
    );
  }
}

/// 对话的头像：Domo 是自己的形象，其他是所在项目，右下角嵌助手图标。[behind] 是所在的底色。
class TaskFace extends StatelessWidget {
  const TaskFace(
    this.computer,
    this.session, {
    required this.project,
    required this.harness,
    required this.isAgent,
    required this.size,
    required this.behind,
    super.key,
    this.mood = AvatarMood.idle,
  });

  TaskFace.of(Task task, {required double size, required Color behind, AvatarMood mood = AvatarMood.idle, Key? key})
    : this(
        task.computer,
        task.session,
        project: task.project,
        harness: task.harness,
        isAgent: task.isAgent,
        size: size,
        behind: behind,
        mood: mood,
        key: key,
      );

  final Computer computer;
  final Session session;
  final Project? project;
  final String? harness;
  final bool isAgent;
  final double size;
  final Color behind;
  final AvatarMood mood;

  @override
  Widget build(BuildContext context) => isAgent
      ? DomoAvatar(
          session.superAgentSettings?.avatar,
          id: session.id,
          image: computer.avatarOf(session),
          mood: mood,
          size: size,
          behind: behind,
        )
      : ProjectFace(project, size: size, image: computer.imageOf(project), harness: harness, behind: behind);
}

/// 行尾的时间：今天的写几点几分，更早的写过了多久。没有活动过的不写。
String? clock(int at, DateTime now) {
  if (at == 0) return null;
  final time = DateTime.fromMillisecondsSinceEpoch(at);
  if (!DateUtils.isSameDay(time, now)) return shortAgo(at, now);
  String two(int part) => '$part'.padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}';
}

/// 最短的写法，例如“5m”“3h”“2d”，不到一分钟也算 1m。
String shortAgo(int at, DateTime now) {
  final elapsed = now.difference(DateTime.fromMillisecondsSinceEpoch(at));
  if (elapsed.inHours < 1) return '${elapsed.inMinutes < 1 ? 1 : elapsed.inMinutes}m';
  return elapsed.inDays < 1 ? '${elapsed.inHours}h' : '${elapsed.inDays}d';
}

/// 两行里的“项目 · 分支 · 电脑”，窄了先缩短分支。
class WhereLine extends StatelessWidget {
  const WhereLine({required this.project, required this.computer, super.key, this.branch});

  final String project;
  final String? branch;
  final Computer computer;

  static const _dot = SizedBox(width: 12, child: Text('·', textAlign: TextAlign.center));

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(context).style;
      final machine = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        children: [
          PlaceIcon(computer.icon, fallback: PhosphorIcons.monitor, size: style.fontSize!, color: style.color),
          Flexible(child: Text(computer.host.name)),
        ],
      );
      final branch = this.branch;
      if (branch == null) {
        return Row(
          children: [
            Flexible(child: Text(project)),
            _dot,
            Flexible(child: machine),
          ],
        );
      }
      // 项目名和电脑名各自最多占这么宽，其余给分支。
      final most = BoxConstraints(maxWidth: max(0, constraints.maxWidth - 24) * 0.4);
      return Row(
        children: [
          ConstrainedBox(constraints: most, child: Text(project)),
          _dot,
          Flexible(child: Text(branch)),
          _dot,
          ConstrainedBox(constraints: most, child: machine),
        ],
      );
    },
  );
}
