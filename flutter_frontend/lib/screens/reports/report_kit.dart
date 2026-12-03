// The building blocks of every Reports page: headline figures that link out,
// pie and bar cards, and the little motion that ties them together.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../widgets/adaptive_grid.dart';
import '../../widgets/format.dart';
import '../theme.dart';
import 'report_links.dart';

/// Slice colours in order. Navy first so the largest slice carries the brand.
const kChartColors = <Color>[
  AppTheme.accent,
  AppTheme.gold,
  Color(0xFF2FA0A0),
  AppTheme.checkout,
  Color(0xFF7A5FD1),
  AppTheme.stayed,
];

const _figures = [FontFeature.tabularFigures()];

BoxDecoration _cardDecoration({Color? border}) => BoxDecoration(
  color: AppTheme.card,
  borderRadius: BorderRadius.circular(AppTheme.rMedium),
  border: Border.all(color: border ?? AppTheme.border),
  boxShadow: AppTheme.subtle,
);

/// Fades and lifts its child in, each [index] a beat after the one before.
class Reveal extends StatelessWidget {
  final int index;
  final Widget child;

  const Reveal({super.key, this.index = 0, required this.child});

  @override
  Widget build(BuildContext context) {
    final int delay = 40 * (index < 8 ? index : 8);
    final total = 260 + delay;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.of(context, Duration(milliseconds: total)),
      curve: Interval(delay / total, 1, curve: AppMotion.enter),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: child),
      ),
      child: child,
    );
  }
}

/// A report page: one scrolling column whose blocks arrive one after another.
class InsightPage extends StatelessWidget {
  final List<Widget> children;

  const InsightPage({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final g = AppTheme.gutter(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(g, AppTheme.s16, g, AppTheme.s32),
      children: [
        for (var i = 0; i < children.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTheme.s16),
            child: Reveal(index: i, child: children[i]),
          ),
      ],
    );
  }
}

/// A card that lifts under the pointer and settles when pressed. Without
/// [onTap] it is a plain card.
class _Pressable extends StatefulWidget {
  final VoidCallback? onTap;
  final BoxDecoration decoration;
  final Widget child;

  const _Pressable({required this.onTap, required this.decoration, required this.child});

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final live = widget.onTap != null;
    return AnimatedScale(
      scale: _down ? 0.98 : 1,
      duration: AppMotion.of(context, AppMotion.short),
      child: AnimatedSlide(
        offset: Offset(0, live && _hover ? -0.02 : 0),
        duration: AppMotion.of(context),
        curve: AppMotion.enter,
        child: AnimatedContainer(
          duration: AppMotion.of(context),
          decoration: widget.decoration.copyWith(boxShadow: live && _hover ? AppTheme.raised : widget.decoration.boxShadow),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
              onTap: widget.onTap,
              onHover: (v) => setState(() => _hover = v),
              onHighlightChanged: (v) => setState(() => _down = v),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// One headline figure. [link] is the sidebar section holding its rows.
class Metric {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String? note;
  final String? link;

  /// This period and the one before, for the up/down chip.
  final num? current;
  final num? prior;

  /// Whether a rise is bad news (spending).
  final bool riseIsBad;

  /// Filled navy: the one figure the page is about.
  final bool hero;

  const Metric({
    required this.label,
    required this.value,
    required this.icon,
    this.color = AppTheme.accent,
    this.note,
    this.link,
    this.current,
    this.prior,
    this.riseIsBad = false,
    this.hero = false,
  });
}

class MetricTile extends StatelessWidget {
  final Metric m;

  const MetricTile(this.m, {super.key});

  Widget? _delta() {
    final c = m.current, p = m.prior;
    if (c == null || p == null || p == 0) return null;
    final pct = ((c - p) / p.abs() * 100).round();
    if (pct == 0) return null;
    final up = pct > 0;
    final color = m.hero ? Colors.white : (up != m.riseIsBad ? AppTheme.vacant : AppTheme.reserved);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(up ? Icons.north_east_rounded : Icons.south_east_rounded, size: 12, color: color),
        const SizedBox(width: 2),
        Text('${pct.abs()}%', style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = ReportLinks.to(context, m.link);
    final strong = m.hero ? Colors.white : AppTheme.heading;
    final soft = m.hero ? Colors.white70 : AppTheme.muted;
    final delta = _delta();
    return _Pressable(
      onTap: open,
      decoration: m.hero
          ? BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppTheme.accent, AppTheme.navbar],
              ),
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
              boxShadow: AppTheme.subtle,
            )
          : _cardDecoration(),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: m.hero ? Colors.white24 : m.color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(m.icon, size: 17, color: m.hero ? Colors.white : m.color),
                ),
                const Spacer(),
                if (delta != null) delta,
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            Text(m.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: soft, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                m.value,
                maxLines: 1,
                style: TextStyle(color: strong, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4, fontFeatures: _figures),
              ),
            ),
            if (m.note != null) ...[
              const SizedBox(height: 2),
              Text(m.note!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: soft, fontSize: 11.5, height: 1.3)),
            ],
            if (open != null) ...[
              const SizedBox(height: AppTheme.s8),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Open ${ReportLinks.name(m.link!)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: m.hero ? Colors.white : AppTheme.link, fontSize: 11.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(Icons.arrow_forward_rounded, size: 13, color: m.hero ? Colors.white : AppTheme.link),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Headline figures: two across on a phone, up to six on a wide window.
class MetricGrid extends StatelessWidget {
  final List<Metric> metrics;

  const MetricGrid(this.metrics, {super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        var cols = w < 560 ? 2 : (w < 900 ? 3 : (w < 1300 ? 4 : 6));
        if (cols > metrics.length) cols = math.max(2, metrics.length);
        const gap = AppTheme.s12;
        return Column(
          children: [
            for (var i = 0; i < metrics.length; i += cols) ...[
              if (i > 0) const SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < cols; c++) ...[
                      if (c > 0) const SizedBox(width: gap),
                      Expanded(child: i + c < metrics.length ? MetricTile(metrics[i + c]) : const SizedBox.shrink()),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A titled card around a chart, with its way out at the top right.
class ChartCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? link;
  final Widget child;

  const ChartCard({super.key, required this.title, this.subtitle, this.link, required this.child});

  @override
  Widget build(BuildContext context) {
    final open = ReportLinks.to(context, link);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppTheme.s16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 16, fontWeight: FontWeight.w700)),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle!, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
                      ),
                  ],
                ),
              ),
              if (open != null)
                IconButton(
                  tooltip: 'Open ${ReportLinks.title(link!)}',
                  onPressed: open,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18, color: AppTheme.link),
                ),
            ],
          ),
          const SizedBox(height: AppTheme.s12),
          child,
        ],
      ),
    );
  }
}

/// At most [limit] slices, largest first; the small ones become "Others".
List<(String, num)> topSlices(Iterable<(String, num)> entries, [int limit = 6]) {
  final sorted = [for (final e in entries) if (e.$2 > 0) e]..sort((a, b) => b.$2.compareTo(a.$2));
  if (sorted.length <= limit) return sorted;
  final rest = sorted.skip(limit - 1).fold<num>(0, (sum, e) => sum + e.$2);
  return [...sorted.take(limit - 1), ('Others', rest)];
}

/// A donut with its legend. Hovering or tapping a slice (or its legend row)
/// brings it forward and reads it out in the middle. Draws nothing when empty.
class PieCard extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String? link;
  final List<(String, num)> entries;
  final String Function(num value) format;

  const PieCard({super.key, required this.title, required this.entries, this.format = formatPrice, this.subtitle, this.link});

  @override
  State<PieCard> createState() => _PieCardState();
}

class _PieCardState extends State<PieCard> {
  int? _selected;

  void _select(int? i) {
    if (i != _selected) setState(() => _selected = i);
  }

  @override
  Widget build(BuildContext context) {
    final slices = topSlices(widget.entries);
    if (slices.isEmpty) return const SizedBox.shrink();
    final total = slices.fold<num>(0, (sum, e) => sum + e.$2);
    final sel = _selected != null && _selected! < slices.length ? _selected : null;
    String pct(num v) => '${(v / total * 100).round()}%';

    const size = 168.0;
    int? hit(Offset p) {
      final d = p - const Offset(size / 2, size / 2);
      if (d.distance > size / 2 || d.distance < size / 2 - 40) return null;
      var turn = (math.atan2(d.dy, d.dx) + math.pi / 2) / (2 * math.pi);
      if (turn < 0) turn += 1;
      var run = 0.0;
      for (var i = 0; i < slices.length; i++) {
        run += slices[i].$2 / total;
        if (turn <= run) return i;
      }
      return null;
    }

    final pie = MouseRegion(
      onHover: (e) => _select(hit(e.localPosition)),
      onExit: (_) => _select(null),
      child: GestureDetector(
        onTapDown: (d) => _select(hit(d.localPosition)),
        child: SizedBox(
          width: size,
          height: size,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: AppMotion.of(context, const Duration(milliseconds: 600)),
            curve: AppMotion.enter,
            builder: (context, t, child) => CustomPaint(
              painter: _PiePainter([for (final s in slices) s.$2 / total], sel, t),
              child: child,
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 34),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        widget.format(sel == null ? total : slices[sel].$2),
                        style: const TextStyle(color: AppTheme.heading, fontSize: 17, fontWeight: FontWeight.w700, fontFeatures: _figures),
                      ),
                    ),
                    Text(
                      sel == null ? 'Total' : '${slices[sel].$1} · ${pct(slices[sel].$2)}',
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppTheme.muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final legend = Column(
      children: [
        for (var i = 0; i < slices.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _select(sel == i ? null : i),
            onHover: (v) => _select(v ? i : null),
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.short),
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 7),
              decoration: BoxDecoration(color: sel == i ? AppTheme.bg : Colors.transparent, borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: kChartColors[i % kChartColors.length], borderRadius: BorderRadius.circular(3)),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: Text(slices[i].$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.text, fontSize: 13)),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Text(widget.format(slices[i].$2), style: const TextStyle(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w700, fontFeatures: _figures)),
                  SizedBox(
                    width: 42,
                    child: Text(pct(slices[i].$2), textAlign: TextAlign.right, style: const TextStyle(color: AppTheme.muted, fontSize: 12, fontFeatures: _figures)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    return ChartCard(
      title: widget.title,
      subtitle: widget.subtitle,
      link: widget.link,
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 440
            ? Row(children: [pie, const SizedBox(width: AppTheme.s16), Expanded(child: legend)])
            : Column(children: [Center(child: pie), const SizedBox(height: AppTheme.s12), legend]),
      ),
    );
  }
}

class _PiePainter extends CustomPainter {
  final List<double> shares;
  final int? selected;
  final double progress;

  const _PiePainter(this.shares, this.selected, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    var start = -math.pi / 2;
    final gap = shares.length > 1 ? 0.025 : 0.0;
    for (var i = 0; i < shares.length; i++) {
      final sweep = shares[i] * 2 * math.pi * progress;
      final width = i == selected ? 28.0 : 22.0;
      final rect = (Offset.zero & size).deflate(14);
      canvas.drawArc(
        rect,
        start + gap / 2,
        math.max(sweep - gap, 0.005),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = kChartColors[i % kChartColors.length].withValues(alpha: selected == null || selected == i ? 1 : 0.35),
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_PiePainter old) => old.progress != progress || old.selected != selected || old.shares.toString() != shares.toString();
}

/// Ranked horizontal bars that grow in. Draws nothing when empty.
class BarsCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? link;
  final List<(String, num)> rows;
  final String Function(num value) format;
  final Color color;

  /// What a full bar means; the largest row when null.
  final num? max;

  const BarsCard({
    super.key,
    required this.title,
    required this.rows,
    this.format = formatPrice,
    this.color = AppTheme.accent,
    this.max,
    this.subtitle,
    this.link,
  });

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final top = max ?? rows.fold<num>(0, (m, r) => r.$2.abs() > m ? r.$2.abs() : m);
    return ChartCard(
      title: title,
      subtitle: subtitle,
      link: link,
      child: Column(
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(r.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.text, fontSize: 13))),
                      const SizedBox(width: AppTheme.s8),
                      Text(format(r.$2), style: const TextStyle(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w700, fontFeatures: _figures)),
                    ],
                  ),
                  const SizedBox(height: 5),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: top == 0 ? 0 : (r.$2.abs() / top).clamp(0, 1).toDouble()),
                    duration: AppMotion.of(context, const Duration(milliseconds: 500)),
                    curve: AppMotion.enter,
                    builder: (context, v, _) => ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(value: v, minHeight: 7, backgroundColor: AppTheme.bg, color: r.$2 < 0 ? AppTheme.reserved : color),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Money in against money out, period by period.
class ColumnsCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? link;
  final String firstName;
  final String secondName;
  final List<(String label, num first, num second)> columns;

  const ColumnsCard({
    super.key,
    required this.title,
    required this.columns,
    required this.firstName,
    required this.secondName,
    this.subtitle,
    this.link,
  });

  @override
  Widget build(BuildContext context) {
    if (columns.isEmpty) return const SizedBox.shrink();
    final top = columns.fold<num>(1, (m, c) => math.max(m, math.max(c.$2, c.$3)));
    const height = 150.0;
    Widget bar(num v, Color color, String tip) => Tooltip(
      message: tip,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: (math.max(v, 0) / top) * height),
        duration: AppMotion.of(context, const Duration(milliseconds: 500)),
        curve: AppMotion.enter,
        builder: (context, h, _) => Container(
          width: 12,
          height: math.max(h, 2),
          decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
        ),
      ),
    );
    Widget key(String name, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(name, style: const TextStyle(color: AppTheme.text, fontSize: 12)),
      ],
    );
    return ChartCard(
      title: title,
      subtitle: subtitle,
      link: link,
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              // Newest period in view when they do not all fit.
              reverse: true,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: box.maxWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final c in columns)
                      SizedBox(
                        width: 64,
                        child: Column(
                          children: [
                            SizedBox(
                              height: height,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  bar(c.$2, AppTheme.accent, '$firstName ${formatPrice(c.$2)}'),
                                  const SizedBox(width: 3),
                                  bar(c.$3, AppTheme.checkout, '$secondName ${formatPrice(c.$3)}'),
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(c.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.muted, fontSize: 11)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppTheme.s12),
          Wrap(spacing: AppTheme.s16, children: [key(firstName, AppTheme.accent), key(secondName, AppTheme.checkout)]),
        ],
      ),
    );
  }
}

/// Cards side by side when there is room, one under another when not. Empty
/// placeholders are dropped so they leave no gap.
class ChartGrid extends StatelessWidget {
  final List<Widget> children;

  const ChartGrid(this.children, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // One or two cards share the whole width rather than leaving a column empty.
    builder: (context, box) => AdaptiveGrid(
      minTileWidth: children.length == 1 ? box.maxWidth : math.max(420, children.length == 2 ? box.maxWidth / 3 : 0),
      spacing: AppTheme.s16,
      children: children,
    ),
  );
}

/// A wide chart with a narrow one beside it on a desktop window.
class SplitRow extends StatelessWidget {
  final Widget main;
  final Widget side;

  const SplitRow({super.key, required this.main, required this.side});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth >= 900
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Expanded(flex: 3, child: main), const SizedBox(width: AppTheme.s16), Expanded(flex: 2, child: side)],
          )
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [main, const SizedBox(height: AppTheme.s16), side]),
  );
}

/// "Where are the rows?": the pages behind this report, as buttons.
class RegisterLinks extends StatelessWidget {
  final List<String> keys;

  const RegisterLinks(this.keys, {super.key});

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final key in keys)
        if (ReportLinks.to(context, key) case final VoidCallback open)
          OutlinedButton.icon(
            onPressed: open,
            icon: const Icon(Icons.arrow_forward_rounded, size: 16),
            label: Text(ReportLinks.title(key)),
            style: OutlinedButton.styleFrom(foregroundColor: AppTheme.link, minimumSize: const Size(0, 44)),
          ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (buttons.isNotEmpty) ...[
          const Text('See every row', style: TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: AppTheme.s8),
          Wrap(spacing: AppTheme.s8, runSpacing: AppTheme.s8, children: buttons),
          const SizedBox(height: AppTheme.s8),
        ],
        const Text('The PDF and Excel downloads also list every row.', style: TextStyle(color: AppTheme.muted, fontSize: 12)),
      ],
    );
  }
}
