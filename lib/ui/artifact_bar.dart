import 'dart:math';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/canvas_pager.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 产物页的顶栏：返回、标题、更多。画布有多页时左右翻页，也能在标题上横滑。
class ArtifactBar extends StatefulWidget {
  const ArtifactBar(
    this.title, {
    required this.version,
    required this.newer,
    required this.canvas,
    required this.onLatest,
    required this.onTurn,
    required this.onMore,
    super.key,
  });

  final String title;

  /// 没有产物 ID 的 HTML 为 null。
  final String? version;
  final int? newer;
  final CanvasPager canvas;
  final VoidCallback onLatest;
  final void Function(int delta) onTurn;
  final VoidCallback onMore;

  /// 和对话顶栏一样，系统字号更大时只放大到这里。
  static const _maxScale = 1.3;

  static double heightOf(BuildContext context) {
    final sizes = context.sizes;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxScale);
    final lines = [sizes.title(Colors.black), sizes.meta(Colors.black)];
    return max(
      SpaceTokens.space4 * 2 + 44,
      lines.fold(SpaceTokens.space4, (sum, style) => sum + scaler.scale(style.fontSize!) * style.height!),
    ).ceilToDouble();
  }

  @override
  State<ArtifactBar> createState() => _ArtifactBarState();
}

class _ArtifactBarState extends State<ArtifactBar> {
  double _dragStart = 0;

  void _dragEnd(DragEndDetails event) {
    final distance = event.globalPosition.dx - _dragStart;
    final speed = event.primaryVelocity ?? 0;
    if (speed.abs() > 300) {
      widget.onTurn(speed < 0 ? 1 : -1);
    } else if (distance.abs() >= context.sizes.button) {
      widget.onTurn(distance < 0 ? 1 : -1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ArtifactBar(:canvas, :newer, :onTurn) = widget;
    final s = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final many = canvas.count > 1;
    final title = many ? canvas.current!.title : widget.title;
    final note = sizes.meta(colors.textSecondary);
    final details = [if (many) '${canvas.number}/${canvas.count}', ?widget.version];
    final heading = InkWell(
      onTap: newer == null ? null : widget.onLatest,
      borderRadius: TenonRadius.md,
      child: SizedBox.expand(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              title,
              semanticsLabel: many ? '${widget.title} · $title' : null,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sizes.title(colors.textPrimary),
            ),
            if (details.isNotEmpty)
              Text.rich(
                TextSpan(
                  text: [...details, if (newer != null) ''].join(' · '),
                  children: [
                    if (newer != null)
                      TextSpan(
                        text: s.artifactNewer(newer),
                        style: TextStyle(color: colors.link),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: note,
              ),
          ],
        ),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: colors['wall.panel'],
        border: Border(bottom: BorderSide(color: colors['wall.line'])),
      ),
      padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space4),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: ArtifactBar._maxScale,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              RoundButton(
                LineIcons.caretLeft,
                label: s.back,
                plain: true,
                onPressed: () => Navigator.maybePop(context),
              ),
              Expanded(
                // 横滑只在标题栏翻页，正文手势留给网页。
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onHorizontalDragStart: many ? (event) => _dragStart = event.globalPosition.dx : null,
                  onHorizontalDragEnd: many ? _dragEnd : null,
                  child: many
                      // 宽度固定，箭头紧挨标题，又不随标题长短移动，也不贴着返回和更多。
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 320),
                              child: Row(
                                children: [
                                  RoundButton(
                                    LineIcons.arrowLeft,
                                    label: s.canvasPrevious,
                                    plain: true,
                                    onPressed: canvas.hasPrevious ? () => onTurn(-1) : null,
                                  ),
                                  Expanded(child: heading),
                                  RoundButton(
                                    LineIcons.arrowRight,
                                    label: s.canvasNext,
                                    plain: true,
                                    onPressed: canvas.hasNext ? () => onTurn(1) : null,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      : heading,
                ),
              ),
              RoundButton(LineIcons.dotsThree, label: s.sessionMore, plain: true, onPressed: widget.onMore),
            ],
          ),
        ),
      ),
    );
  }
}
