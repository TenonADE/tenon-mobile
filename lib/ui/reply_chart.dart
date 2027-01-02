import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/reply_data.dart';
import 'theme.dart';

class ReplyChart extends StatefulWidget {
  const ReplyChart(this.data, {super.key});
  final ReplyData data;

  @override
  State<ReplyChart> createState() => _ReplyChartState();
}

class _ReplyChartState extends State<ReplyChart> {
  int? _selected;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final colors = context.colors;
    final palette = colors.chartColors;
    final scale = MediaQuery.textScalerOf(context);
    final axis = DefaultTextStyle.of(context).style.merge(context.sizes.micro(colors.textSecondary));
    final meta = context.sizes.meta(colors.textBody);
    final row = _selected == null ? null : data.rows[_selected!];
    final series = data.header.skip(1).take(palette.length);
    // 有两行数据才画，之前先占住同样的高度。
    final blank = data.writing && data.rows.length < 2;
    final unit = data.unit;
    Widget legend(int i, String label) => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '● ',
            style: TextStyle(color: palette[i]),
          ),
          TextSpan(text: label),
        ],
      ),
      style: meta,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            if (series.isEmpty) Text('', style: meta),
            for (final (i, name) in series.indexed) legend(i, name),
            if (unit.isNotEmpty) Text(unit, style: axis),
          ],
        ),
        Semantics(
          label: [data.header, ...data.rows].map((r) => r.join(', ')).join('\n'),
          child: LayoutBuilder(
            builder: (_, bounds) {
              final size = Size(bounds.maxWidth, max(184, scale.scale(axis.fontSize!) * 14));
              if (blank) {
                return Container(
                  height: size.height,
                  decoration: BoxDecoration(color: colors.selected, borderRadius: TenonRadius.sm),
                );
              }
              final left = min(bounds.maxWidth * .28, scale.scale(axis.fontSize!) * 4);
              final plotWidth = bounds.maxWidth - left;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: (details) {
                  final x = details.localPosition.dx - left;
                  if (x < 0 || plotWidth <= 0) return;
                  final index = (x / plotWidth * data.rows.length).floor().clamp(0, data.rows.length - 1);
                  setState(() => _selected = index == _selected ? null : index);
                },
                child: CustomPaint(size: size, painter: _Plot(data, colors, axis, scale, left, _selected)),
              );
            },
          ),
        ),
        if (row == null)
          Text(data.writing ? '' : Strings.of(context).replyChartHint, style: axis)
        else
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(row.first, style: meta.copyWith(fontWeight: FontWeight.w600)),
              for (final (i, name) in series.indexed) legend(i, '$name  ${row[i + 1].isEmpty ? '—' : row[i + 1]}'),
            ],
          ),
      ],
    );
  }
}

class _Plot extends CustomPainter {
  _Plot(this.data, this.colors, this.axis, this.scale, this.left, this.selected);

  final ReplyData data;
  final TenonColors colors;
  final TextStyle axis;
  final TextScaler scale;
  final double left;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    if (left < 8) return;
    final font = scale.scale(axis.fontSize!);
    final area = Rect.fromLTRB(left, font, size.width, size.height - font * 2);
    final step = area.width / data.rows.length;
    double x(int i) => left + (i + .5) * step;
    final text = TextPainter(textDirection: TextDirection.ltr, textScaler: scale, maxLines: 1, ellipsis: '…');
    void label(String value, double width, double center, double top, {bool right = false}) {
      text.text = TextSpan(text: value, style: axis);
      text.layout(maxWidth: width);
      final dx = right ? center - text.width : center - text.width / 2;
      text.paint(canvas, Offset(dx, top - text.height / 2));
    }

    // 刻度跨过零点，按数据量级取整，正负柱都从零线起画。
    final values = data.values.expand((row) => row).whereType<double>();
    final low = values.fold(0.0, min);
    final high = values.fold(0.0, max);
    final target = high == low ? .25 : max(double.minPositive, high / 4 - low / 4);
    final power = max(double.minPositive, pow(10, (log(target) / ln10).floor()).toDouble());
    final tick = [1, 2, 2.5, 5, 10].firstWhere((v) => v * power >= target) * power;
    final bottom = (low / tick).floor();
    final top = high == low ? 4 : (high / tick).ceil();
    double y(double ticks) => area.bottom - (ticks - bottom) * area.height / (top - bottom);
    final paint = Paint();
    for (var i = bottom; i <= top; i++) {
      final value = i * tick;
      final line = y(i.toDouble());
      paint.color = i == 0 ? colors['border.strong'] : colors.borderSubtle;
      canvas.drawLine(Offset(left, line), Offset(size.width, line), paint);
      final number = double.parse(value.toStringAsPrecision(4));
      final title = number.abs() >= 100000 || number != 0 && number.abs() < .001
          ? number.toStringAsExponential()
          : number.toString().replaceFirst(RegExp(r'\.0$'), '');
      label(title, left - 6, left - 6, line, right: true);
    }
    // 每个标签放在独立的区间内，边缘的长文字也不会压住相邻标签。
    final chars = data.rows.map((r) => r.first.length).reduce(max).clamp(2, 5);
    final stride = ((font * chars + 6) / step).ceil();
    final width = min(area.width, stride * step - 4);
    var lastRight = area.left - 1;
    for (var i = 0; i < data.rows.length; i += stride) {
      final center = min(area.right - width / 2, max(area.left + width / 2, x(i)));
      if (center - width / 2 < lastRight) continue;
      lastRight = center + width / 2;
      label(data.rows[i].first, width, center, area.bottom + font * 1.2);
    }
    text.dispose();

    if (selected case final index?) {
      final dx = x(index);
      paint.color = colors.selected;
      canvas.drawRect(Rect.fromLTWH(dx - step / 2, area.top, step, area.height), paint);
    }
    final palette = colors.chartColors;
    final count = data.header.length - 1;
    final bar = min(36.0, step * .78 / count);
    for (var col = 0; col < count; col++) {
      paint.color = palette[col];
      Offset? previous;
      for (final (i, row) in data.values.indexed) {
        final value = row[col];
        if (value == null) {
          previous = null;
          continue;
        }
        final point = Offset(x(i), y(value / tick));
        if (data.line) {
          paint.strokeWidth = 2;
          if (previous != null) canvas.drawLine(previous, point, paint);
          canvas.drawCircle(point, i == selected ? 4 : min(2.75, step * .35), paint);
          previous = point;
        } else {
          final start = point.dx + (col - count / 2) * bar;
          final rect = Rect.fromPoints(Offset(start, y(0)), Offset(start + bar * .92, point.dy));
          canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(2)), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Plot old) =>
      old.data != data ||
      old.selected != selected ||
      old.colors != colors ||
      old.axis != axis ||
      old.scale != scale ||
      old.left != left;
}
