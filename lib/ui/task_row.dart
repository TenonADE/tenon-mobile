import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
import 'connection_notice.dart';
import 'line_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 任务页里的一行。电脑、项目、分组、对话和末尾各项都用它，[x] 是图标左缘。
///
/// 图标到文字的距离就是每一层的缩进，下一层的图标因此对齐上一层的文字。
class ListRow extends StatelessWidget {
  const ListRow({
    required this.x,
    required this.icon,
    required this.title,
    required this.style,
    super.key,
    this.after,
    this.trailing = const [],
    this.subtitle,
    this.open,
    this.arrow = true,
    this.toggle,
    this.toggleLabel,
    this.wires = const [],
    this.dim = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  final double x;
  final Widget icon;
  final String title;
  final TextStyle style;

  /// 紧跟在标题后面的内容。
  final Widget? after;
  final List<Widget> trailing;
  final String? subtitle;

  /// 能展开的行是否展开着，其他行为 null。
  final bool? open;

  /// 收起时在标题后面显示箭头。分组的箭头已经在图标的位置。
  final bool arrow;

  /// 展开子对话，不为 null 时在图标前面放箭头。
  final VoidCallback? toggle;
  final String? toggleLabel;

  /// 从外到内各层连线，最后一项是自己这一层。
  final List<RowWire> wires;

  /// 所在电脑离线。
  final bool dim;

  /// 分栏时右栏正显示它。
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final indent = context.sizes.indent;
    final subtitle = this.subtitle;
    Widget line = Row(
      children: [
        SizedBox(
          width: indent,
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            // 占位一样宽，图标在里面居中，可以超出。
            child: SizedBox(
              width: context.sizes.icon,
              child: OverflowBox(minWidth: 0, maxWidth: double.infinity, fit: OverflowBoxFit.deferToChild, child: icon),
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
              ),
              ?after,
              if (open == false && arrow && toggle == null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: LineIcon(LineIcons.caretRight, size: 18, color: colors.textTertiary),
                ),
            ],
          ),
        ),
        if (trailing.isNotEmpty) RowEnd(trailing),
      ],
    );
    if (subtitle != null) {
      line = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 1,
        children: [
          line,
          Padding(
            padding: EdgeInsets.only(left: indent),
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.sizes.meta(colors.textTertiary),
            ),
          ),
        ],
      );
    }
    // 展开箭头单独可点，这样的行不低于 44。
    final height = toggle == null ? context.sizes.row : max(44.0, context.sizes.row);
    return RowFrame(
      x: x,
      height: height,
      arrowHeight: height,
      padding: subtitle == null ? EdgeInsets.zero : const EdgeInsets.only(top: 8, bottom: 6),
      open: open,
      toggle: toggle,
      toggleLabel: toggleLabel,
      wires: wires,
      dim: dim,
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      child: line,
    );
  }
}

/// 一行的点击和按压底色。分栏时左栏里和选中底一样是圆角，两边留空，其他地方通栏。
class RowInk extends InkWell {
  /// 网页版右键留给浏览器，输入框才能照常粘贴。
  const RowInk({required this.side, super.key, super.onTap, super.onLongPress, super.child})
    : super(onSecondaryTap: kIsWeb ? null : onLongPress, borderRadius: side ? TenonRadius.md : null);

  /// 在左栏里，见 [AppShell.sideOf]。
  final bool side;

  /// 底色离整行边缘的距离，点击范围仍是整行。
  static const inset = EdgeInsets.fromLTRB(SpaceTokens.space4, 0, SpaceTokens.space4, 1);

  @override
  RectCallback? getRectCallback(RenderBox referenceBox) =>
      side ? () => inset.deflateRect(Offset.zero & referenceBox.size) : null;
}

/// 一行的外框：左缘、点击、展开箭头、连线和离线时变淡。
class RowFrame extends StatelessWidget {
  const RowFrame({
    required this.x,
    required this.height,
    required this.child,
    super.key,
    this.padding = EdgeInsets.zero,
    this.arrowHeight,
    this.open,
    this.toggle,
    this.toggleLabel,
    this.wires = const [],
    this.dim = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  final double x;

  /// 最小高度，字号调大时再撑高。
  final double height;
  final Widget child;

  /// 上下留的空。
  final EdgeInsets padding;

  /// 展开箭头在这个高度里居中，为 null 时在整行里居中。
  final double? arrowHeight;
  final bool? open;
  final VoidCallback? toggle;
  final String? toggleLabel;

  final List<RowWire> wires;
  final bool dim;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    Widget row = RowInk(
      side: AppShell.sideOf(context),
      onTap: onTap,
      onLongPress: onLongPress,
      child: CustomPaint(
        painter: wires.isEmpty
            ? null
            : _WirePainter(wires, x: x, arrow: toggle != null, color: colors.textTertiary.withValues(alpha: 0.45)),
        child: Container(
          constraints: BoxConstraints(minHeight: height),
          padding: padding.copyWith(left: x, right: 16),
          alignment: Alignment.centerLeft,
          child: child,
        ),
      ),
    );
    if (toggle case final toggle?) {
      final half = context.sizes.icon / 2;
      row = Stack(
        children: [
          row,
          Positioned(
            // 箭头在上一层图标的位置，第一层没有就靠边。点到自己的图标也算，箭头本身太窄。
            left: max(0, x - context.sizes.indent - 5),
            width: max(44, context.sizes.icon + min(x, context.sizes.indent + 5)),
            top: 0,
            bottom: arrowHeight == null ? 0 : null,
            height: arrowHeight,
            child: Semantics(
              button: true,
              expanded: open,
              label: toggleLabel,
              child: InkResponse(
                onTap: toggle,
                radius: 18,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    // 对准上一层图标的中心，第一层没有就贴着边。
                    padding: EdgeInsets.only(left: (x - context.sizes.indent + half - 9).clamp(0, half - 4)),
                    child: LineIcon(
                      open! ? LineIcons.caretDown : LineIcons.caretRight,
                      size: 18,
                      color: colors.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    } else if (open != null) {
      row = Semantics(expanded: open, child: row);
    }
    if (dim) row = Opacity(opacity: 0.5, child: row);
    if (!selected) return row;
    return Semantics(
      selected: true,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: RowInk.inset,
              // 画在按压底色下面。
              child: Ink(
                decoration: BoxDecoration(color: colors['wall.selected'], borderRadius: TenonRadius.md),
              ),
            ),
          ),
          row,
        ],
      ),
    );
  }
}

/// 一层连线：上一层图标中心的位置，以及这一层后面还有没有同级。
typedef RowWire = ({double x, bool continues});

/// 同一项目内父子对话之间的连线，从父对话的图标接到子对话的图标。
class _WirePainter extends CustomPainter {
  const _WirePainter(this.wires, {required this.x, required this.arrow, required this.color});

  final List<RowWire> wires;
  final double x;

  /// 这一行有展开箭头，正好在连线上，要断开让出位置。
  final bool arrow;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    for (final (level, (x: left, :continues)) in wires.indexed) {
      final own = level == wires.length - 1;
      final middle = size.height / 2;
      if (own && arrow) {
        canvas
          ..drawLine(Offset(left, 0), Offset(left, middle - 9), paint)
          ..drawLine(Offset(left + 9, middle), Offset(x - 4, middle), paint);
        if (continues) canvas.drawLine(Offset(left, middle + 9), Offset(left, size.height), paint);
        continue;
      }
      if (continues) canvas.drawLine(Offset(left, 0), Offset(left, size.height), paint);
      if (!own) continue;
      canvas.drawPath(
        Path()
          ..moveTo(left, 0)
          ..lineTo(left, middle - 6)
          ..quadraticBezierTo(left, middle, left + 6, middle)
          ..lineTo(x - 4, middle),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WirePainter old) => old.wires != wires || old.x != x || old.arrow != arrow || old.color != color;
}

/// 行尾的内容。字号调大时先缩短它，给标题留出位置。
class RowEnd extends StatelessWidget {
  const RowEnd(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
    child: Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: children),
    ),
  );
}

/// 行尾的小字，放不下时截断。[whole] 用于时间这样很短的，不和旁边的平分宽度，始终写全。
class RowNote extends StatelessWidget {
  const RowNote(this.text, {super.key, this.whole = false});

  final String text;
  final bool whole;

  @override
  Widget build(BuildContext context) {
    final note = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.sizes.meta(context.colors.textTertiary),
    );
    if (whole) return note;
    return Flexible(
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: note),
    );
  }
}

/// 行尾的小图标，和状态点在同样大的格子里居中。
class RowMark extends StatelessWidget {
  const RowMark(this.icon, {super.key, this.label, this.filled = false});

  final LineIconData icon;
  final String? label;
  final bool filled;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    child: LineIcon(icon, size: 16, semanticLabel: label, color: context.colors.textTertiary, filled: filled),
  );
}

/// 行尾的状态，没有状态时不要放。
class StatusMark extends StatelessWidget {
  const StatusMark(this.status, {super.key}) : assert(status != TaskStatus.idle, '没有状态时不显示');

  final TaskStatus status;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final (label, mark) = switch (status) {
      TaskStatus.waiting => (strings.statusWaiting, Dot(colors.waitingDot)),
      TaskStatus.failed => (strings.statusFailed, LineIcon(LineIcons.warningCircle, size: 18, color: colors.error)),
      TaskStatus.running => (strings.statusRunning, const _Hop()),
      // 不动，和正在回复的跳动点区分开。
      TaskStatus.background => (strings.background, const BackgroundDots()),
      TaskStatus.stale => (strings.workingStale, LineIcon(LineIcons.cloudSlash, size: 18, color: colors.textTertiary)),
      TaskStatus.unread || TaskStatus.idle => (strings.statusUnread, Dot(colors.unread)),
    };
    return Semantics(
      label: label,
      child: SizedBox(width: 18, child: Center(heightFactor: 1, child: mark)),
    );
  }
}

/// 进行中的三个点，依次跳动。
class _Hop extends StatefulWidget {
  const _Hop();

  @override
  State<_Hop> createState() => _HopState();
}

class _HopState extends State<_Hop> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统里关了动画时不动。
    MediaQuery.disableAnimationsOf(context) ? _controller.stop() : _controller.repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: const Size(17, 8), painter: _HopPainter(_controller, context.colors.running)),
  );
}

class BackgroundDots extends StatelessWidget {
  const BackgroundDots({super.key});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(17, 8), painter: _HopPainter(null, context.colors.textSecondary));
}

class _HopPainter extends CustomPainter {
  _HopPainter(this.animation, this.color) : super(repaint: animation);

  final Animation<double>? animation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 3; i++) {
      // 每个点在前 60% 的时间里起落一次，后一个比前一个晚一点。
      final phase = ((animation?.value ?? 0.0) - 0.13 * i) % 1;
      final lift = phase < 0.6 ? 1 - (phase / 0.3 - 1).abs() : 0.0;
      canvas.drawCircle(
        Offset(2 + 6.5 * i, size.height / 2 + 1 - 2 * lift),
        2,
        Paint()..color = animation == null ? color : color.withValues(alpha: color.a * (0.35 + 0.65 * lift)),
      );
    }
  }

  @override
  bool shouldRepaint(_HopPainter old) => old.color != color || old.animation != animation;
}
