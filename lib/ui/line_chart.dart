import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:onyx/onyx.dart';

import '../money.dart';
import 'bar_chart.dart';

/// Two running totals on one scale: this month in ink, the one before in grey.
/// The legend reads both at the day picked; tap or drag to move it.
class RunningTotalChart extends StatefulWidget {
  const RunningTotalChart({
    super.key,
    required this.current,
    required this.previous,
    required this.currentName,
    required this.previousName,
    required this.dayLabel,
    required this.semanticLabel,
    this.axisLabels = const {},
    this.height = 160,
  });

  /// Total by the end of each day; stops at today.
  final List<int> current;
  final List<int> previous;
  final String currentName, previousName;

  /// "28 Dec" for a day of the current month, by index.
  final String Function(int index) dayLabel;
  final String semanticLabel;
  final Map<int, String> axisLabels;
  final double height;

  @override
  State<RunningTotalChart> createState() => _RunningTotalChartState();
}

class _RunningTotalChartState extends State<RunningTotalChart> {
  int? _picked;

  @override
  void didUpdateWidget(RunningTotalChart old) {
    super.didUpdateWidget(old);
    if (old.current.length != widget.current.length || old.currentName != widget.currentName) _picked = null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.colors;
    final text = context.type;
    final w = widget;
    final days = math.max(w.axisLabels.keys.fold(0, math.max) + 1, math.max(w.current.length, w.previous.length));
    final day = (_picked ?? w.current.length - 1).clamp(0, days - 1);
    // Past today, or past the end of a shorter month, there is only the total so far.
    int at(List<int> totals) => totals.isEmpty ? 0 : totals[math.min(day, totals.length - 1)];

    void pick(double dx, double width) => setState(() => _picked = (dx / width * days).floor().clamp(0, days - 1));

    return Semantics(
      label: w.semanticLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Day ${day + 1} · ${w.dayLabel(day)}', style: text.small),
          const SizedBox(height: OSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Key(color: t.ink, name: w.currentName, amountMinor: at(w.current)),
              ),
              const SizedBox(width: OSpace.md),
              Expanded(
                child: _Key(color: t.inkFaint, name: w.previousName, amountMinor: at(w.previous)),
              ),
            ],
          ),
          const SizedBox(height: OSpace.lg),
          LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => pick(d.localPosition.dx, box.maxWidth),
              onHorizontalDragUpdate: (d) => pick(d.localPosition.dx, box.maxWidth),
              child: SizedBox(
                height: w.height,
                width: box.maxWidth,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _LinesPainter(
                      current: w.current,
                      previous: w.previous,
                      days: days,
                      day: day,
                      ink: t.ink,
                      grey: t.inkFaint,
                      line: t.lineStrong,
                      surface: t.surface,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (w.axisLabels.isNotEmpty) ChartAxis(labels: w.axisLabels, slots: days),
        ],
      ),
    );
  }
}

/// A short stroke in the line's colour, the name and its value.
class _Key extends StatelessWidget {
  const _Key({required this.color, required this.name, required this.amountMinor});

  final Color color;
  final String name;
  final int amountMinor;

  @override
  Widget build(BuildContext context) {
    final text = context.type;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 16,
              height: 3,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(ORadius.pill)),
            ),
            const SizedBox(width: OSpace.sm),
            Flexible(
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.small),
            ),
          ],
        ),
        const SizedBox(height: OSpace.xxs),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(formatMoney(amountMinor, appCurrency, round: true), style: text.title3.tabular),
        ),
      ],
    );
  }
}

class _LinesPainter extends CustomPainter {
  _LinesPainter({
    required this.current,
    required this.previous,
    required this.days,
    required this.day,
    required this.ink,
    required this.grey,
    required this.line,
    required this.surface,
  });

  final List<int> current, previous;
  final int days, day;
  final Color ink, grey, line, surface;

  @override
  void paint(Canvas canvas, Size size) {
    final top = math.max(1, math.max(current.fold(0, math.max), previous.fold(0, math.max)));
    final slot = size.width / days;
    final baseline = size.height - 1;
    Offset point(List<int> totals, int i) =>
        Offset(slot * i + slot / 2, baseline - totals[i] / top * (size.height - 10));

    void draw(List<int> totals, Color color) {
      if (totals.isEmpty) return;
      final path = Path()..moveTo(point(totals, 0).dx, point(totals, 0).dy);
      for (var i = 1; i < totals.length; i++) {
        path.lineTo(point(totals, i).dx, point(totals, i).dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    final hairline = Paint()
      ..color = line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, baseline + 0.5), Offset(size.width, baseline + 0.5), hairline);
    final x = slot * day + slot / 2;
    canvas.drawLine(Offset(x, 0), Offset(x, baseline), hairline);

    draw(previous, grey);
    draw(current, ink);

    void dot(List<int> totals, Color color) {
      if (day >= totals.length) return;
      final p = point(totals, day);
      canvas.drawCircle(p, 6, Paint()..color = surface);
      canvas.drawCircle(p, 4, Paint()..color = color);
    }

    dot(previous, grey);
    dot(current, ink);
  }

  @override
  bool shouldRepaint(_LinesPainter old) =>
      old.current != current || old.previous != previous || old.day != day || old.ink != ink;
}
