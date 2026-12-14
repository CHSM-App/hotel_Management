import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../screens/theme.dart';

/// A horizontally scrolling sheet whose scrollbar is always visible —
/// mirrors the web's `overflow-x: auto` tables, where the bar under the grid
/// tells the reader more columns sit off to the right.
///
/// With [rowsScrollbar], a [StickyHeaderTable] inside it also gets an
/// always-visible vertical bar for its rows, drawn at the right edge of the
/// visible sheet — the web's own `overflow-y: auto` bar — rather than at the
/// far end of a table that may run off screen to the right.
class HScrollTable extends StatefulWidget {
  final Widget child;
  final bool rowsScrollbar;

  const HScrollTable({
    super.key,
    required this.child,
    this.rowsScrollbar = false,
  });

  /// The controller a [StickyHeaderTable]'s rows should scroll with, when
  /// the [HScrollTable] around it draws their vertical bar.
  static ScrollController? rowsControllerOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_RowsScroll>()
      ?.controller;

  @override
  State<HScrollTable> createState() => _HScrollTableState();
}

class _HScrollTableState extends State<HScrollTable> {
  final _controller = ScrollController();
  final _rowsController = ScrollController();
  // Measured off the sheet's header row, so the rows' bar starts under it
  // instead of running over the column titles.
  final _headerHeight = ValueNotifier<double>(0);

  @override
  void dispose() {
    _controller.dispose();
    _rowsController.dispose();
    _headerHeight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => _TableViewport(
        width: constraints.hasBoundedWidth ? constraints.maxWidth : 0,
        child: _themed(context),
      ),
    );
  }

  Widget _themed(BuildContext context) {
    return ScrollbarTheme(
      data: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(
          AppTheme.muted.withValues(alpha: 0.45),
        ),
        trackColor: WidgetStateProperty.all(
          AppTheme.muted.withValues(alpha: 0.08),
        ),
        trackBorderColor: WidgetStateProperty.all(Colors.transparent),
        radius: const Radius.circular(AppTheme.rMedium),
        thickness: WidgetStateProperty.all(6),
      ),
      child: widget.rowsScrollbar
          ? _RowsScroll(
              controller: _rowsController,
              headerHeight: _headerHeight,
              child: ValueListenableBuilder<double>(
                valueListenable: _headerHeight,
                builder: (context, headerHeight, child) {
                  final media = MediaQuery.of(context);
                  // A Scrollbar insets its track by the ambient padding: top
                  // keeps it below the header, bottom clear of the
                  // horizontal bar. The sheet itself gets the real padding
                  // back.
                  return MediaQuery(
                    data: media.copyWith(
                      padding: EdgeInsets.only(top: headerHeight, bottom: 16),
                    ),
                    child: Scrollbar(
                      controller: _rowsController,
                      thumbVisibility: true,
                      trackVisibility: true,
                      // The rows sit one level down, inside the horizontal
                      // scroller, so their notifications aren't at depth 0.
                      notificationPredicate: (n) =>
                          n.metrics.axis == Axis.vertical,
                      // Its own lane on the right, like the web's
                      // `overflow-y` bar, so it never sits on cell text.
                      child: MediaQuery(
                        data: media,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 16),
                          child: child,
                        ),
                      ),
                    ),
                  );
                },
                child: _horizontal(),
              ),
            )
          : _horizontal(),
    );
  }

  Widget _horizontal() => Scrollbar(
    controller: _controller,
    thumbVisibility: true,
    trackVisibility: true,
    child: SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      // Room under the last row so the bar never covers it.
      padding: const EdgeInsets.only(bottom: 16),
      child: widget.child,
    ),
  );
}

/// How wide the sheet's window onto the table is — what [TableSheet] stretches
/// its columns to fill.
class _TableViewport extends InheritedWidget {
  final double width;
  const _TableViewport({required this.width, required super.child});

  @override
  bool updateShouldNotify(_TableViewport old) => old.width != width;
}

class _TableScale extends InheritedWidget {
  final double scale;
  const _TableScale({required this.scale, required super.child});

  @override
  bool updateShouldNotify(_TableScale old) => old.scale != scale;
}

/// Keeps [child] still, and no wider than the window, while the sheet around it
/// scrolls sideways: the filters and totals above a table in an [HScrollTable].
class TablePinned extends StatelessWidget {
  final Widget child;

  const TablePinned({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final viewport = context.dependOnInheritedWidgetOfExactType<_TableViewport>()?.width ?? 0;
    final position = Scrollable.maybeOf(context, axis: Axis.horizontal)?.position;
    if (position == null || viewport <= 0) return child;
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: Alignment.centerLeft,
        child: AnimatedBuilder(
          animation: position,
          builder: (context, child) => Transform.translate(offset: Offset(position.hasPixels ? position.pixels : 0, 0), child: child),
          child: SizedBox(width: box.maxWidth < viewport ? box.maxWidth : viewport, child: child),
        ),
      ),
    );
  }
}

/// The table's own sheet, in place of `SizedBox(width: <sum of columns>)`.
///
/// Columns are laid out at fixed widths (a phone scrolls them sideways). On a
/// wide desktop window that left the right half of the screen empty, so here
/// every column grows by the same factor until the sheet fills the window —
/// never past [maxScale], and never below its own width, so a phone sees
/// exactly what it saw before.
class TableSheet extends StatelessWidget {
  final double width;
  final Widget child;

  /// How far a table may stretch to fill the window. A wide window gets
  /// margins rather than a single enormous row.
  static double maxScaleFor(BuildContext context) =>
      AppTheme.tier(context) == Tier.wide ? 2.2 : 3;

  /// Below 1, columns may also shrink this far to fit a window that is a
  /// little too narrow, instead of scrolling sideways. Such a sheet's [width]
  /// includes the rows' unscaled [AppTheme.s8] left inset.
  final double minScale;

  const TableSheet({super.key, required this.width, required this.child, this.minScale = 1});

  @override
  Widget build(BuildContext context) {
    final viewport =
        context.dependOnInheritedWidgetOfExactType<_TableViewport>()?.width ?? 0;
    // Room for the rows' scrollbar lane.
    final available = viewport - 14;
    var scale = available > width
        ? (available / width).clamp(1.0, maxScaleFor(context))
        : 1.0;
    var sheet = width * scale;
    if (minScale < 1 && viewport > 0 && available < width) {
      const inset = AppTheme.s8;
      scale = ((available - inset) / (width - inset)).clamp(minScale, 1.0);
      sheet = inset + (width - inset) * scale;
    }
    return _TableScale(
      scale: scale,
      child: SizedBox(width: sheet, child: child),
    );
  }
}

/// One column's cell, in place of `SizedBox(width: column.width)`: the same
/// width times whatever the enclosing [TableSheet] stretched the table by.
class TableCol extends StatelessWidget {
  final double width;
  final Widget? child;

  const TableCol({super.key, required this.width, this.child});

  /// For widths computed by hand rather than through [TableCol].
  static double scaleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TableScale>()?.scale ?? 1;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: width * scaleOf(context), child: child);
}

class _RowsScroll extends InheritedWidget {
  final ScrollController controller;
  final ValueNotifier<double> headerHeight;

  const _RowsScroll({
    required this.controller,
    required this.headerHeight,
    required super.child,
  });

  @override
  bool updateShouldNotify(_RowsScroll old) =>
      old.controller != controller || old.headerHeight != headerHeight;
}

class _Collapsing extends InheritedWidget {
  const _Collapsing({required super.child});

  @override
  bool updateShouldNotify(_Collapsing old) => false;
}

/// Reports its child's laid-out height into [height] after each layout.
class _ReportHeight extends SingleChildRenderObjectWidget {
  final ValueNotifier<double> height;

  const _ReportHeight({required this.height, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportHeight(height);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReportHeight renderObject,
  ) => renderObject.height = height;
}

class _RenderReportHeight extends RenderProxyBox {
  ValueNotifier<double> height;

  _RenderReportHeight(this.height);

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if (h == height.value) return;
    // Not during layout: the notifier rebuilds the Scrollbar above.
    WidgetsBinding.instance.addPostFrameCallback((_) => height.value = h);
  }
}

/// A sheet's column header with its rows scrolling underneath it, so the
/// header never leaves view. Given a bounded height — a screen that hands
/// the table the rest of the page instead of scrolling the page itself — it
/// shrinks to its rows and scrolls only once they outgrow that space. Inside
/// a page that scrolls, it falls back to capping the rows at 60% of the
/// screen.
class StickyHeaderTable extends StatelessWidget {
  final Widget header;
  final List<Widget> rows;

  /// A row pinned under the scrolling rows (a totals line), so it stays in
  /// view like the header does.
  final Widget? footer;

  const StickyHeaderTable({
    super.key,
    required this.header,
    required this.rows,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        final rowsController = HScrollTable.rowsControllerOf(context);
        // Desktop adds a scrollbar of its own to every list; switch it off
        // when the HScrollTable already draws one, or two show side by side.
        final body = ScrollConfiguration(
          behavior: ScrollConfiguration.of(
            context,
          ).copyWith(scrollbars: rowsController == null),
          child: ListView(
            controller: rowsController,
            // In a collapsing page the rows drive the page's own scroll.
            primary:
                context.dependOnInheritedWidgetOfExactType<_Collapsing>() != null,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: rows,
          ),
        );
        final headerHeight = context
            .dependOnInheritedWidgetOfExactType<_RowsScroll>()
            ?.headerHeight;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (headerHeight != null)
              _ReportHeight(height: headerHeight, child: header)
            else
              header,
            if (bounded)
              Flexible(child: body)
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.6,
                ),
                child: body,
              ),
            if (footer != null) footer!,
          ],
        );
      },
    );
  }
}

/// A list page's body. In card view it scrolls as one page, as before. In
/// table view ([table]) the page itself stops scrolling: everything above
/// the last child — search, filters, summary — stays put, and the last
/// child (the table, or the notice standing in for it) takes the rest of
/// the screen, so only the table's own rows scroll, under a header that
/// never leaves view.
///
/// The fixed part is capped at half the height and scrolls on its own past
/// that, so a short phone screen can't push the table off the bottom.
class TablePageBody extends StatelessWidget {
  final bool table;
  final EdgeInsetsGeometry? padding;
  final List<Widget> children;

  /// Laid out at full height with no scrolling of its own, for a parent page
  /// that stacks it with another section (Orders & Billing's "All").
  final bool embedded;

  /// The part above the table scrolls away first, leaving the column titles
  /// at the top. The table's [HScrollTable] must not use `rowsScrollbar`.
  final bool collapse;

  const TablePageBody({
    super.key,
    this.collapse = false,
    this.embedded = false,
    required this.table,
    this.padding,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    if (embedded) {
      return Padding(
        padding: padding ?? EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
    }
    if (!table || children.isEmpty) {
      return ListView(
        padding: padding,
        physics: const AlwaysScrollableScrollPhysics(),
        children: children,
      );
    }
    if (collapse) {
      return Padding(
        padding: padding ?? EdgeInsets.zero,
        // One scrollbar, the rows' own; none for the page around them.
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: NestedScrollView(
            headerSliverBuilder: (context, _) => [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children.sublist(0, children.length - 1),
                ),
              ),
            ],
            body: _Collapsing(
              child: Align(alignment: Alignment.topCenter, child: children.last),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: padding ?? EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children.sublist(0, children.length - 1),
                ),
              ),
            ),
            Flexible(child: children.last),
          ],
        ),
      ),
    );
  }
}
