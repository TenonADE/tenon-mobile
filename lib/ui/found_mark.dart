import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/message_search.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 从搜索打开时停在的那条消息：整条垫一层淡底，命中的词再标出来。
class FoundMark extends SingleChildRenderObjectWidget {
  const FoundMark._(this.word, {super.key, super.child});

  /// 消息流要停在 [item] 时标出 [child]，其余原样返回。
  static Widget wrap(BuildContext context, SessionItem item, Widget child) {
    final view = context.findAncestorStateOfType<TimelineViewState>();
    if (view?.widget.stepId == item.id) return FoundMark._('', key: view!.foundKey, child: child);
    return switch (view?.widget.found) {
      final found? when found.itemId == item.id => FoundMark._(found.word, key: view!.foundKey, child: child),
      _ => child,
    };
  }

  /// 淡底比消息向外多出这么多。
  static const margin = 6.0;

  final String word;

  RegExp get pattern => RegExp(RegExp.escape(word), caseSensitive: false, unicode: true);

  static Color highlight(TenonColors colors) => colors.link.withValues(alpha: 0.3);

  @override
  RenderFoundMark createRenderObject(BuildContext context) => RenderFoundMark(pattern, context.colors);

  @override
  void updateRenderObject(BuildContext context, RenderFoundMark renderObject) => renderObject.colors = context.colors;
}

class RenderFoundMark extends RenderProxyBox {
  RenderFoundMark(this._word, this._colors);

  final RegExp _word;
  TenonColors _colors;

  set colors(TenonColors value) {
    if (value == _colors) return;
    _colors = value;
    markNeedsPaint();
  }

  /// 命中的词第一次出现的位置。跨着 Markdown 标记时找不到，为 null。
  Rect? get hit => _find().boxes.firstOrNull;

  /// 折行时有几块。[scrolls] 表示在横向滚动的代码或表格里。
  ({List<Rect> boxes, bool scrolls}) _find() {
    if (_word.pattern.isEmpty) return (boxes: const [], scrolls: false);
    ({List<Rect> boxes, bool scrolls})? found;
    void visit(RenderObject object, bool scrolls) {
      if (found != null) return;
      if (object is RenderParagraph) {
        if (_word.firstMatch(object.text.toPlainText(includeSemanticsLabels: false)) case final match?) {
          final transform = object.getTransformTo(this);
          final selection = TextSelection(baseOffset: match.start, extentOffset: match.end);
          final boxes = object.getBoxesForSelection(selection, boxHeightStyle: ui.BoxHeightStyle.max);
          found = (
            boxes: [for (final box in boxes) MatrixUtils.transformRect(transform, box.toRect())],
            scrolls: scrolls,
          );
        }
      }
      object.visitChildren((child) => visit(child, scrolls || object is RenderAbstractViewport));
    }

    visit(child!, false);
    return found ?? (boxes: const [], scrolls: false);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.canvas.drawRRect(
      TenonRadius.md.toRRect((offset & size).inflate(FoundMark.margin)),
      Paint()..color = _colors.tint,
    );
    super.paint(context, offset);
    final (:boxes, :scrolls) = _find();
    // 横向滚动时这里不重画，标记会留在原地，代码里的标记由 CodeBlock 随文字一起画。
    if (scrolls) return;
    final paint = Paint()..color = FoundMark.highlight(_colors);
    for (final box in boxes) {
      context.canvas.drawRect(box.shift(offset), paint);
    }
  }
}
