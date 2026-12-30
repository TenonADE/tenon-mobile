import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/timeline.dart';
import 'fold.dart';
import 'fork_mark.dart';
import 'edge_fade.dart';
import 'found_mark.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'reply_card.dart';
import 'request_rows.dart';
import 'round_button.dart';
import 'session_page.dart';
import 'theme.dart';
import 'wall.dart';

/// 替别的会话显示在消息流末尾的一张卡片，见 `inside_rows.dart`。
typedef InsideRow = ({String id, Widget child});

/// 消息流的滚动和折叠。
///
/// 列表以一条分界线拆成两段，滚动位置从分界线算起：上段向上生长，下段向下生长。
/// 停在底部时全部内容在上段，底边固定，新内容自然跟随。离开底部时把分界线移到画面顶端附近，
/// 之后的新内容都在下段向下生长，正在看的位置不动。内容不满一屏时全部在下段，从顶部排起。
///
/// 更早的一页接在上段的顶端，同样不影响正在看的位置。要翻页的会话不满一屏时也留在上段，否则接上时会跳动。
class TimelineView extends StatefulWidget {
  const TimelineView(
    this.timeline, {
    super.key,
    this.found,
    this.stepId,
    this.inside = const [],
    this.older = OlderPage.idle,
    this.loadOlder,
    this.inset = 0,
  });

  final Timeline timeline;

  final List<InsideRow> inside;

  /// 从搜索打开时要停在的消息。
  final MessageMatch? found;

  /// 从概览返回时定位并标出这一步。
  final String? stepId;

  /// 取更早一页的状态。离开头不到一屏时调用 [loadOlder]，由它保证不重复取。
  final OlderPage older;
  final void Function({bool retry})? loadOlder;

  /// 顶部被悬浮的顶栏挡住这么高，内容从它下面穿过。
  final double inset;

  @override
  State<TimelineView> createState() => TimelineViewState();
}

class TimelineViewState extends State<TimelineView> with SingleTickerProviderStateMixin {
  final _scroll = _TimelineController();

  /// 展开的内容。搜到的那条可能收着，一开始就展开。
  late final _expanded = {
    if (widget.found case MessageMatch(:final itemId)) ...['$itemId/text', 'answer:$itemId'],
  };

  /// 挂在搜到的那条消息上，见 [FoundMark]。
  final foundKey = GlobalKey();

  /// 我的消息整行会重建，正文留着原来的，选中的文字不丢。
  final _texts = <String, GlobalKey>{};

  /// 打开这一页后进行过的轮次。
  final _liveTurns = <String>{};

  /// 下段第一行的 ID，为 null 时停在底部跟随。
  String? _splitId;

  /// 内容不满一屏。
  bool _short = false;

  /// 第一次排版后才知道有没有满一屏，在此之前不显示。
  bool _placed = false;

  /// 高度正在变是因为展开或收起，不是新内容。
  bool _toggled = false;
  late final _toggling = AnimationController(vsync: this);

  /// 要用户处理的卡片里不在画面里的，和各在哪一边，滚出画面时提示。
  var _away = <String, AxisDirection>{};

  /// 末尾替别的会话显示的卡片，用来定位。同一个条目可能同时在它自己的会话页里。
  final _insideKeys = <String, GlobalKey>{}; // 也用于每轮的结果

  /// 每次移动分界线都换新的键，让两段从分界线处重新排版。
  var _upper = GlobalKey();
  var _lower = UniqueKey();
  var _lowerList = GlobalKey();

  /// 当前画面上的行。
  late List<TimelineRow> _rows;

  /// 各行是否另起一张卡片。
  late List<bool> _starts;
  final _footers = <int, ({String id, Entry? reply})>{};

  double? _width;

  /// 搜索和换快照都先取到目标，再排版定位。定位完之前不能算看到了末尾。
  late String? _seekId = widget.stepId ?? widget.found?.itemId;
  String? _targetRow;
  Iterable<String> _nearby = const [];

  /// 只能停在附近时，等用户自己翻动或回到底部才允许标已读。
  bool _missing = false;

  /// 改宽度或换快照前在画面顶端的那一行。顶端落在这一行里时记 [part]，是它高度的几分之几，否则记它离顶端多远。
  ({String id, double top, double part})? _held;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final width = MediaQuery.sizeOf(context).width;
    if (_width case final old? when old != width) {
      _hold();
      if (_held case final held? when _seekId == null) {
        _splitId = held.id;
        _resetKeys();
        _scroll.position.correctPixels(_scroll.position.viewportDimension - held.top);
        SchedulerBinding.instance.addPostFrameCallback((_) => _restore());
      }
    }
    _width = width;
  }

  @override
  void dispose() {
    _scroll.dispose();
    _toggling.dispose();
    super.dispose();
  }

  /// 两段列表只遍历已经排版的行。自己的消息没有整行的 GlobalKey，也能取到位置。
  Iterable<({int index, Rect bounds})> get _visible sync* {
    final split = _rows.indexWhere((row) => row.id == _splitId);
    if (split < 0) return;
    for (final key in [_upper, _lowerList]) {
      final list = key.currentContext?.findRenderObject() as RenderSliverMultiBoxAdaptor?;
      if (list == null) continue;
      for (var child = list.firstChild; child != null; child = list.childAfter(child)) {
        final i = list.indexOf(child);
        final index = key == _upper ? split - 1 - i : split + i;
        if (_rows[index].entries.isEmpty) continue;
        final bounds = child.localToGlobal(Offset.zero, ancestor: context.findRenderObject()) & child.size;
        if (bounds.bottom > widget.inset && bounds.top < _scroll.position.viewportDimension) {
          yield (index: index, bounds: bounds);
        }
      }
    }
  }

  /// 旋转和换快照都以顶栏下面第一行作准，和最初从哪里进入无关。
  void _hold() {
    if (_splitId == null || _held != null) return;
    final visible = _visible.toList()..sort((a, b) => a.index.compareTo(b.index));
    if (visible.isEmpty) return;
    final (:index, :bounds) = visible.first;
    _held = (id: _rows[index].id, top: bounds.top, part: (widget.inset - bounds.top) / bounds.height);
  }

  /// 按新的宽度排版后放回原处。被别的页盖着时还没有排版，等露出来再放。
  void _restore() {
    final held = _held;
    if (held == null || !mounted || (context.findRenderObject()! as RenderBox).size.width != _width) return;
    _held = null;
    final bounds = _visible.where((row) => _rows[row.index].id == _splitId).firstOrNull?.bounds;
    if (bounds == null) return;
    final top = held.part > 0 ? widget.inset - held.part * bounds.height : held.top;
    final ScrollPosition(:pixels, :minScrollExtent, :maxScrollExtent) = _scroll.position;
    _scroll.jumpTo((pixels + bounds.top - top).clamp(minScrollExtent, maxScrollExtent));
  }

  /// 停在末尾，最新的内容都在画面里。自动滚动时分界线滚完才移动，所以只看位置。
  ///
  /// 末尾替别的会话显示的卡片可能占满一屏，有它们时改看对话自己的最后一行露出来没有。
  bool get atEnd {
    if (!_placed || _seekId != null || _missing || !_scroll.hasClients) return false;
    final last = widget.inside.isEmpty
        ? -1
        : _rows.lastIndexWhere((row) => row.entries.isNotEmpty || row.result != null);
    if (last < 0) return _scroll.position.extentAfter < 1;
    final bottom = _boundsOf(last)?.bottom;
    return bottom != null && bottom >= widget.inset + _peek && bottom <= context.size!.height;
  }

  /// [initial] 是没点过时的状态。
  bool isOpen(String id, {bool initial = false}) => _expanded.contains(id) != initial;

  GlobalKey textKey(String id) => _texts.putIfAbsent(id, GlobalKey.new);

  /// 看着它输出的那一轮，结束后也算。
  bool isLive(String turnId) => _liveTurns.contains(turnId);

  /// 展开或收起，点的那一行留在原位。
  void toggle(BuildContext context, String id) {
    RenderObject? row = context.findRenderObject();
    while (row != null && row.parent is! RenderSliverMultiBoxAdaptor) {
      row = row.parent;
    }
    // 长消息的开关在正文末尾。开头已经滚出画面时，收起后从这条消息重新排起。
    final item = context.findAncestorWidgetOfExactType<ItemRow>()?.row;
    if (isOpen(id) &&
        item != null &&
        item.entries.first.value is UserMessageItem &&
        // 消息里的代码块收起时，标题就在手指下，不用挪。
        id == '${item.entries.first.value.id}/text' &&
        row is RenderBox &&
        row.localToGlobal(Offset.zero, ancestor: this.context.findRenderObject()).dy < widget.inset) {
      _reveal(item.id);
    } else if (row != null && row.parent == _upperList) {
      _splitAbove(row as RenderBox);
    }
    setState(() => _expanded.remove(id) || _expanded.add(id));
    _toggled = true;
    _toggling.duration = foldTime(this.context);
    // 连着点几处时，前一次的不会完成，等最后一次。
    _toggling.forward(from: 0).then((_) => SchedulerBinding.instance.endOfFrame).then((_) {
      if (!mounted || _toggling.isAnimating) return;
      _toggled = false;
      if (_scroll.hasClients && !_scroll.position.isScrollingNotifier.value) _onResize(_scroll.position);
    });
  }

  /// 回到底部并继续跟随。
  void follow() {
    _missing = false;
    _seekId = null;
    _targetRow = null;
    _held = null;
    _nearby = const [];
    if (_splitId == null) return;
    _moveSplit(null);
    _scroll.jumpTo(0);
  }

  /// 把一行放到顶栏下面，下面不够一屏时停在底部。
  void _reveal(String id) {
    if (_short) return;
    _moveSplit(id);
    _scroll.position.correctPixels(_scroll.position.viewportDimension - widget.inset);
  }

  /// 原来的行确实没有了，按离它的距离找还在的条目。
  static Iterable<String> _neighbors(List<TimelineRow> rows, String id) sync* {
    final at = rows.indexWhere((row) => row.id == id);
    for (var d = 0; d < rows.length; d++) {
      for (final i in [at + d, if (d > 0) at - d]) {
        if (i < 0 || i >= rows.length) continue;
        for (final entry in rows[i].entries) {
          yield entry.value.id;
        }
      }
    }
  }

  /// 搜索和恢复位置都要等目标所在的行加载出来。断线时等补齐，翻页失败时留在重试提示。
  bool _seek(RequestScope scope) {
    final timeline = widget.timeline;
    if (!scope.conversation.live && _seekId != widget.stepId) return false;
    for (final row in timeline.rows) {
      if (row.entries.any((entry) => entry.value.id == _seekId)) {
        // 恢复时按整行高度还原行内位置，等这段补齐再量。
        if (_held != null && widget.older != OlderPage.idle && row.id == timeline.leadingSteps) return false;
        if (row.isSteps && (_held == null || isOpen('steps:$_seekId'))) {
          _expanded.add('steps:${row.id}');
        }
        _targetRow = row.id;
        return true;
      }
    }
    if (!scope.conversation.live) return false;
    if (timeline.before != null) {
      if (widget.older == OlderPage.idle) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.timeline == timeline && _seekId != null) scope.conversation.loadOlder(limit: 200);
        });
      }
      return false;
    }
    _missing = true;
    _held = null;
    final rows = {
      for (final row in timeline.rows)
        for (final entry in row.entries) entry.value.id: row.id,
    };
    _targetRow = rows[_nearby.where(rows.containsKey).firstOrNull] ?? timeline.rows.firstOrNull?.id;
    return true;
  }

  /// 搜到的消息停在顶栏下面。命中的词离开头太远时改为露出它。
  void _alignFound() {
    final mark = foundKey.currentContext?.findRenderObject() as RenderFoundMark?;
    if (mark == null) return;
    final top = mark.localToGlobal(Offset.zero, ancestor: context.findRenderObject()).dy;
    final height = context.size!.height;
    final hit = mark.hit?.top ?? 0;
    final off = hit > height / 2 ? top + hit - height / 3 : top - widget.inset - FoundMark.margin;
    final ScrollPosition(:pixels, :minScrollExtent, :maxScrollExtent) = _scroll.position;
    _scroll.jumpTo((pixels + off).clamp(minScrollExtent, maxScrollExtent));
  }

  /// 等用户回答的提问卡。打开时定位到它。答案交上去后不算。
  QuestionBatchItem? get _asked => RequestScope.of(context).conversation.batchLocked ? null : widget.timeline.openBatch;

  /// 排版后看要处理的卡片还在不在画面里，至少露出 [_peek] 才算在。
  void _locate() {
    if (!mounted || _seekId != null) return;
    final asked = _asked;
    final waiting = {
      for (final id in widget.timeline.waitingIds)
        if (widget.timeline.item(id) is! QuestionBatchItem || id == asked?.id) id,
      for (final row in widget.inside) row.id,
    };
    final away = {
      for (final (index, row) in _rows.indexed)
        if (waiting.contains(row.id)) row.id: ?_sideOf(index),
    };
    if (!mapEquals(away, _away)) setState(() => _away = away);
  }

  static const _peek = 48;

  bool _startsInView(String id) => (_boundsOf(_rows.indexWhere((row) => row.id == id))?.top ?? -1) >= widget.inset;

  GlobalObjectKey _rowKey(TimelineRow row) => GlobalObjectKey(widget.timeline.entry(row.id)!);

  /// 一行在画面里的位置，离画面太远、没有排版时为 null。
  Rect? _boundsOf(int index) {
    final row = _rows[index];
    // 末尾的卡片离画面太远、还没排版过时没有键。
    final key = row.entries.isEmpty ? _insideKeys[row.id] : _rowKey(row);
    final card = key?.currentContext?.findRenderObject() as RenderBox?;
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
    return bounds.bottom < widget.inset + _peek ? AxisDirection.up : null;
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
    _resetKeys();
  });

  void _resetKeys() {
    _upper = GlobalKey();
    _lower = UniqueKey();
    _lowerList = GlobalKey();
  }

  bool _onScroll(Notification notification) {
    // 排版途中不能重建，排版结束后还会收到 ScrollMetricsNotification。
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) return false;
    if (notification case UserScrollNotification(depth: 0, direction: != ScrollDirection.idle)) _missing = false;
    if (_seekId == null && _held != null && notification is ScrollMetricsNotification && notification.depth == 0) {
      _restore();
      return false;
    }
    if (notification case ScrollUpdateNotification(depth: 0) || ScrollMetricsNotification(depth: 0)) _loadNearTop();
    if (widget.inside.isNotEmpty || widget.timeline.waitingIds.isNotEmpty) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) => _locate())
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
    if (!mounted || !_scroll.hasClients || _seekId != null) return;
    final ScrollPosition(:extentBefore, :viewportDimension) = _scroll.position;
    if (extentBefore < viewportDimension) widget.loadOlder?.call();
  }

  bool _leavesBottom(ScrollMetrics metrics) => _splitId == null && !_short && metrics.pixels < 0 && _upperList != null;

  void _onResize(ScrollMetrics metrics) {
    final first = !_placed;
    if (first) {
      setState(() => _placed = true);
      if (_seekId != null) {
        final timeline = widget.timeline;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.timeline != timeline || _seekId == null) return;
          if (_held != null) {
            _restore();
          } else if (!_missing) {
            _alignFound();
          }
          _seekId = null;
          _targetRow = null;
          _nearby = const [];
          _loadNearTop();
          _locate();
        });
      }
    }
    final fits = metrics.maxScrollExtent - metrics.minScrollExtent < 1;
    if (_short) {
      if (fits) return;
      // 展开后超出一屏时留在原位，新内容超出时开始跟随。
      _moveSplit(_toggled ? _rows.first.id : null);
      _scroll.position.correctPixels(_toggled ? metrics.viewportDimension + metrics.pixels - widget.inset : 0);
    } else if (fits && !widget.timeline.paged) {
      _moveSplit(null, short: true);
      _scroll.position.correctPixels(0);
    } else if (first && _targetRow != null) {
      _reveal(_targetRow!);
    } else if (_asked case final asked? when first && !_startsInView(asked.id)) {
      _reveal(asked.id);
    } else if (metrics.extentAfter < 1 && !_toggled) {
      // 刚开始展开时还贴着底，这时跟随会改成往上长。
      _reachedBottom();
    }
  }

  void _reachedBottom() {
    if (_splitId == null && _scroll.position.pixels >= 0) return;
    _moveSplit(null);
    _scroll.position.correctPixels(0);
  }

  /// 分界行向前补步骤时，把分界线移到它下面。旧行的底边不动，新增的高度全长在上面。
  void _growUp() {
    final list = _lowerList.currentContext?.findRenderObject() as RenderSliverMultiBoxAdaptor?;
    if (list == null) return;
    final row = list.firstChild;
    if (row == null || list.indexOf(row) != 0) return;
    _splitId = _rows.elementAtOrNull(1)?.id;
    _scroll.position.correctPixels(_scroll.position.pixels - row.size.height);
    _resetKeys();
    // 排完放回原处，正在运行的过程追加新步骤时仍向下长。
    final upper = _upper;
    SchedulerBinding.instance.endOfFrame.then((_) {
      if (!mounted || upper != _upper) return;
      final list = _upperList;
      final row = list?.firstChild;
      if (row != null && list!.indexOf(row) == 0) _splitAbove(row);
    });
  }

  @override
  void didUpdateWidget(TimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.timeline != oldWidget.timeline && (_seekId != null || _splitId != null)) {
      if (_seekId == null) {
        _hold();
        _seekId = _held?.id ?? _splitId;
        _nearby = _neighbors(_rows, _seekId!);
      }
      _placed = false;
      _splitId = null;
      _resetKeys();
    } else if (_placed && _rows.isNotEmpty && _rows.first.isSteps) {
      final first = _rows.first;
      if (first.entries.first != widget.timeline.rows.firstOrNull?.entries.firstOrNull) {
        // 单步展开后补成一组，组内详情仍要露出来。
        if (first.entries.length == 1 && isOpen(first.id)) _expanded.add('steps:${first.id}');
        if (first.id == _splitId) _growUp();
      }
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _locate();
      // 接上一页后仍可能离开头很近。
      _loadNearTop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final timeline = widget.timeline;
    if (timeline.activeTurnId case final turn?) _liveTurns.add(turn);
    final scope = RequestScope.of(context);
    if (!_placed && _seekId != null && !_seek(scope)) {
      return Center(child: OlderNote(widget.older, widget.loadOlder));
    }
    final status = TurnStatus.visible(timeline, live: scope.live);
    _rows = [
      // 翻到开头才有分叉的地方。
      if (timeline.forkedFrom != null && timeline.before == null) TimelineRow(_forkId, const []),
      ...timeline.rows,
      if (status) TimelineRow(_statusId, const []),
      for (final row in widget.inside) TimelineRow(row.id, const []),
    ];
    if (_rows.isEmpty) {
      return Center(
        child: WallNote(child: Text(strings.emptyTask, style: context.sizes.meta(colors.textSecondary))),
      );
    }
    _starts = _cardStarts();
    var split = _short
        ? 0
        : _splitId == null
        ? _rows.length
        : _rows.indexWhere((row) => row.id == _splitId);
    if (split < 0) {
      // 子 Agent 或回复刚完成，原来的分界行可能并入了前面的卡片。
      split = _rows.indexWhere((row) => row.entries.any((entry) => entry.value.id == _splitId));
      if (split >= 0) _splitId = _rows[split].id;
    }
    if (split < 0) {
      // 临时卡片处理完后可能整行消失。
      split = _rows.length;
      _splitId = null;
      _resetKeys();
      if (_scroll.hasClients) _scroll.position.correctPixels(0);
    }
    // 行增减时按 ID 找回原来的行，不重建没变的内容。
    int indexOf(Key key) => _rows.lastIndexWhere((row) => ValueKey(row.id) == key);
    int? inside(int index, int count) => index >= 0 && index < count ? index : null;
    final side = context.chatInset(MediaQuery.sizeOf(context).width);
    return Stack(
      children: [
        NotificationListener<Notification>(
          onNotification: _onScroll,
          child: Opacity(
            opacity: _placed ? 1 : 0,
            child: EdgeFade(
              top: widget.inset > 0 ? (widget.inset - 24, widget.inset) : null,
              bottom: const (0, _fade),
              child: _ScrollView(
                key: ObjectKey(timeline),
                controller: _scroll,
                anchor: _short ? 0 : 1,
                center: _lower,
                slivers: [
                  if (!_short) SliverToBoxAdapter(child: SizedBox(height: widget.inset)),
                  if (timeline.paged)
                    SliverToBoxAdapter(child: OlderNote(done: timeline.before == null, widget.older, widget.loadOlder)),
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    sliver: SliverList.builder(
                      key: _upper,
                      itemCount: split,
                      findChildIndexCallback: (key) => inside(split - 1 - indexOf(key), split),
                      itemBuilder: (_, index) => _row(split - 1 - index),
                    ),
                  ),
                  SliverPadding(
                    key: _lower,
                    padding: EdgeInsets.fromLTRB(side, _short ? widget.inset : 0, side, 0),
                    sliver: SliverList.builder(
                      key: _lowerList,
                      itemCount: _rows.length - split,
                      findChildIndexCallback: (key) => inside(indexOf(key) - split, _rows.length - split),
                      itemBuilder: (_, index) => _row(split + index),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 两侧留空，不挡住我的消息和步骤的图标。
        Positioned(
          left: 64,
          right: 64,
          bottom: _fade,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              if (_away.entries.firstOrNull case MapEntry(key: final id, value: final side)?)
                Flexible(
                  child: DecoratedBox(
                    decoration: BoxDecoration(borderRadius: TenonRadius.full, boxShadow: colors.shadow2),
                    child: FilledButton.icon(
                      onPressed: () => _reveal(id),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        backgroundColor: colors.raised,
                        foregroundColor: colors.waiting,
                      ),
                      icon: LineIcon(side == AxisDirection.up ? LineIcons.caretUp : LineIcons.caretDown, size: 18),
                      label: Text(
                        switch (timeline.item(id)) {
                          QuestionBatchItem(:final questions) when _away.length == 1 => strings.batchWaiting(
                            questions.length,
                          ),
                          _ => strings.needsCount(_away.length),
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              if (_splitId != null)
                RoundButton(LineIcons.caretDown, label: strings.toBottom, onPressed: follow, raised: true),
            ],
          ),
        ),
      ],
    );
  }

  /// 列表底部逐渐隐去的高度，末尾留出同样的空白。
  static const _fade = 10.0;

  static const _forkId = 'fork';
  static const _statusId = 'turn-status';

  /// 画在回复卡片里的行。我的消息、等用户处理的、换 Agent 的分界和分叉的地方直接放在背景上。
  bool _inCard(TimelineRow row) => switch (row.entries.firstOrNull?.value) {
    null => row.result != null || row.id == _statusId && widget.timeline.activeTurnId == null,
    final UserMessageItem item => widget.timeline.isIncoming(item),
    HandoffItem() || HandoffToItem() => false,
    final item => !isWaiting(item),
  };

  /// 能和同一轮里相邻的行共用一张卡片。新来的消息和从更早提过来的不能。
  bool _shares(TimelineRow row) =>
      !row.earlier &&
      _inCard(row) &&
      switch (row.entries.firstOrNull?.value) {
        UserMessageItem() => false,
        // 交回主对话的不属于任何一轮，在话题里的跟着那一轮。
        TopicResultItem(:final turnId) => turnId != null,
        _ => true,
      };

  String? _copyText(SessionItem? item) =>
      item is AgentMessageItem && item.status != ItemStatus.running && !widget.timeline.incomplete(item)
      ? item.text
      : null;

  /// 来源卡展示的正文才允许复制；委派审批请求隐藏正文，截断消息也不提供不完整复制。
  String? _incomingCopyText(UserMessageItem item) {
    if (item.origin?.kind == UserMessageItemOriginKind.delegation || widget.timeline.incomplete(item)) return null;
    final text = spokenText(item);
    return text.isEmpty ? null : text;
  }

  /// 一轮回复一张卡片，不属于任何一轮的条目跟着上一行。
  List<bool> _cardStarts() {
    final starts = <bool>[];
    final tails = <String, int>{};
    final replies = <String, Entry>{};
    String? turnId;
    TimelineRow? above;
    for (final row in _rows) {
      final own = row.entries.isEmpty
          ? row.result?.turnId ?? widget.timeline.activeTurnId ?? widget.timeline.lastEnd?.turnId
          : row.entries.first.value.turnId;
      starts.add(above == null || (own ?? turnId) != turnId || !_shares(above) || !_shares(row));
      turnId = own ?? turnId;
      if (turnId != null && turnId != widget.timeline.activeTurnId && _shares(row)) {
        tails[turnId] = starts.length - 1;
        if (row.entries.firstOrNull?.value is AgentMessageItem) replies[turnId] = row.entries.last;
      }
      above = row;
    }
    // 每轮只在最后一段卡片外显示一次。工具行可能排在最后一条回复之后。
    _footers.clear();
    for (final MapEntry(key: id, value: index) in tails.entries) {
      final reply = replies[id];
      final item = reply?.value;
      if (widget.timeline.endedAt(id) != null ||
          widget.timeline.costOf(id) != null ||
          _copyText(item) != null ||
          item is AgentMessageItem && item.status == ItemStatus.completed) {
        _footers[index] = (id: id, reply: reply);
      }
    }
    return starts;
  }

  Widget _row(int index) {
    final row = _rows[index];
    final entry = row.entries.firstOrNull;
    // 分界线移动时保留输入框的焦点。自己发的气泡没有输入状态，让复制按钮随新列表重建语义节点。
    Widget child = row.id == _forkId
        ? ForkMark(widget.timeline.forkedFrom!)
        : row.id == _statusId
        ? TurnStatus(widget.timeline)
        : row.result != null
        ? KeyedSubtree(key: _insideKeys[row.id] ??= GlobalKey(), child: TurnResultRow(row.result!, widget.timeline))
        : entry == null
        ? KeyedSubtree(
            key: _insideKeys[row.id] ??= GlobalKey(),
            child: widget.inside.firstWhere((item) => item.id == row.id).child,
          )
        : ItemRow(row, widget.timeline, key: entry.value is UserMessageItem ? null : _rowKey(row));
    final first = _starts[index];
    if (_inCard(row)) {
      final last = _starts.elementAtOrNull(index + 1) ?? true;
      // 步骤和回答过的提问一行有 44 高，自带上下留白。
      final gap = switch (entry?.value) {
        ToolItem() ||
        ReasoningItem() ||
        QuestionItem(status: RequestStatus.answered) ||
        QuestionItem(skipped: true) ||
        QuestionBatchItem(status: QuestionBatchItemStatus.answered || QuestionBatchItemStatus.skipped) => 0.0,
        _ => 6.0,
      };
      var top = first ? gap + 5 : gap;
      var bottom = last ? gap + 5 : gap;
      // 相邻委派拼成一块，保留每条自己的定位和滚动锚点。等待授权的卡片独立成行。
      if (entry?.value case DelegationItem(:final turnId)) {
        bool joins(int at) => switch (_rows[at].entries.firstOrNull?.value) {
          final DelegationItem other => turnId == other.turnId && !isWaiting(other),
          _ => false,
        };
        final above = !first && joins(index - 1);
        final below = !last && joins(index + 1);
        if (above) top = 0;
        if (below) bottom = 0;
        child = ReplyBlock(
          first: !above,
          last: !below,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (above) Divider(height: 1, thickness: 1, color: context.colors.borderSubtle),
              child,
            ],
          ),
        );
      }
      child = ReplyCard(
        reply: entry?.value is! UserMessageItem,
        first: first,
        last: last,
        padding: EdgeInsets.fromLTRB(16, top, 16, bottom),
        child: child,
      );
      // 只有正文独立成卡时才按内容收窄，和思考、工具拼接的各段要保持同宽。
      if (first && last && entry?.value is AgentMessageItem) {
        child = Align(alignment: Alignment.centerLeft, child: child);
      }
      if (entry != null &&
          entry.value is UserMessageItem &&
          widget.timeline.isIncoming(entry.value as UserMessageItem)) {
        child = ValueListenableBuilder(
          valueListenable: entry,
          child: child,
          builder: (context, item, card) => MessageWithFooter(
            overlap: gap + 5,
            text: _incomingCopyText(item as UserMessageItem),
            time: messageTime(widget.timeline.sentAt(item)),
            child: card!,
          ),
        );
      } else if (_footers[index] case (:final id, :final reply)) {
        Widget footer(Widget card, String? text, [Widget? branch]) => MessageWithFooter(
          branch: branch,
          reply: true,
          overlap: gap + 5,
          text: text,
          time: messageTime(widget.timeline.endedAt(id)),
          elapsed: widget.timeline.elapsed(id),
          cost: turnCost(context, widget.timeline, id),
          child: card,
        );
        child = reply == null
            ? footer(child, null)
            : ValueListenableBuilder(
                valueListenable: reply,
                child: child,
                builder: (context, item, card) {
                  final text = _copyText(item);
                  final scope = SessionScope.maybeOf(context);
                  if (scope == null || item is! AgentMessageItem || item.status != ItemStatus.completed) {
                    return footer(card!, text);
                  }
                  return ListenableBuilder(
                    listenable: Listenable.merge([scope.computer, scope.conversation]),
                    builder: (context, _) => footer(card!, text, _branchButton(context, scope, item.id)),
                  );
                },
              );
      }
    }
    // 操作行已经留出间距，下一张卡片前不用再空一行。
    final previous = index == 0 ? null : _rows[index - 1].entries.firstOrNull?.value;
    final afterFooter =
        (row.id == _statusId && widget.timeline.activeTurnId != null) ||
        _footers.containsKey(index - 1) ||
        previous is UserMessageItem &&
            (widget.timeline.sentAt(previous) != null ||
                (widget.timeline.isIncoming(previous)
                    ? _incomingCopyText(previous) != null
                    : spokenText(previous).isNotEmpty && !widget.timeline.incomplete(previous)));
    return Padding(
      key: ValueKey(row.id),
      padding: EdgeInsets.only(top: first && !afterFooter ? 10 : 0, bottom: index == _rows.length - 1 ? _fade : 0),
      child: !row.earlier
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Center(
                  child: WallNote(
                    child: Text(
                      Strings.of(context).fromEarlier,
                      style: context.sizes.meta(context.colors.textSecondary),
                    ),
                  ),
                ),
                child,
              ],
            ),
    );
  }
}

/// 消息流开头：正在取更早的内容、没取到，或者已经到头。各状态一样高，切换时不移位。
class OlderNote extends StatelessWidget {
  const OlderNote(this.state, this.load, {super.key, this.done = false});

  final OlderPage state;
  final void Function({bool retry})? load;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final failed = !done && state == OlderPage.failed;
    final scope = RequestScope.of(context);
    final online = scope.online || scope.conversation.computer?.buffering == true;
    return SizedBox(
      height: 60,
      child: Center(
        child: WallNote(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (!done && !failed)
                online ? const Spinner() : LineIcon(LineIcons.cloudSlash, size: 16, color: colors.textTertiary),
              Flexible(
                child: Text(
                  done
                      ? strings.olderDone
                      : failed
                      ? strings.olderFailed
                      : online
                      ? strings.olderLoading
                      : strings.olderOffline,
                  style: context.sizes.meta(failed ? colors.error : colors.textSecondary),
                ),
              ),
              if (failed)
                TextButton(onPressed: scope.online ? () => load?.call(retry: true) : null, child: Text(strings.retry)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimelineController extends ScrollController {
  _TimelineController() : super(keepScrollOffset: false);

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _TimelinePosition(physics: physics, context: context, oldPosition: oldPosition);
}

/// RenderViewport 把起点限制在 0 以下。上段不足一屏时，分界线要先上移才能让第一行贴顶。
class _TimelinePosition extends ScrollPositionWithSingleContext {
  _TimelinePosition({required super.physics, required super.context, super.oldPosition})
    : super(keepScrollOffset: false);

  double start = 0;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) =>
      super.applyContentDimensions(start.clamp(minScrollExtent, maxScrollExtent), maxScrollExtent);
}

/// Flutter 计算“滚到哪里能露出某个控件”时漏了 [anchor]，点输入框会跳出一整屏，这里补上。
class _ScrollView extends CustomScrollView {
  const _ScrollView({super.key, super.controller, super.anchor, super.center, super.slivers});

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
  void updateOutOfBandData(GrowthDirection growthDirection, SliverGeometry childLayoutGeometry) {
    super.updateOutOfBandData(growthDirection, childLayoutGeometry);
    // 下段排版时，上段（含顶栏留白和翻页提示）已有实际高度。短列表从顶端排起。
    if (growthDirection == GrowthDirection.forward) {
      final first = firstChild!;
      (offset as _TimelinePosition).start = anchor == 0 ? 0 : scrollOffsetOf(first, first.geometry!.scrollExtent);
    }
  }

  @override
  double scrollOffsetOf(RenderSliver child, double scrollOffsetWithinChild) =>
      super.scrollOffsetOf(child, scrollOffsetWithinChild) + anchor * size.height;
}

/// 只有主对话可以在忙时从已完成的回复开话题。
Widget? _branchButton(BuildContext context, SessionScope scope, String itemId) {
  final SessionScope(:computer, :conversation) = scope;
  final session = conversation.session ?? scope.session;
  if (conversation.timeline == null ||
      computer.branching(session.id) ||
      session.topicOf != null ||
      session.readOnly ||
      !computer.usable) {
    return null;
  }
  final topic = computer.coordinates(session);
  if (topic ? !computer.client.supports((f) => f.topics) : conversation.running || conversation.sending) return null;
  final strings = Strings.of(context);
  final at = ForkPoint(kind: ForkPointKind.item, id: itemId);
  return IconButton(
    tooltip: topic ? strings.topicFromHere : strings.branchHere,
    padding: EdgeInsets.zero,
    icon: LineIcon(
      topic ? LineIcons.chatPlus : LineIcons.arrowsSplit,
      size: context.sizes.icon,
      color: context.colors.textSecondary,
    ),
    onPressed: () => SessionPage.branch(
      context,
      topic ? OpenTopic(sessionId: session.id, at: at) : ForkSession(sessionId: session.id, at: at),
    ),
  );
}
