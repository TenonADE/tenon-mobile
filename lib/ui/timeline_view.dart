import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/timeline.dart';
import 'item_rows.dart';
import 'theme.dart';

/// 消息流的滚动和折叠。
///
/// 列表以一条分界线拆成两段，滚动位置从分界线算起：上段向上生长，下段向下生长。
/// 停在底部时全部内容在上段，底边固定，新内容自然跟随。离开底部时把分界线移到画面顶端附近，
/// 之后的新内容都在下段向下生长，正在看的位置不动。内容不满一屏时全部在下段，从顶部排起。
///
/// 更早的一页接在上段的顶端，同样不影响正在看的位置。要翻页的会话不满一屏时也留在上段，否则接上时会跳动。
class TimelineView extends StatefulWidget {
  const TimelineView(this.timeline, {super.key, this.asked, this.older = OlderPage.idle, this.loadOlder});

  final Timeline timeline;

  /// 等用户回答的提问卡。打开时定位到它，滚出画面时提示。
  final QuestionBatchItem? asked;

  /// 取更早一页的状态。离开头不到一屏时调用 [loadOlder]，由它保证不重复取。
  final OlderPage older;
  final void Function({bool retry})? loadOlder;

  @override
  State<TimelineView> createState() => TimelineViewState();
}

class TimelineViewState extends State<TimelineView> {
  final _scroll = ScrollController();
  final _expanded = <String>{};

  /// 下段第一行的 ID，为 null 时停在底部跟随。
  String? _splitId;

  /// 内容不满一屏。
  bool _short = false;

  /// 第一次排版后才知道有没有满一屏，在此之前不显示。
  bool _placed = false;

  /// 这一帧的高度变化来自展开或收起，不是新内容。
  bool _toggled = false;

  /// 提问卡不在画面里时，它在哪一边。
  AxisDirection? _askedSide;

  /// 每次移动分界线都换新的键，让两段从分界线处重新排版。
  var _upper = GlobalKey();
  var _lower = UniqueKey();

  /// 当前画面上的行。
  late List<TimelineRow> _rows;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool isOpen(String id) => _expanded.contains(id);

  /// 展开或收起，点的那一行留在原位。
  void toggle(BuildContext context, String id) {
    RenderObject? row = context.findRenderObject();
    while (row != null && row.parent is! RenderSliverMultiBoxAdaptor) {
      row = row.parent;
    }
    if (row != null && row.parent == _upperList) _splitAbove(row as RenderBox);
    setState(() => _expanded.remove(id) || _expanded.add(id));
    _toggled = true;
    SchedulerBinding.instance.endOfFrame.then((_) => _toggled = false);
  }

  /// 回到底部并继续跟随。
  void follow() {
    if (_splitId == null) return;
    _moveSplit(null);
    _scroll.jumpTo(0);
  }

  /// 把一行放到画面顶端，下面不够一屏时停在底部。
  void _reveal(String id) {
    if (_short) return;
    _moveSplit(id);
    _scroll.position.correctPixels(_scroll.position.viewportDimension);
  }

  /// 排版后看提问卡还在不在画面里，至少露出 [_peek] 才算在。
  void _locateAsked() {
    if (!mounted) return;
    final asked = widget.asked;
    final index = asked == null ? -1 : _rows.indexWhere((row) => row.id == asked.id);
    final side = index < 0 ? null : _sideOf(index);
    if (side != _askedSide) setState(() => _askedSide = side);
  }

  static const _peek = 48;

  bool _startsInView(String id) => (_boundsOf(_rows.indexWhere((row) => row.id == id))?.top ?? -1) >= 0;

  /// 一行在画面里的位置，离画面太远、没有排版时为 null。
  Rect? _boundsOf(int index) {
    final card = GlobalObjectKey(_rows[index].entries.first).currentContext?.findRenderObject() as RenderBox?;
    if (card == null || !card.attached) return null;
    return card.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) & card.size;
  }

  AxisDirection? _sideOf(int index) {
    final bounds = _boundsOf(index);
    if (bounds == null) {
      final split = _splitId == null ? _rows.length : _rows.indexWhere((row) => row.id == _splitId);
      return index < split ? AxisDirection.up : AxisDirection.down;
    }
    if (bounds.top > context.size!.height - _peek) return AxisDirection.down;
    return bounds.bottom < _peek ? AxisDirection.up : null;
  }

  RenderSliverMultiBoxAdaptor? get _upperList =>
      _upper.currentContext?.findRenderObject() as RenderSliverMultiBoxAdaptor?;

  /// 把分界线移到上段的 [row] 上方，画面不变。
  void _splitAbove(RenderBox row) {
    final list = _upperList!;
    final splitAt = _splitId == null ? _rows.length : _rows.indexWhere((item) => item.id == _splitId);
    final height = list.childScrollOffset(row)! + row.size.height;
    _moveSplit(_rows[splitAt - 1 - list.indexOf(row)].id);
    _scroll.position.correctPixels(_scroll.position.pixels + height);
  }

  void _moveSplit(String? id, {bool short = false}) => setState(() {
    _splitId = id;
    _short = short;
    _upper = GlobalKey();
    _lower = UniqueKey();
  });

  bool _onScroll(Notification notification) {
    // 排版途中不能重建，排版结束后还会收到 ScrollMetricsNotification。
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) return false;
    if (notification case ScrollUpdateNotification(depth: 0) || ScrollMetricsNotification(depth: 0)) _loadNearTop();
    if (widget.asked != null) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) => _locateAsked())
        ..ensureVisualUpdate();
    }
    switch (notification) {
      // 自动滚动（例如露出输入框）的目标按原来的分界线计算，滚完才能移动分界线。
      case ScrollUpdateNotification(depth: 0, :final metrics, dragDetails: _?) when _leavesBottom(metrics):
        _splitAbove(_upperList!.lastChild!);
      case ScrollEndNotification(depth: 0, :final metrics) when !metrics.outOfRange && metrics.extentAfter < 24:
        _reachedBottom();
      case ScrollEndNotification(depth: 0, :final metrics) when _leavesBottom(metrics):
        _splitAbove(_upperList!.lastChild!);
      case ScrollMetricsNotification(depth: 0, :final metrics) when !_scroll.position.isScrollingNotifier.value:
        _onResize(metrics);
      default:
        break;
    }
    return false;
  }

  void _loadNearTop() {
    if (!mounted || !_scroll.hasClients) return;
    final ScrollPosition(:extentBefore, :viewportDimension) = _scroll.position;
    if (extentBefore < viewportDimension) widget.loadOlder?.call();
  }

  bool _leavesBottom(ScrollMetrics metrics) => _splitId == null && !_short && metrics.pixels < 0 && _upperList != null;

  void _onResize(ScrollMetrics metrics) {
    final first = !_placed;
    if (first) setState(() => _placed = true);
    final fits = metrics.maxScrollExtent - metrics.minScrollExtent < 1;
    if (_short) {
      if (fits) return;
      // 展开后超出一屏时留在原位，新内容超出时开始跟随。
      _moveSplit(_toggled ? _rows.first.id : null);
      _scroll.position.correctPixels(_toggled ? metrics.viewportDimension + metrics.pixels : 0);
    } else if (fits && !widget.timeline.paged) {
      _moveSplit(null, short: true);
      _scroll.position.correctPixels(0);
    } else if (first && widget.asked != null && !_startsInView(widget.asked!.id)) {
      _reveal(widget.asked!.id);
    } else if (metrics.extentAfter < 1) {
      _reachedBottom();
    }
  }

  void _reachedBottom() {
    if (_splitId == null && _scroll.position.pixels >= 0) return;
    _moveSplit(null);
    _scroll.position.correctPixels(0);
  }

  @override
  void didUpdateWidget(TimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.asked?.id != oldWidget.asked?.id) SchedulerBinding.instance.addPostFrameCallback((_) => _locateAsked());
    // 接上一页后仍可能离开头很近。
    SchedulerBinding.instance.addPostFrameCallback((_) => _loadNearTop());
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final timeline = widget.timeline;
    _rows = [...timeline.rows, if (TurnStatus.visible(timeline)) TimelineRow('turn-status', const [])];
    if (_rows.isEmpty) {
      return Center(
        child: Text(strings.emptyTask, style: TextStyle(fontSize: 13, color: colors.textTertiary)),
      );
    }
    var split = _short
        ? 0
        : _splitId == null
        ? _rows.length
        : _rows.indexWhere((row) => row.id == _splitId);
    if (split < 0) {
      // 换成新的快照后，原来的分界行不在了。
      split = _rows.length;
      _splitId = null;
      _upper = GlobalKey();
      _lower = UniqueKey();
      if (_scroll.hasClients) _scroll.position.correctPixels(0);
    }
    // 行增减时按 ID 找回原来的行，不重建没变的内容。
    int indexOf(Key key) => _rows.lastIndexWhere((row) => ValueKey(row.id) == key);
    int? inside(int index, int count) => index >= 0 && index < count ? index : null;
    return Stack(
      children: [
        NotificationListener<Notification>(
          onNotification: _onScroll,
          child: Opacity(
            opacity: _placed ? 1 : 0,
            child: _ScrollView(
              controller: _scroll,
              anchor: _short ? 0 : 1,
              center: _lower,
              slivers: [
                if (timeline.paged)
                  SliverToBoxAdapter(child: _Older(done: timeline.before == null, widget.older, widget.loadOlder)),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.builder(
                    key: _upper,
                    itemCount: split,
                    findChildIndexCallback: (key) => inside(split - 1 - indexOf(key), split),
                    itemBuilder: (_, index) => _row(_rows[split - 1 - index]),
                  ),
                ),
                SliverPadding(
                  key: _lower,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.builder(
                    itemCount: _rows.length - split,
                    findChildIndexCallback: (key) => inside(indexOf(key) - split, _rows.length - split),
                    itemBuilder: (_, index) => _row(_rows[split + index]),
                  ),
                ),
              ],
            ),
          ),
        ),
        // 两侧留空，不挡住步骤靠右的展开箭头。
        Positioned(
          left: 64,
          right: 64,
          bottom: 8,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              if (widget.asked case final asked? when _askedSide != null)
                Flexible(
                  child: ActionChip(
                    onPressed: () => _reveal(asked.id),
                    avatar: Icon(
                      _askedSide == AxisDirection.up ? Icons.arrow_upward : Icons.arrow_downward,
                      size: 16,
                      color: colors.waiting,
                    ),
                    label: Text(strings.batchWaiting(asked.questions.length)),
                    labelStyle: TextStyle(fontSize: 12.5, color: colors.waiting),
                    backgroundColor: colors.raised,
                    side: BorderSide(color: colors.borderDefault),
                    shape: const StadiumBorder(),
                  ),
                ),
              if (_splitId != null)
                IconButton(
                  onPressed: follow,
                  tooltip: strings.toBottom,
                  style: IconButton.styleFrom(
                    backgroundColor: colors.raised,
                    foregroundColor: colors.textSecondary,
                    side: BorderSide(color: colors.borderDefault),
                  ),
                  icon: const Icon(Icons.arrow_downward, size: 18),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(TimelineRow row) => Padding(
    key: ValueKey(row.id),
    padding: const EdgeInsets.only(top: 12),
    // 分界线移动时整行跟着换列表，正在填写的输入框不会失去焦点。
    child: row.entries.isEmpty
        ? TurnStatus(widget.timeline)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              if (row.earlier)
                Text(
                  Strings.of(context).fromEarlier,
                  style: TextStyle(fontSize: 12, color: context.colors.textTertiary),
                ),
              ItemRow(row, widget.timeline, key: GlobalObjectKey(row.entries.first)),
            ],
          ),
  );
}

/// 消息流开头：正在取更早的内容、没取到，或者已经到头。各状态一样高，切换时不移位。
class _Older extends StatelessWidget {
  const _Older(this.state, this.load, {required this.done});

  final OlderPage state;
  final void Function({bool retry})? load;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final failed = !done && state == OlderPage.failed;
    return SizedBox(
      height: 48,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          if (!done && !failed) const Spinner(),
          Text(
            done
                ? strings.olderDone
                : failed
                ? strings.olderFailed
                : strings.olderLoading,
            style: TextStyle(fontSize: 12.5, color: failed ? colors.error : colors.textTertiary),
          ),
          if (failed) TextButton(onPressed: () => load?.call(retry: true), child: Text(strings.retry)),
        ],
      ),
    );
  }
}

/// Flutter 计算“滚到哪里能露出某个控件”时漏了 [anchor]，点输入框会跳出一整屏，这里补上。
class _ScrollView extends CustomScrollView {
  const _ScrollView({super.controller, super.anchor, super.center, super.slivers});

  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) => _Viewport(axisDirection: axisDirection, offset: offset, anchor: anchor, center: center, slivers: slivers);
}

class _Viewport extends Viewport {
  _Viewport({super.axisDirection, required super.offset, super.anchor, super.center, super.slivers});

  @override
  RenderViewport createRenderObject(BuildContext context) => _RenderViewport(
    axisDirection: axisDirection,
    crossAxisDirection: Viewport.getDefaultCrossAxisDirection(context, axisDirection),
    anchor: anchor,
    offset: offset,
  );
}

class _RenderViewport extends RenderViewport {
  _RenderViewport({super.axisDirection, required super.crossAxisDirection, required super.offset, super.anchor});

  @override
  double scrollOffsetOf(RenderSliver child, double scrollOffsetWithinChild) =>
      super.scrollOffsetOf(child, scrollOffsetWithinChild) + anchor * size.height;
}
