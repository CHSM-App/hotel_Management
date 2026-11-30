import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';

import '../../domain/models/report.dart';
import '../../widgets/h_scroll_table.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

/// Shared bits across the three report panels — the stat grid, the loading
/// and error states, and the booking-status pill.

class ReportLoading extends StatelessWidget {
  const ReportLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppTheme.s48),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

class ReportError extends StatelessWidget {
  final String message;

  const ReportError({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return NeuNotice(icon: Icons.cloud_off_rounded, message: message);
  }
}

class StatItem {
  final String label;
  final String value;
  final bool accent;
  final String? note;

  const StatItem({required this.label, required this.value, this.accent = false, this.note});
}

/// A wrapping grid of stat tiles, the phone equivalent of the web's
/// `.reports-panel__stat-grid`.
class StatGrid extends StatelessWidget {
  final List<StatItem> items;

  final int columns;
  final bool compact;

  const StatGrid({super.key, required this.items, this.columns = 2, this.compact = true});

  Widget _buildCard(BuildContext context, StatItem item) {
    return NeuCard(
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 6)
          : const EdgeInsets.all(AppTheme.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w400),
            overflow: TextOverflow.ellipsis,
          ),
          SizedBox(height: compact ? 2 : 4),
          Text(
            item.value,
            style: (compact ? Theme.of(context).textTheme.titleMedium : Theme.of(context).textTheme.titleLarge)?.copyWith(
              color: item.accent ? AppTheme.accent : AppTheme.heading,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          if (item.note != null) ...[
            const SizedBox(height: 2),
            Text(
              item.note!,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = AppTheme.isDesktop(context);
    return LayoutBuilder(
      builder: (context, box) {
        // Desktop: web `auto-fit minmax(170px, 1fr)` — as many columns as fit.
        final cols = desktop && box.maxWidth.isFinite
            ? ((box.maxWidth + AppTheme.s8) / (170 + AppTheme.s8)).floor().clamp(2, 6)
            : columns;
        final rows = <Widget>[];
        for (var i = 0; i < items.length; i += cols) {
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < cols; c++) ...[
                    if (c > 0) const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: i + c < items.length ? _buildCard(context, items[i + c]) : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
          if (i + cols < items.length) rows.add(const SizedBox(height: AppTheme.s8));
        }
        return Column(children: rows);
      },
    );
  }
}

/// A day-by-day area/line chart, optionally overlaid with a prior-period
/// line for comparison — the phone equivalent of the web's `TrendChart`,
/// used for "Daily revenue". Scaled to whatever min/max the data actually
/// reaches, never a hardcoded axis.
class ReportTrendChart extends StatelessWidget {
  final String title;
  final List<num> values;
  final List<num>? priorValues;
  final String firstLabel;
  final String midLabel;
  final String lastLabel;
  final String Function(num value) formatValue;
  final bool showComparison;
  final String? priorCaption;

  const ReportTrendChart({
    super.key,
    required this.title,
    required this.values,
    this.priorValues,
    required this.firstLabel,
    required this.midLabel,
    required this.lastLabel,
    required this.formatValue,
    this.showComparison = false,
    this.priorCaption,
  });

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (showComparison)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _legendDot(context, AppTheme.accent, 'This period'),
                  const SizedBox(width: AppTheme.s12),
                  _legendDot(context, AppTheme.muted, 'Prior period'),
                ],
              ),
          ],
        ),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.fromLTRB(AppTheme.s8, AppTheme.s16, AppTheme.s16, AppTheme.s8),
          child: SizedBox(
            height: 180,
            child: LayoutBuilder(
              builder: (context, constraints) => CustomPaint(
                size: Size(constraints.maxWidth, constraints.maxHeight),
                painter: _TrendPainter(
                  values: values,
                  priorValues: priorValues,
                  formatValue: formatValue,
                  labelStyle: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted) ??
                      const TextStyle(),
                  firstLabel: firstLabel,
                  midLabel: midLabel,
                  lastLabel: lastLabel,
                ),
              ),
            ),
          ),
        ),
        if (priorCaption != null) ...[
          const SizedBox(height: AppTheme.s8),
          Text(
            priorCaption!,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
          ),
        ],
      ],
    );
  }

  Widget _legendDot(BuildContext context, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted)),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<num> values;
  final List<num>? priorValues;
  final String Function(num value) formatValue;
  final TextStyle labelStyle;
  final String firstLabel;
  final String midLabel;
  final String lastLabel;

  const _TrendPainter({
    required this.values,
    required this.priorValues,
    required this.formatValue,
    required this.labelStyle,
    required this.firstLabel,
    required this.midLabel,
    required this.lastLabel,
  });

  void _drawDashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dashWidth = 3.0;
    const gapWidth = 3.0;
    final total = (to - from).distance;
    if (total <= 0) return;
    final direction = (to - from) / total;
    var drawn = 0.0;
    while (drawn < total) {
      final segEnd = (drawn + dashWidth).clamp(0, total).toDouble();
      canvas.drawLine(from + direction * drawn, from + direction * segEnd, paint);
      drawn += dashWidth + gapWidth;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const padBottom = 18.0;
    const padTop = 4.0;
    const gridFractions = [0.0, 0.25, 0.5, 0.75, 1.0];

    final allValues = [...values, ...?priorValues];
    final maxValue = allValues.fold<num>(1, (a, b) => b > a ? b : a);

    // Left gutter sized to the widest y-axis value label.
    var padLeft = 4.0;
    final axisLabelPainters = <TextPainter>[];
    for (final frac in gridFractions) {
      final painter = TextPainter(
        text: TextSpan(text: formatValue((maxValue * frac).round()), style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      axisLabelPainters.add(painter);
      if (painter.width + 8 > padLeft) padLeft = painter.width + 8;
    }

    final plotW = size.width - padLeft;
    final plotH = size.height - padTop - padBottom;
    if (plotW <= 0 || plotH <= 0) return;

    Offset pointAt(int i, int count, num value) {
      final x = padLeft + (count <= 1 ? 0 : (i / (count - 1)) * plotW);
      final y = padTop + plotH - (value / maxValue) * plotH;
      return Offset(x, y);
    }

    // Gridlines: solid top/bottom axis, dashed in between, with a value
    // label on the left of each.
    final gridPaint = Paint()
      ..color = AppTheme.border
      ..strokeWidth = 1;
    for (var i = 0; i < gridFractions.length; i++) {
      final frac = gridFractions[i];
      final y = padTop + plotH * (1 - frac);
      if (frac == 0.0 || frac == 1.0) {
        canvas.drawLine(Offset(padLeft, y), Offset(size.width, y), gridPaint);
      } else {
        _drawDashedLine(canvas, Offset(padLeft, y), Offset(size.width, y), gridPaint);
      }
      final labelPainter = axisLabelPainters[i];
      labelPainter.paint(canvas, Offset(padLeft - 6 - labelPainter.width, y - labelPainter.height / 2));
    }

    if (priorValues != null && priorValues!.isNotEmpty) {
      final priorPath = Path();
      for (var i = 0; i < priorValues!.length; i++) {
        final p = pointAt(i, priorValues!.length, priorValues![i]);
        if (i == 0) {
          priorPath.moveTo(p.dx, p.dy);
        } else {
          priorPath.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
        priorPath,
        Paint()
          ..color = AppTheme.muted
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    if (values.isNotEmpty) {
      final linePath = Path();
      final areaPath = Path();
      for (var i = 0; i < values.length; i++) {
        final p = pointAt(i, values.length, values[i]);
        if (i == 0) {
          linePath.moveTo(p.dx, p.dy);
          areaPath.moveTo(p.dx, padTop + plotH);
          areaPath.lineTo(p.dx, p.dy);
        } else {
          linePath.lineTo(p.dx, p.dy);
          areaPath.lineTo(p.dx, p.dy);
        }
      }
      final last = pointAt(values.length - 1, values.length, values[values.length - 1]);
      areaPath.lineTo(last.dx, padTop + plotH);
      areaPath.close();

      canvas.drawPath(areaPath, Paint()..color = AppTheme.accent.withValues(alpha: 0.12));
      canvas.drawPath(
        linePath,
        Paint()
          ..color = AppTheme.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      canvas.drawCircle(last, 3, Paint()..color = AppTheme.accent);

      final lastValuePainter = TextPainter(
        text: TextSpan(
          text: formatValue(values.last),
          style: labelStyle.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      final labelX = (last.dx - lastValuePainter.width).clamp(0, size.width - lastValuePainter.width).toDouble();
      final labelY = (last.dy - lastValuePainter.height - 4).clamp(0, size.height).toDouble();
      lastValuePainter.paint(canvas, Offset(labelX, labelY));
    }

    void drawLabel(String text, double x, TextAlign align) {
      if (text.isEmpty) return;
      final painter = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textAlign: align,
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = switch (align) {
        TextAlign.left => x,
        TextAlign.right => x - painter.width,
        _ => x - painter.width / 2,
      };
      painter.paint(canvas, Offset(dx, size.height - padBottom + 4));
    }

    drawLabel(firstLabel, padLeft, TextAlign.left);
    drawLabel(midLabel, padLeft + plotW / 2, TextAlign.center);
    drawLabel(lastLabel, size.width, TextAlign.right);
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.priorValues != priorValues;
}

/// "1 Sept" from an ISO date string — the trend chart's axis labels.
String formatShortDate(String iso) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${parsed.day} ${months[parsed.month - 1]}';
}

/// A "vs. prior period" badge — up/down arrow and percent, flat, or "no
/// prior data" when there's nothing to compare against. The phone
/// equivalent of the web's `DeltaBadge`.
class ReportDeltaBadge extends StatelessWidget {
  final num? current;
  final num? prior;
  final String suffix;
  final bool light;

  const ReportDeltaBadge({
    super.key,
    required this.current,
    required this.prior,
    this.suffix = 'vs. prior period',
    this.light = false,
  });

  @override
  Widget build(BuildContext context) {
    final mutedColor = light ? Colors.white70 : AppTheme.muted;
    if (prior == null || prior == 0 || current == null) {
      return Text('No prior data', style: TextStyle(fontSize: 11, color: mutedColor));
    }
    final delta = ((current! - prior!) / prior!) * 100;
    final rounded = (delta.abs() * 10).round() / 10;
    if (rounded < 0.1) {
      return Text('Flat $suffix', style: TextStyle(fontSize: 11, color: mutedColor));
    }
    final up = delta > 0;
    final color = light ? Colors.white : (up ? AppTheme.vacant : AppTheme.danger);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 12, color: color),
        ),
        const SizedBox(width: 2),
        Flexible(
          child: Text(
            '$rounded% $suffix',
            style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// One card of a [KpiRow].
class KpiCardData {
  final String label;
  final String value;
  final String sub;
  final Widget? delta;
  final bool primary;

  const KpiCardData({
    required this.label,
    required this.value,
    required this.sub,
    this.delta,
    this.primary = false,
  });
}

/// A row of headline KPI cards, the first optionally filled solid as the
/// primary figure — the phone equivalent of the web's `.kpi-row`.
class KpiRow extends StatelessWidget {
  final List<KpiCardData> items;

  const KpiRow({super.key, required this.items});

  static int columnsFor(Tier t) => switch (t) {
    Tier.phone || Tier.tablet => 2,
    Tier.laptop => 3,
    Tier.desktop || Tier.wide => 4,
  };

  Widget _buildCard(KpiCardData item) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(
        color: item.primary ? AppTheme.accent : AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        boxShadow: AppTheme.subtle,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.label.toUpperCase(),
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 0.4,
              fontWeight: FontWeight.w600,
              color: item.primary ? Colors.white70 : AppTheme.muted,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            item.value,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: item.primary ? Colors.white : AppTheme.heading,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          if (item.delta != null) ...[const SizedBox(height: 2), item.delta!],
          const SizedBox(height: 2),
          Text(
            item.sub,
            style: TextStyle(
              fontSize: 11,
              color: item.primary ? Colors.white70 : AppTheme.muted,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tier = AppTheme.tier(context);
    return LayoutBuilder(
      builder: (context, box) {
        // Web `.kpi-row`: 2 on a phone/tablet, 3 on a laptop, 4 from a desktop
        // up; a narrow pane (a split view) drops back to 2.
        final cols = box.maxWidth >= 640 ? columnsFor(tier) : 2;
        final rows = <Widget>[];
        for (var i = 0; i < items.length; i += cols) {
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < cols; c++) ...[
                    if (c > 0) const SizedBox(width: AppTheme.s8),
                    Expanded(
                      child: i + c < items.length ? _buildCard(items[i + c]) : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
          if (i + cols < items.length) rows.add(const SizedBox(height: AppTheme.s8));
        }
        return Column(children: rows);
      },
    );
  }
}

/// One method's slice of a [ReportPaymentMix].
class PaymentMixSlice {
  final String label;
  final num amount;
  final Color color;

  const PaymentMixSlice({required this.label, required this.amount, required this.color});
}

/// A single stacked bar split by payment method, with a legend beneath —
/// the phone equivalent of the web's inline payment-mix bar, used for
/// "Payment mix".
class ReportPaymentMix extends StatelessWidget {
  final String title;
  final List<PaymentMixSlice> slices;
  final String Function(num value) formatValue;

  const ReportPaymentMix({
    super.key,
    required this.title,
    required this.slices,
    required this.formatValue,
  });

  @override
  Widget build(BuildContext context) {
    final live = slices.where((s) => s.amount > 0).toList();
    if (live.isEmpty) return const SizedBox.shrink();
    final total = live.fold<num>(0, (sum, s) => sum + s.amount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.all(AppTheme.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.rSmall),
                child: SizedBox(
                  height: 18,
                  child: Row(
                    children: [
                      for (final s in live)
                        Expanded(flex: (s.amount * 1000 / total).round().clamp(1, 100000), child: Container(color: s.color)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppTheme.s12),
              for (final s in live)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(width: 10, height: 10, decoration: BoxDecoration(color: s.color, shape: BoxShape.circle)),
                      const SizedBox(width: AppTheme.s8),
                      Expanded(
                        child: Text(
                          s.label,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        formatValue(s.amount),
                        style: Theme.of(
                          context,
                        ).textTheme.labelSmall?.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${(s.amount / total * 100).round()}%',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One flagged item of a [ReportInsightList] — a plain-language note an
/// owner can act on.
class ReportInsight {
  final String tone;
  final String title;
  final String body;

  const ReportInsight({required this.tone, required this.title, required this.body});
}

/// A short list of plain-language flags derived from the figures already on
/// the page — the phone equivalent of the web's "What needs a look" list.
class ReportInsightList extends StatelessWidget {
  final String title;
  final List<ReportInsight> insights;

  const ReportInsightList({super.key, required this.title, required this.insights});

  @override
  Widget build(BuildContext context) {
    if (insights.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.all(AppTheme.s4),
          child: Column(
            children: [
              for (var i = 0; i < insights.length; i++)
                Container(
                  padding: const EdgeInsets.all(AppTheme.s12),
                  decoration: BoxDecoration(
                    border: i < insights.length - 1
                        ? const Border(bottom: BorderSide(color: AppTheme.border))
                        : null,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(_icon(insights[i].tone), size: 18, color: _color(insights[i].tone)),
                      const SizedBox(width: AppTheme.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              insights[i].title,
                              style: Theme.of(
                                context,
                              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: AppTheme.heading),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              insights[i].body,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  IconData _icon(String tone) => switch (tone) {
    'warn' => Icons.warning_amber_rounded,
    'good' => Icons.check_circle_outline_rounded,
    _ => Icons.info_outline_rounded,
  };

  Color _color(String tone) => switch (tone) {
    'warn' => AppTheme.draft,
    'good' => AppTheme.vacant,
    _ => AppTheme.accent,
  };
}

/// A local From/To date filter for tabs that load their full history once
/// and filter it client-side (Expenses, Other Income, Assets) — same look
/// and behaviour as the shared server-side range picker the date-ranged
/// tabs use (_RangePicker/_DateField in reports_screen.dart), just wired to
/// filter the already-loaded list instead of re-fetching.
class ReportDateRangeFilter extends StatelessWidget {
  final String fromDate;
  final String toDate;
  final ValueChanged<String> onFromChanged;
  final ValueChanged<String> onToChanged;

  const ReportDateRangeFilter({
    super.key,
    required this.fromDate,
    required this.toDate,
    required this.onFromChanged,
    required this.onToChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _DateFilterField(label: 'From', value: fromDate, onPick: onFromChanged),
        ),
        const SizedBox(width: AppTheme.s8),
        Expanded(
          child: _DateFilterField(
            label: 'To',
            value: toDate,
            minDate: fromDate,
            onPick: onToChanged,
          ),
        ),
      ],
    );
  }
}

class _DateFilterField extends StatelessWidget {
  final String label;
  final String value;
  final String? minDate;
  final ValueChanged<String> onPick;

  const _DateFilterField({
    required this.label,
    required this.value,
    required this.onPick,
    this.minDate,
  });

  @override
  Widget build(BuildContext context) {
    final parsed = DateTime.tryParse(value);
    return GestureDetector(
      onTap: () async {
        final now = DateTime.now();
        final min = minDate != null ? DateTime.tryParse(minDate!) : null;
        final picked = await showAppDatePicker(
          context: context,
          initialDate: parsed ?? now,
          firstDate: min ?? DateTime(now.year - 10),
          lastDate: DateTime(now.year + 1),
        );
        if (picked == null) return;
        final iso =
            '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
        onPick(iso);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 7),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(AppTheme.rLarge),
          border: Border.all(color: AppTheme.border),
          boxShadow: AppTheme.subtle,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: AppTheme.accent,
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Icon(Icons.calendar_today_rounded, size: 11, color: Colors.white),
            ),
            const SizedBox(width: AppTheme.s8),
            Flexible(
              child: Text(
                parsed == null ? label : '${parsed.day} ${_monthShort(parsed.month)} ${parsed.year}',
                style: TextStyle(
                  color: parsed == null ? AppTheme.muted : AppTheme.heading,
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _monthShort(int month) => const [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ][month - 1];
}

/// One wedge of a [ReportDonut].
class DonutSlice {
  final String label;
  final num value;
  final Color color;

  const DonutSlice({required this.label, required this.value, required this.color});
}

/// A ring chart with a centered total and a legend beneath it — the phone
/// equivalent of the web's `Donut`, used for "Revenue mix".
class ReportDonut extends StatelessWidget {
  final String title;
  final List<DonutSlice> slices;
  final String centerLabel;
  final String? centerSub;
  final String Function(num value)? formatValue;

  const ReportDonut({
    super.key,
    required this.title,
    required this.slices,
    required this.centerLabel,
    this.centerSub,
    this.formatValue,
  });

  @override
  Widget build(BuildContext context) {
    final live = slices.where((s) => s.value > 0).toList();
    if (live.isEmpty) return const SizedBox.shrink();
    final total = live.fold<num>(0, (sum, s) => sum + s.value);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.all(AppTheme.s16),
          child: Column(
            children: [
              SizedBox(
                width: 160,
                height: 160,
                child: CustomPaint(
                  painter: _DonutPainter(slices: live),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          centerLabel,
                          style: Theme.of(
                            context,
                          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          textAlign: TextAlign.center,
                        ),
                        if (centerSub != null)
                          Text(
                            centerSub!,
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              Column(
                children: [
                  for (final s in live)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(color: s.color, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: AppTheme.s8),
                          Expanded(
                            child: Text(
                              s.label,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.text),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (formatValue != null) ...[
                            Text(
                              formatValue!(s.value),
                              style: Theme.of(
                                context,
                              ).textTheme.labelSmall?.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            '${(total > 0 ? s.value / total * 100 : 0).round()}%',
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<DonutSlice> slices;

  const _DonutPainter({required this.slices});

  @override
  void paint(Canvas canvas, Size size) {
    final total = slices.fold<num>(0, (sum, s) => sum + s.value);
    if (total <= 0) return;
    final strokeWidth = size.shortestSide * 0.16;
    final rect = Rect.fromLTWH(
      strokeWidth / 2,
      strokeWidth / 2,
      size.width - strokeWidth,
      size.height - strokeWidth,
    );
    var startAngle = -3.14159265 / 2;
    for (final s in slices) {
      final sweep = (s.value / total) * 2 * 3.14159265;
      final paint = Paint()
        ..color = s.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) => oldDelegate.slices != slices;
}

/// A horizontal bar per row, each fill sized relative to the largest value
/// in the set (so the top row is always full width) — the phone equivalent
/// of the web's `BarList`, used for "Occupancy by room category" and
/// "Venue utilisation".
class ReportBarList extends StatelessWidget {
  final String title;
  final List<(String label, num value)> rows;
  final String Function(num value) formatValue;
  final Color color;

  const ReportBarList({
    super.key,
    required this.title,
    required this.rows,
    this.formatValue = _defaultFormatValue,
    this.color = AppTheme.accent,
  });

  static String _defaultFormatValue(num value) => '${value.round()}%';

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final max = rows.map((r) => r.$2).fold<num>(1, (a, b) => b > a ? b : a);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.all(AppTheme.s12),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const SizedBox(height: AppTheme.s12),
                _bar(context, rows[i].$1, rows[i].$2, max),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _bar(BuildContext context, String label, num value, num max) {
    final fraction = (value / max).clamp(0, 1).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.text),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              formatValue(value),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppTheme.rSmall),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 8,
            backgroundColor: AppTheme.border,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ],
    );
  }
}

/// A numbered ranked list — position, name, an optional secondary line, and
/// a right-aligned value. The phone equivalent of the web's `RankList`, used
/// for "What's selling".
class ReportRankList extends StatelessWidget {
  final String title;
  final List<(String label, String? sub, String value)> rows;

  const ReportRankList({super.key, required this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: AppTheme.s12),
                  decoration: BoxDecoration(
                    border: i < rows.length - 1
                        ? const Border(bottom: BorderSide(color: AppTheme.border))
                        : null,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text(
                          '${i + 1}',
                          style: Theme.of(
                            context,
                          ).textTheme.labelSmall?.copyWith(color: AppTheme.accent, fontWeight: FontWeight.w700),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rows[i].$1,
                              style: Theme.of(
                                context,
                              ).textTheme.bodyMedium?.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (rows[i].$2 != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                rows[i].$2!,
                                style: Theme.of(
                                  context,
                                ).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Text(
                        rows[i].$3,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyMedium?.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A register/list section that starts collapsed, with its title on the
/// left and a "View list"/"Hide list" toggle (arrow + label) on the right —
/// so a long table doesn't dominate the tab on first open.
/// A report page shows figures and findings; the rows behind them open here,
/// on their own screen, only when someone wants to check a figure. The full
/// lists are in the PDF and Excel downloads.
class ReportDetails extends StatelessWidget {
  final String title;
  final Widget child;

  const ReportDetails({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              backgroundColor: AppTheme.bg,
              appBar: AppBar(title: Text(title)),
              body: ListView(padding: const EdgeInsets.all(AppTheme.s16), children: [child]),
            ),
          ),
        ),
        icon: const Icon(Icons.table_rows_rounded, size: 18),
        label: Text('View details: $title'),
      ),
    );
  }
}

/// "What needs a look" for one report; says so plainly when nothing does.
class ReportFindings extends StatelessWidget {
  final List<ReportInsight> insights;

  const ReportFindings(this.insights, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.s16),
      child: insights.isEmpty
          ? Text('Nothing here needs attention for these dates.', style: Theme.of(context).textTheme.bodySmall)
          : ReportInsightList(title: 'What needs a look', insights: insights),
    );
  }
}

/// One column of a [ReportDataTable] — a fixed pixel width (rather than a
/// flex) because the table scrolls horizontally instead of squeezing to fit,
/// the same trade-off the web's `.dash-table-scroll` makes.
class ReportTableColumn {
  final String label;
  final double width;
  final TextAlign align;

  const ReportTableColumn(this.label, {this.width = 90, this.align = TextAlign.left});
}

/// A real data grid for a report register — the phone equivalent of the
/// web's `.dash-table` inside `.dash-table-scroll`: an uppercase muted
/// header on a tinted band, light zebra striping, right-aligned money
/// columns, and horizontal scroll instead of wrapping or stacking, so the
/// column set matches the PDF register exactly rather than inventing a
/// second layout for the same data.
class ReportDataTable extends StatelessWidget {
  final List<ReportTableColumn> columns;
  final List<List<String>> rows;
  final List<String>? totals;

  const ReportDataTable({
    super.key,
    required this.columns,
    required this.rows,
    this.totals,
  });

  double get _width => columns.fold(0, (sum, c) => sum + c.width);

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: true,
          child: TableSheet(
            width: _width,
            child: StickyHeaderTable(
              header: _row(
                  context,
                  columns.map((c) => c.label.toUpperCase()).toList(),
                  columns.map((c) => c.align).toList(),
                  header: true,
                ),
              rows: [
                      for (var i = 0; i < rows.length; i++)
                        _row(
                          context,
                          rows[i],
                          columns.map((c) => c.align).toList(),
                          shaded: i.isOdd,
                        ),
                      if (totals != null)
                        _row(
                          context,
                          totals!,
                          columns.map((c) => c.align).toList(),
                          bold: true,
                          border: true,
                        ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    List<String> cells,
    List<TextAlign> aligns, {
    bool header = false,
    bool shaded = false,
    bool bold = false,
    bool border = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: header
            ? AppTheme.sidebarBrandWash
            : shaded
            ? AppTheme.bg
            : AppTheme.card,
        border: Border(
          bottom: BorderSide(
            color: header ? AppTheme.sidebarBrandWashEdge : AppTheme.border,
            width: header || border ? 1.4 : 0.8,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (var i = 0; i < columns.length; i++)
            TableCol(
              width: columns[i].width,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.s8,
                  vertical: header ? 12 : 11,
                ),
                child: Text(
                  i < cells.length ? cells[i] : '',
                  textAlign: aligns[i],
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: header
                      ? Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Colors.black,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          fontSize: 12,
                        )
                      : Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: bold ? AppTheme.heading : AppTheme.text,
                          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                          fontSize: 13,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A 24-bar histogram of order counts by hour of day, the peak hour
/// highlighted — the phone equivalent of the web's FoodAnalytics.jsx bar
/// chart, used for "Orders by hour of day".
class ReportHourlyBars extends StatelessWidget {
  final String title;
  final List<OrdersByHour> hours;

  const ReportHourlyBars({super.key, required this.title, required this.hours});

  @override
  Widget build(BuildContext context) {
    if (hours.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            Text(
              'This period',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.fromLTRB(AppTheme.s4, AppTheme.s16, AppTheme.s12, AppTheme.s8),
          child: SizedBox(
            height: 150,
            child: LayoutBuilder(
              builder: (context, constraints) => CustomPaint(
                size: Size(constraints.maxWidth, constraints.maxHeight),
                painter: _HourlyBarsPainter(
                  hours: hours,
                  labelStyle:
                      Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted) ??
                      const TextStyle(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HourlyBarsPainter extends CustomPainter {
  final List<OrdersByHour> hours;
  final TextStyle labelStyle;

  const _HourlyBarsPainter({required this.hours, required this.labelStyle});

  static String _hourLabel(int hour) {
    if (hour == 0) return '12a';
    if (hour < 12) return '${hour}a';
    if (hour == 12) return '12p';
    return '${hour - 12}p';
  }

  @override
  void paint(Canvas canvas, Size size) {
    const padBottom = 18.0;
    const padTop = 4.0;
    const barGap = 3.0;

    final plotH = size.height - padTop - padBottom;
    if (plotH <= 0 || size.width <= 0) return;

    final maxCount = hours.fold<int>(1, (a, h) => h.orderCount > a ? h.orderCount : a);
    final barW = (size.width / hours.length) - barGap;

    canvas.drawLine(
      Offset(0, size.height - padBottom),
      Offset(size.width, size.height - padBottom),
      Paint()
        ..color = AppTheme.border
        ..strokeWidth = 1,
    );

    for (var i = 0; i < hours.length; i++) {
      final h = hours[i];
      final barH = (h.orderCount / maxCount) * plotH;
      final x = i * (barW + barGap);
      final y = size.height - padBottom - barH;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, y, barW.clamp(1, double.infinity), barH),
        topLeft: const Radius.circular(2),
        topRight: const Radius.circular(2),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = h.orderCount == maxCount && maxCount > 0 ? AppTheme.draft : AppTheme.accent,
      );
    }

    for (final hour in const [0, 4, 8, 12, 16, 20]) {
      if (hour >= hours.length) continue;
      final x = hour * (barW + barGap) + barW / 2;
      final painter = TextPainter(
        text: TextSpan(text: _hourLabel(hour), style: labelStyle),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(x - painter.width / 2, size.height - padBottom + 4));
    }
  }

  @override
  bool shouldRepaint(covariant _HourlyBarsPainter oldDelegate) => oldDelegate.hours != hours;
}

/// A small percent ring plus the billed/unbilled figures beside it — the
/// phone equivalent of the web's FoodAnalytics.jsx `.ring-stat`, used for
/// "Billed vs. unbilled".
class ReportBilledRing extends StatelessWidget {
  final String title;
  final num billedValue;
  final num deliveredValue;
  final String Function(num value) formatValue;

  const ReportBilledRing({
    super.key,
    required this.title,
    required this.billedValue,
    required this.deliveredValue,
    required this.formatValue,
  });

  @override
  Widget build(BuildContext context) {
    if (deliveredValue <= 0 && billedValue <= 0) return const SizedBox.shrink();
    final unbilled = deliveredValue - billedValue > 0 ? deliveredValue - billedValue : 0;
    final pct = deliveredValue > 0 ? ((billedValue / deliveredValue) * 100).round() : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppTheme.s8),
        NeuCard(
          radius: AppTheme.rMedium,
          shadow: AppTheme.subtle,
          padding: const EdgeInsets.all(AppTheme.s16),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: 72,
                child: CustomPaint(
                  painter: _RingPainter(percent: pct),
                  child: Center(
                    child: Text(
                      '$pct%',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppTheme.s16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatValue(billedValue),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'billed of ${formatValue(deliveredValue)}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppTheme.muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (unbilled > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${formatValue(unbilled)} unbilled',
                        style: Theme.of(
                          context,
                        ).textTheme.labelSmall?.copyWith(color: AppTheme.checkout, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  final int percent;

  const _RingPainter({required this.percent});

  @override
  void paint(Canvas canvas, Size size) {
    final strokeWidth = size.shortestSide * 0.14;
    final rect = Rect.fromLTWH(
      strokeWidth / 2,
      strokeWidth / 2,
      size.width - strokeWidth,
      size.height - strokeWidth,
    );
    canvas.drawArc(
      rect,
      0,
      2 * 3.14159265,
      false,
      Paint()
        ..color = AppTheme.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
    final sweep = (percent.clamp(0, 100) / 100) * 2 * 3.14159265;
    if (sweep > 0) {
      canvas.drawArc(
        rect,
        -3.14159265 / 2,
        sweep,
        false,
        Paint()
          ..color = AppTheme.accent
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = strokeWidth,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) => oldDelegate.percent != percent;
}

/// The booking-status pill — green for anything live, grey for cancelled,
/// matching the web's `badge--on` / `badge--off`.
class StatusBadge extends StatelessWidget {
  final String status;
  final String label;

  const StatusBadge({super.key, required this.status, required this.label});

  @override
  Widget build(BuildContext context) {
    final off = status == 'CANCELLED';
    final color = off ? AppTheme.muted : AppTheme.vacant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
