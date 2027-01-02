import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import '../state/tasks.dart';
import 'avatar_set.dart';
import 'domo_avatar.dart';
import 'fold.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'task_row.dart';
import 'theme.dart';

/// 头像到文字的距离。
const tallGap = 12.0;

/// 前面是头像的两行。Domo 和搜索结果用大的一档，状态视图、“需要你”、稍后提醒和更早里的对话用小的（[medium]）。
///
/// 两档的头像都在同样宽的一列里居中，文字左缘因此对齐。
class TallRow extends StatelessWidget {
  const TallRow({
    required this.x,
    required this.avatar,
    required this.name,
    required this.below,
    super.key,
    this.medium = false,
    this.emphasized = true,
    this.beside,
    this.time,
    this.end = const [],
    this.topics,
    this.open = false,
    this.toggle,
    this.toggleLabel,
    this.dim = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  /// 大的一档头像的左缘。
  final double x;
  final Widget avatar;
  final bool medium;
  final bool emphasized;
  final String name;

  /// 跟在名字后面的小字，放不下时另起一行。
  final String? beside;
  final String? time;

  /// 第二行。
  final Widget below;

  /// 第二行行尾的状态和小图标。
  final List<Widget> end;

  /// Domo 的话题数，和箭头一起放在第二行末尾。
  final String? topics;

  /// 小的一档仍在头像前展开子对话。
  final VoidCallback? toggle;
  final String? toggleLabel;
  final bool open;
  final bool dim;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final meta = sizes.meta(colors.textTertiary);
    final topics = this.topics;
    final row = RowFrame(
      x: x,
      height: medium ? sizes.rowMedium : sizes.rowTall,
      open: medium ? open : null,
      toggle: medium ? toggle : null,
      toggleLabel: toggleLabel,
      padding: const EdgeInsets.symmetric(vertical: 6),
      dim: dim,
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Row(
        spacing: tallGap,
        children: [
          SizedBox(
            width: sizes.avatar,
            child: Center(heightFactor: 1, child: avatar),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 1,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sizes.ui(colors.textPrimary, weight: emphasized ? FontWeight.w600 : null),
                          ),
                          if (beside case final beside?)
                            Text(beside, maxLines: 2, overflow: TextOverflow.ellipsis, style: meta),
                        ],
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
                    if (end.isNotEmpty) RowEnd(end),
                    if (topics != null)
                      ExcludeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Row(
                            spacing: 2,
                            children: [
                              Text(topics, style: meta),
                              FoldCaret(open, size: 12, color: colors.textTertiary),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (topics == null) return row;
    // 单独的点击层向右和向下扩到行边，不占摘要的空间。
    final width = TextPainter.computeWidth(
      text: TextSpan(text: topics, style: DefaultTextStyle.of(context).style.merge(meta)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    return Stack(
      children: [
        row,
        Positioned(
          bottom: 0,
          right: 0,
          width: width + 2 + 12 + 16 + 4,
          height: 44,
          child: Semantics(
            button: true,
            expanded: open,
            label: toggleLabel,
            child: InkWell(onTap: toggle, onLongPress: onLongPress, onSecondaryTap: kIsWeb ? null : onLongPress),
          ),
        ),
      ],
    );
  }
}

/// 对话的头像：Domo 是自己的形象，其他是所在项目，右下角嵌 Agent 图标。
class TaskFace extends StatelessWidget {
  const TaskFace(
    this.computer,
    this.session, {
    required this.project,
    required this.harness,
    required this.isAgent,
    required this.size,
    super.key,
    this.mood = AvatarMood.idle,
    this.dimAgent = false,
  });

  TaskFace.of(Task task, {required double size, AvatarMood mood = AvatarMood.idle, bool dimAgent = false, Key? key})
    : this(
        task.computer,
        task.session,
        project: task.project,
        harness: task.harness,
        isAgent: task.isAgent,
        size: size,
        mood: mood,
        dimAgent: dimAgent,
        key: key,
      );

  final Computer computer;
  final Session session;
  final Project? project;
  final String? harness;
  final bool isAgent;
  final double size;
  final AvatarMood mood;

  /// 角上的 Agent 图标变暗，见 [Task.dimAgent]。
  final bool dimAgent;

  @override
  Widget build(BuildContext context) => isAgent
      ? DomoAvatar(
          session.superAgentSettings?.avatar,
          id: session.id,
          image: computer.avatarOf(session),
          mood: mood,
          size: size,
        )
      : ProjectFace(
          project,
          size: size,
          image: computer.imageOf(project),
          harness: harness,
          dimHarness: dimAgent,
          tagged: true,
        );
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

/// 第二行先写状态，再写所在的项目和电脑。放不下时后面的另起一行，不挤状态和项目。
class StatusLine extends StatelessWidget {
  const StatusLine(this.status, {required this.color, required this.computer, super.key, this.project});

  final String status;
  final Color? color;
  final String? project;
  final Computer computer;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      Text(
        status,
        maxLines: 2,
        style: TextStyle(color: color, fontWeight: FontWeight.w600),
      ),
      WhereLine(project: project, computer: computer),
    ],
  );
}

/// 两行里的“项目 · 分支 · 电脑”，窄了先缩短分支，放不下几个字时不写。
class WhereLine extends StatelessWidget {
  const WhereLine({required this.project, required this.computer, super.key, this.branch});

  /// 为 null 时只写电脑。
  final String? project;
  final String? branch;
  final Computer computer;

  static const _dot = SizedBox(width: 12, child: Text('·', textAlign: TextAlign.center));

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(context).style;
      final branch = constraints.maxWidth < MediaQuery.textScalerOf(context).scale(170) ? null : this.branch;
      final machine = Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        children: [
          PlaceIcon.computer(computer, size: style.fontSize!, glyph: context.sizes.glyphSmall),
          Flexible(child: Text(computer.host.name)),
        ],
      );
      // 项目名和电脑名最多各占这么宽，其余给分支。没有分支时给项目。
      BoxConstraints most(double part) => BoxConstraints(maxWidth: max(0, constraints.maxWidth - 24) * part);
      final project = this.project;
      if (project == null) return machine;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (branch != null) ...[
            ConstrainedBox(constraints: most(0.4), child: Text(project)),
            _dot,
            Flexible(child: Text(branch)),
          ] else
            Flexible(child: Text(project)),
          _dot,
          ConstrainedBox(constraints: most(branch == null ? 0.6 : 0.5), child: machine),
        ],
      );
    },
  );
}
