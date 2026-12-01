import 'package:flutter/material.dart';

import '../screens/theme.dart';

/// Where a ticket is in its life, which sets the card's tint. The same five
/// the web's order card uses (OrdersPanel.css .order-card--*): a settled ticket
/// (delivered, billed, cancelled) is a record, so it reads quiet.
enum TicketStage { pending, queued, preparing, ready, settled }

class _Tone {
  final Color tint;
  final Color edge;
  final Color ink;
  const _Tone(this.tint, this.edge, this.ink);
}

_Tone _toneOf(TicketStage s) => switch (s) {
  TicketStage.pending => const _Tone(Color(0xFFFDF2F0), Color(0xFFECCCC6), Color(0xFF8F2620)),
  TicketStage.queued => const _Tone(Color(0xFFFDF8E7), Color(0xFFE8D9A4), Color(0xFF85670F)),
  TicketStage.preparing => const _Tone(Color(0xFFEEF3FA), Color(0xFFC8D6E8), Color(0xFF1E3A5F)),
  TicketStage.ready => const _Tone(Color(0xFFEBF8EF), Color(0xFFB5DEC5), Color(0xFF107A3D)),
  TicketStage.settled => const _Tone(Color(0xFFF5F7F8), Color(0xFFDFE4E8), Color(0xFF5B6B7F)),
};

/// One button under a ticket. A [primary] one is wide and filled and keeps its
/// label; the rest are square icon buttons with a tooltip, like the web card.
class TicketAction {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;
  final bool danger;

  const TicketAction(this.label, this.icon, this.onTap, {this.primary = false, this.danger = false});
}

/// The order / ticket card shared by the restaurant and the bar, in the web's
/// style but kept compact: a navy bar with where it is for and how long it has
/// waited, then the number, customer and stage on one line, the dishes, the
/// total, and one row of actions. Presentation only: every figure and every
/// callback comes from the caller.
class TicketCard extends StatelessWidget {
  final TicketStage stage;
  final IconData headIcon;
  final String title;

  /// "4h 47m"; null hides the pill. [late] turns it red and adds "· Late".
  final String? elapsed;
  final bool late;

  final String number;
  final String statusText;
  final IconData statusIcon;

  /// Customer name, or a prompt to assign one; [onCustomer] makes it tappable.
  final String? customer;
  final VoidCallback? onCustomer;

  /// Small grey chip beside the customer ("Staff", "Guest").
  final String? tag;
  final String? handled;

  final List<Widget> items;
  final String countLabel;
  final String total;

  /// Anything else that belongs between the total and the buttons (a note, a
  /// cancel reason).
  final List<Widget> extras;
  final List<TicketAction> actions;

  const TicketCard({
    super.key,
    required this.stage,
    required this.headIcon,
    required this.title,
    required this.number,
    required this.statusText,
    required this.statusIcon,
    required this.items,
    required this.countLabel,
    required this.total,
    this.elapsed,
    this.late = false,
    this.customer,
    this.onCustomer,
    this.tag,
    this.handled,
    this.extras = const [],
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final tone = _toneOf(stage);
    const radius = BorderRadius.all(Radius.circular(14));
    return Container(
      decoration: BoxDecoration(
        color: tone.tint,
        borderRadius: radius,
        border: Border.all(color: late ? AppTheme.danger.withValues(alpha: 0.5) : tone.edge),
        boxShadow: AppTheme.subtle,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _bar(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Number, who it is for and the stage share one line.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        number,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.heading),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (customer != null)
                              InkWell(
                                onTap: onCustomer,
                                borderRadius: BorderRadius.circular(6),
                                child: Text(
                                  customer!,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: onCustomer != null ? AppTheme.sidebarBrand : AppTheme.heading,
                                    decoration: onCustomer != null ? TextDecoration.underline : null,
                                  ),
                                ),
                              ),
                            if (tag != null) _tagChip(),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _statusPill(tone),
                    ],
                  ),
                  if (handled != null) ...[
                    const SizedBox(height: 2),
                    Text(handled!, style: const TextStyle(fontSize: 12, color: AppTheme.muted)),
                  ],
                  const SizedBox(height: 6),
                  _rule(),
                  for (final (i, w) in items.indexed) ...[
                    if (i > 0) _rule(),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: w),
                  ],
                  _rule(),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        countLabel,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.muted),
                      ),
                      const Spacer(),
                      Text(
                        total,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.heading,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                  for (final e in extras) ...[const SizedBox(height: 6), e],
                  if (actions.isNotEmpty) ...[const SizedBox(height: 8), _actionRows()],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rule() => Divider(height: 1, thickness: 1, color: const Color(0xFF16212E).withValues(alpha: 0.09));

  Widget _tagChip() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
    decoration: BoxDecoration(color: const Color(0xFFE6EAF0), borderRadius: BorderRadius.circular(999)),
    child: Text(tag!, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.muted)),
  );

  Widget _bar() {
    final waitColor = late ? const Color(0xFFB42318) : Colors.white;
    return Container(
      color: AppTheme.sidebarBrand,
      padding: const EdgeInsets.fromLTRB(12, 7, 10, 7),
      child: Row(
        children: [
          Icon(headIcon, size: 18, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
          if (elapsed != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: late ? const Color(0xFFFDE8E6) : Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
                border: late ? Border.all(color: const Color(0xFFF1B6B0)) : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(late ? Icons.timer_outlined : Icons.schedule_rounded, size: 13, color: waitColor),
                  const SizedBox(width: 4),
                  Text(
                    late ? '$elapsed · Late' : elapsed!,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: waitColor),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusPill(_Tone tone) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: tone.edge),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(statusIcon, size: 13, color: tone.ink),
        const SizedBox(width: 5),
        Text(statusText, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.heading)),
      ],
    ),
  );

  /// Up to five buttons in a row, so a typical card has all of them on one line.
  /// A primary button takes two shares of its row.
  Widget _actionRows() {
    final rows = <List<TicketAction>>[];
    for (var i = 0; i < actions.length; i += 5) {
      rows.add(actions.sublist(i, i + 5 > actions.length ? actions.length : i + 5));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var r = 0; r < rows.length; r++)
          Padding(
            padding: EdgeInsets.only(top: r == 0 ? 0 : 6),
            child: Row(
              children: [
                for (var c = 0; c < rows[r].length; c++) ...[
                  if (c > 0) const SizedBox(width: 6),
                  Expanded(flex: rows[r][c].primary ? 2 : 1, child: _TicketButton(rows[r][c])),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _TicketButton extends StatelessWidget {
  final TicketAction action;
  const _TicketButton(this.action);

  @override
  Widget build(BuildContext context) {
    final enabled = action.onTap != null;
    final tone = action.danger ? const Color(0xFFB42318) : AppTheme.sidebarBrand;
    final fg = action.primary ? Colors.white : tone;
    const r = BorderRadius.all(Radius.circular(9));
    final button = Material(
      color: action.primary ? AppTheme.sidebarBrand : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: r,
        side: action.primary ? BorderSide.none : BorderSide(color: tone.withValues(alpha: action.danger ? 0.35 : 0.25)),
      ),
      child: InkWell(
        onTap: action.onTap,
        borderRadius: r,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: SizedBox(
            height: 40,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(action.icon, size: 19, color: fg),
                if (action.primary) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      action.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(button: true, label: action.label, child: Tooltip(message: action.label, child: button));
  }
}
