import 'package:flutter/material.dart';

import '../../widgets/desk_table.dart' show DeskText;
import '../../widgets/neu.dart';
import '../theme.dart';

// Small pieces every Accounts screen shares, built from the app's own tokens
// (AppTheme colours, NeuCard, the filter-chip look from Credit accounts) so the
// section reads as part of the app, not a separate module.

/// Money moving in, money going out, and money still waiting: one colour each
/// everywhere in Accounts.
const Color accIn = AppTheme.vacant;
const Color accOut = AppTheme.danger;
const Color accWait = Color(0xFFB7791F);

/// Quiet-but-readable text (captions, counts): about 5.3:1 on white. The paler
/// [AppTheme.muted] stays for placeholders and empty-cell dashes only.
const Color accMuted = Color(0xFF5E6C80);

/// Desktop table column titles: small, semibold caps in the body colour, so they
/// label the columns without out-shouting the data.
const TextStyle accTableHeader = TextStyle(
  color: AppTheme.text,
  fontSize: 11,
  fontWeight: FontWeight.w700,
  letterSpacing: 0.4,
);

// Table cells. Names and numbers you scan are semibold; the words around them
// are regular in the body colour; amounts are semibold with lined-up digits.
Widget accPrimary(String v, {Color? color}) => DeskText(v, size: 13, weight: FontWeight.w600, color: color, wrap: true);
Widget accSecondary(String v) => DeskText(v, size: 13, weight: FontWeight.w400, color: AppTheme.text, wrap: true);
// A figure is never cut or split: it shrinks a little if its column is narrow.
Widget accAmount(String v, {Color? color, bool strong = false, double size = 13}) => FittedBox(
      fit: BoxFit.scaleDown,
      child: DeskText(v, size: size, weight: strong ? FontWeight.w700 : FontWeight.w600, color: color, numeric: true),
    );

enum AccTone { good, warn, bad, info, neutral }

/// A small rounded status badge (Paid, Part paid, Manual, Cancelled…).
class AccPill extends StatelessWidget {
  final String text;
  final AccTone tone;

  const AccPill(this.text, {super.key, this.tone = AccTone.neutral});

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      AccTone.good => (const Color(0xFFE3F4E8), const Color(0xFF1E7E34)),
      AccTone.warn => (const Color(0xFFFFF3D1), AppTheme.accentInk),
      AccTone.bad => (const Color(0xFFFDECEA), const Color(0xFFA8281C)),
      AccTone.info => (AppTheme.sidebarBrandWash, AppTheme.accent),
      AccTone.neutral => (AppTheme.paper, accMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(text, maxLines: 1, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// A filter chip: navy when chosen, white with a hairline otherwise, with an
/// optional count badge. Same look as the chips on Credit accounts.
class AccChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final IconData? icon;

  const AccChip({super.key, required this.label, required this.selected, required this.onTap, this.count, this.icon});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppTheme.muted;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.short,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? AppTheme.navbar : AppTheme.card,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? AppTheme.navbar : AppTheme.border2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
              Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg)),
              if (count != null) ...[
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected ? Colors.white24 : AppTheme.paper,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('$count', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Row of [AccChip]s that wraps instead of scrolling.
class AccChipRow extends StatelessWidget {
  final List<Widget> children;

  const AccChipRow(this.children, {super.key});

  @override
  Widget build(BuildContext context) => Wrap(spacing: AppTheme.s8, runSpacing: AppTheme.s8, children: children);
}

/// The search box every list toolbar in the app uses: round accent icon, no
/// border chrome of its own, clear button once something is typed.
class AccSearch extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final bool hasText;

  const AccSearch({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSubmitted,
    required this.onClear,
    required this.hasText,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s4),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: AppTheme.searchRadius(context),
        border: AppTheme.searchBorder(context),
        boxShadow: AppTheme.subtle,
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppTheme.accent.withValues(alpha: 0.10), shape: BoxShape.circle),
            child: const Icon(Icons.search_rounded, size: 15, color: AppTheme.accent),
          ),
          const SizedBox(width: AppTheme.s8),
          Expanded(
            child: TextField(
              controller: controller,
              textInputAction: TextInputAction.search,
              onSubmitted: onSubmitted,
              style: const TextStyle(color: AppTheme.heading, fontSize: 14),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: const TextStyle(color: AppTheme.muted, fontSize: 14),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (hasText)
            GestureDetector(
              onTap: onClear,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 26,
                height: 26,
                margin: const EdgeInsets.only(right: 2),
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: AppTheme.bg, shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded, size: 15, color: AppTheme.muted),
              ),
            ),
        ],
      ),
    );
  }
}

/// One headline figure: a tinted icon tile, a small label and the value. It
/// fills the width it is given; lay several out with [AccStatGrid].
class AccStat extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  const AccStat({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color = AppTheme.accent,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s12),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.text, fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 1),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: const TextStyle(color: AppTheme.heading, fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2),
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

/// Lays [children] (usually [AccStat]s) out as an even grid: two across on a
/// phone, three on a tablet, up to [maxCols] on a desktop. A lone tile on the
/// last row of a two-column grid takes the whole row; on a wide window a tile
/// never grows past [maxItemWidth].
class AccGrid extends StatelessWidget {
  final List<Widget> children;
  final int maxCols;
  final double maxItemWidth;
  final double gap;

  const AccGrid({super.key, required this.children, this.maxCols = 5, this.maxItemWidth = 340, this.gap = AppTheme.s12});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth.isFinite ? c.maxWidth : 600.0;
        final n = children.length;
        if (n == 0) return const SizedBox.shrink();
        var cols = w < 560 ? 2 : (w < 900 ? 3 : maxCols);
        if (cols > n) cols = n;
        var item = (w - gap * (cols - 1)) / cols;
        if (item > maxItemWidth) item = maxItemWidth;
        final lastAlone = cols == 2 && n.isOdd && w < 560;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < n; i++) SizedBox(width: lastAlone && i == n - 1 ? w : item, child: children[i]),
          ],
        );
      },
    );
  }
}

/// A filter-chip row: one scrolling line on a phone (so it never eats the
/// screen), wrapping on a wider window.
class AccChipScroller extends StatelessWidget {
  final List<Widget> children;

  const AccChipScroller(this.children, {super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppTheme.isPhone(context)) {
      return Wrap(spacing: AppTheme.s8, runSpacing: AppTheme.s8, children: children);
    }
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: children.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppTheme.s8),
        itemBuilder: (_, i) => Center(child: children[i]),
      ),
    );
  }
}

/// The quick date ranges every Accounts list offers, the web's RANGE_PRESETS.
const accRangePresets = ['Today', 'Yesterday', 'Last 7 days', 'This month', 'Last month'];

/// The dates of one of [accRangePresets]; anything else reads as this month.
(DateTime, DateTime) accPresetRange(String preset) {
  final now = DateTime.now();
  DateTime day(int back) => DateTime(now.year, now.month, now.day - back);
  return switch (preset) {
    'Today' => (day(0), day(0)),
    'Yesterday' => (day(1), day(1)),
    'Last 7 days' => (day(6), day(0)),
    'Last month' => (DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0)),
    _ => (DateTime(now.year, now.month, 1), DateTime(now.year, now.month + 1, 0)),
  };
}

/// The quick range those two dates are, or 'Custom'.
String accPresetOf(DateTime from, DateTime to) => accRangePresets.firstWhere((p) => accPresetRange(p) == (from, to), orElse: () => 'Custom');

/// The date control of a toolbar: what is chosen, and the dates it covers.
class AccDatePill extends StatelessWidget {
  final String label;
  final String dates;
  final VoidCallback? onTap;

  /// With [options] the pill drops down its own list instead of calling [onTap].
  final List<String> options;
  final ValueChanged<String>? onSelected;

  const AccDatePill({super.key, required this.label, required this.dates, this.onTap, this.options = const [], this.onSelected});

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return _pill(context, onTap);
    return LayoutBuilder(
      builder: (context, box) {
        // As wide as a full-width (phone) pill, never narrower than the list needs.
        final width = box.minWidth > 260 ? box.minWidth : 260.0;
        return MenuAnchor(
          alignmentOffset: const Offset(0, 6),
          style: MenuStyle(
            backgroundColor: const WidgetStatePropertyAll(AppTheme.card),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            elevation: const WidgetStatePropertyAll(8),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AppTheme.border)),
            ),
          ),
          menuChildren: [
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: Text('Show entries for', style: TextStyle(color: AppTheme.heading, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            for (final o in options) ...[
              if (o == 'Custom') const Divider(height: 9, color: AppTheme.border),
              _option(o, width - 16),
            ],
          ],
          builder: (context, menu, _) => _pill(context, () => menu.isOpen ? menu.close() : menu.open(), open: menu.isOpen),
        );
      },
    );
  }

  Widget _option(String o, double width) {
    final on = o == label;
    return MenuItemButton(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(width, 44)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
      ),
      leadingIcon: Icon(o == 'Custom' ? Icons.date_range_rounded : Icons.event_rounded, size: 18, color: on ? AppTheme.accent : AppTheme.muted),
      trailingIcon: on ? const Icon(Icons.check_rounded, size: 20, color: AppTheme.accent) : null,
      onPressed: () => onSelected?.call(o),
      child: Text(o, style: TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
    );
  }

  Widget _pill(BuildContext context, VoidCallback? onTap, {bool open = false}) {
    return Semantics(
      button: true,
      label: 'Date range, $label, $dates',
      child: InkWell(
        borderRadius: AppTheme.searchRadius(context),
        onTap: onTap,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          decoration: BoxDecoration(
            color: AppTheme.card,
            borderRadius: AppTheme.searchRadius(context),
            border: AppTheme.searchBorder(context),
            boxShadow: AppTheme.subtle,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.accent),
              const SizedBox(width: AppTheme.s8),
              Text(label, style: const TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(width: AppTheme.s8),
              Flexible(
                child: Text(dates, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.text, fontSize: 13)),
              ),
              const SizedBox(width: 4),
              Icon(open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 18, color: AppTheme.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round initials badge, for people (employees).
class AccAvatar extends StatelessWidget {
  final String name;
  final double size;

  const AccAvatar(this.name, {super.key, this.size = 38});

  String get _initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
  }

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: Color(0xFFFFF3D1), shape: BoxShape.circle),
    child: Text(_initials, style: TextStyle(color: AppTheme.accentInk, fontWeight: FontWeight.w700, fontSize: size * 0.34)),
  );
}

/// A square tinted icon tile that leads a list row.
class AccIconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const AccIconTile(this.icon, {super.key, this.color = AppTheme.accent, this.size = 40});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
    child: Icon(icon, size: size * 0.5, color: color),
  );
}

/// A one-line problem banner, the same as the app's forms use.
class AccBanner extends StatelessWidget {
  final String message;

  const AccBanner(this.message, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(AppTheme.s12),
    decoration: BoxDecoration(
      color: AppTheme.danger.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppTheme.rSmall),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, color: AppTheme.danger, size: 18),
        const SizedBox(width: AppTheme.s8),
        Expanded(child: Text(message, style: const TextStyle(color: AppTheme.danger, fontSize: 13))),
      ],
    ),
  );
}

/// Page heading used by the Accounts screens: bold title, muted one-liner.
class AccHeading extends StatelessWidget {
  final String title;
  final String? subtitle;

  const AccHeading(this.title, {super.key, this.subtitle});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: const TextStyle(color: AppTheme.heading, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
      if (subtitle != null) ...[
        const SizedBox(height: 2),
        Text(subtitle!, style: const TextStyle(color: AppTheme.text, fontSize: 14)),
      ],
    ],
  );
}

/// The money figure style: bold, tabular, so columns of amounts line up.
const TextStyle accAmountStyle = TextStyle(
  color: AppTheme.heading,
  fontSize: 14,
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Cards one per row on a phone, two across on a wide window.
class AccTwoUp extends StatelessWidget {
  final List<Widget> children;

  const AccTwoUp(this.children, {super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth.isFinite ? c.maxWidth : 600.0;
        final two = w >= 820;
        final item = two ? (w - AppTheme.s12) / 2 : w;
        return Wrap(
          spacing: AppTheme.s12,
          children: [for (final ch in children) SizedBox(width: item, child: ch)],
        );
      },
    );
  }
}
