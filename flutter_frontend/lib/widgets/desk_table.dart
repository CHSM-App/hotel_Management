import 'package:flutter/material.dart';

import '../screens/theme.dart';
import 'h_scroll_table.dart';
import 'neu.dart';

/// One column of a [DeskTable]: header text and its base width (columns grow
/// together to fill a wide window, see [TableSheet]).
class DeskColumn {
  final String label;
  final double width;
  final TextAlign align;

  /// A low-priority column is dropped on a tablet or laptop (see
  /// [AppTheme.showLowPriorityColumns]).
  final bool lowPriority;
  const DeskColumn(
    this.label,
    this.width, {
    this.align = TextAlign.left,
    this.lowPriority = false,
  });
}

/// One row: a cell per column (in order), an optional trailing actions cell,
/// and what a click on the row does.
class DeskRow {
  final List<Widget> cells;
  final Widget? actions;
  final VoidCallback? onTap;

  /// Fill for a row that should stand out (a group heading, a totals line)
  /// instead of the usual striping.
  final Color? color;
  const DeskRow({required this.cells, this.actions, this.onTap, this.color});
}

/// The desktop list: header on top, striped rows with hover, actions on the
/// right. Same look as the Expenses table, packaged so a screen only supplies
/// columns and cells. Give it a bounded height (e.g. as the last child of
/// [TablePageBody]) and only the rows scroll. For a page where the filters
/// scroll away and the table takes the whole screen, use [DeskTablePage].
class DeskTable extends StatelessWidget {
  final List<DeskColumn> columns;
  final List<DeskRow> rows;

  /// Width reserved for the trailing actions cell; 0 hides it.
  final double actionsWidth;

  /// Lays every row out at full height so the surrounding page does the
  /// scrolling (the whole list, no inner scroll area). The header then scrolls
  /// away with the page instead of staying pinned.
  final bool shrink;

  /// A row kept in view under the scrolling rows, e.g. the grand total.
  final DeskRow? footer;

  /// The column-title text style; the shared default when null.
  final TextStyle? headerStyle;

  /// See [TableSheet.minScale]; 1 keeps the base widths and scrolls sideways.
  final double minScale;

  const DeskTable({
    super.key,
    required this.columns,
    required this.rows,
    this.actionsWidth = 0,
    this.shrink = false,
    this.footer,
    this.headerStyle,
    this.minScale = 1,
  });

  static const _cellPad = EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 10);

  /// Height of the column-title row.
  static const double headerHeight = 38;

  // Indices of the columns this tier shows; rows' cells are picked by index.
  List<int> _shown(BuildContext context) {
    final showAll = AppTheme.showLowPriorityColumns(context);
    return [
      for (var i = 0; i < columns.length; i++)
        if (showAll || !columns[i].lowPriority) i,
    ];
  }

  /// The sheet width the shown columns add up to.
  double widthFor(BuildContext context) =>
      _shown(context).fold<double>(0, (s, i) => s + columns[i].width) + actionsWidth + AppTheme.s8;

  /// The column-title row.
  Widget headerRow(BuildContext context) {
    final cols = [for (final i in _shown(context)) columns[i]];
    return Container(
      height: headerHeight,
      decoration: const BoxDecoration(
        color: AppTheme.sidebarBrandWash,
        border: Border(bottom: BorderSide(color: AppTheme.sidebarBrandWashEdge, width: 0.8)),
      ),
      child: Row(
        children: [
          const SizedBox(width: AppTheme.s8),
          for (final c in cols)
            TableCol(
              width: c.width,
              child: Padding(
                // Less vertical padding than a body cell, so a long title fits on two lines.
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 4),
                child: Text(
                  c.label.toUpperCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: c.align,
                  style: headerStyle ??
                      const TextStyle(
                        color: AppTheme.text,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                ),
              ),
            ),
          if (actionsWidth > 0) TableCol(width: actionsWidth),
        ],
      ),
    );
  }

  /// Every body row, striped.
  List<Widget> bodyRows(BuildContext context) {
    final shown = _shown(context);
    return [for (var i = 0; i < rows.length; i++) _row(rows[i], shown, shaded: i.isOdd)];
  }

  /// The pinned footer row, if there is one.
  Widget? footerRow(BuildContext context) =>
      footer == null ? null : _row(footer!, _shown(context), shaded: false);

  @override
  Widget build(BuildContext context) {
    return NeuCard(
      padding: EdgeInsets.zero,
      radius: AppTheme.rMedium,
      shadow: AppTheme.subtle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        child: HScrollTable(
          rowsScrollbar: !shrink,
          child: TableSheet(
            width: widthFor(context),
            minScale: minScale,
            child: _layout(header: headerRow(context), rows: bodyRows(context), footer: footerRow(context)),
          ),
        ),
      ),
    );
  }

  Widget _layout({required Widget header, required List<Widget> rows, Widget? footer}) {
    if (!shrink) return StickyHeaderTable(header: header, rows: rows, footer: footer);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, ...rows, if (footer != null) footer]);
  }

  Widget _row(DeskRow r, List<int> shown, {required bool shaded}) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.border, width: 0.8)),
      ),
      child: Material(
        color: r.color ?? (shaded ? AppTheme.border.withValues(alpha: 0.25) : AppTheme.card),
        child: InkWell(
          onTap: r.onTap,
          hoverColor: AppTheme.accent.withValues(alpha: 0.06),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(width: AppTheme.s8),
              for (final i in shown)
                TableCol(
                  width: columns[i].width,
                  child: Padding(
                    padding: _cellPad,
                    child: Align(
                      alignment: switch (columns[i].align) {
                        TextAlign.right || TextAlign.end => Alignment.centerRight,
                        TextAlign.center => Alignment.center,
                        _ => Alignment.centerLeft,
                      },
                      child: r.cells[i],
                    ),
                  ),
                ),
              if (actionsWidth > 0)
                TableCol(
                  width: actionsWidth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s8, vertical: 6),
                    child: Align(alignment: Alignment.centerRight, child: r.actions),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A whole desktop page around a table: [top] (filters, totals…) scrolls away
/// with the rows, so the table gets the entire screen. The column titles stick
/// to the top once [top] has gone, and the footer row follows the last row, held at the bottom once the rows
/// overflow.
/// Only the table scrolls sideways when the window is narrower than it; [top]
/// stays put at the window's width. Give it a bounded height.
class DeskTablePage extends StatelessWidget {
  final List<Widget> top;
  final DeskTable table;
  final EdgeInsetsGeometry padding;

  const DeskTablePage({
    super.key,
    required this.top,
    required this.table,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final footer = table.footerRow(context);
    return Padding(
      padding: padding,
      child: HScrollTable(
        child: TableSheet(
          width: table.widthFor(context),
          minScale: table.minScale,
          child: Column(
            children: [
              // Only as tall as its rows, so the footer follows a short list
              // and is pushed to the bottom by one that overflows.
              Flexible(
                child: CustomScrollView(
                  shrinkWrap: true,
                  slivers: [
                    SliverToBoxAdapter(
                      child: TablePinned(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top)),
                    ),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _PinnedRow(table.headerRow(context), DeskTable.headerHeight),
                    ),
                    SliverList(delegate: SliverChildListDelegate(table.bodyRows(context))),
                  ],
                ),
              ),
              if (footer != null) footer,
            ],
          ),
        ),
      ),
    );
  }
}

class _PinnedRow extends SliverPersistentHeaderDelegate {
  final Widget child;
  final double height;

  _PinnedRow(this.child, this.height);

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => SizedBox(height: height, child: child);

  @override
  bool shouldRebuild(covariant _PinnedRow old) => true;
}

/// A single-line text cell in the table's standard style. [weight] and [size]
/// override the defaults (w500 / w700 when [bold], 12.5px); [numeric] lines
/// digits up in columns.
class DeskText extends StatelessWidget {
  final String text;
  final bool bold;
  final Color? color;
  final FontWeight? weight;
  final double? size;
  final bool numeric;

  /// Show the whole text on as many lines as it needs instead of cutting it off.
  final bool wrap;
  const DeskText(this.text, {super.key, this.bold = false, this.color, this.weight, this.size, this.numeric = false, this.wrap = false});

  @override
  Widget build(BuildContext context) => Text(
    text.isEmpty ? '—' : text,
    maxLines: wrap ? null : 1,
    overflow: wrap ? null : TextOverflow.ellipsis,
    style: TextStyle(
      // An empty cell is always the quiet dash, whatever colour the column uses.
      color: text.isEmpty ? AppTheme.muted : (color ?? AppTheme.heading),
      fontSize: size ?? 12.5,
      fontWeight: weight ?? (bold ? FontWeight.w700 : FontWeight.w400),
      fontFeatures: numeric ? const [FontFeature.tabularFigures()] : null,
    ),
  );
}
