import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/credit.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/credit_viewmodel.dart';
import '../../widgets/compact_date_picker.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';

const _methods = {
  'CASH': 'Cash',
  'UPI': 'UPI',
  'CARD': 'Card',
  'CHEQUE': 'Cheque',
  'BANK_TRANSFER': 'Bank transfer',
};

const _sources = {'ROOM': 'Room', 'FOOD': 'Restaurant', 'BAR': 'Bar', 'EVENT': 'Event', 'SERVICE': 'Service'};

/// The ageing bands, fresh to oldest, with the colour each is drawn in.
const _bands = [
  ('current', 'Not due', Color(0xFF3AA776)),
  ('d1_30', '1–30 days', Color(0xFFE2B33C)),
  ('d31_60', '31–60 days', Color(0xFFE88A3A)),
  ('d61_90', '61–90 days', Color(0xFFDB5B3E)),
  ('d90plus', '90+ days', Color(0xFFB3261E)),
];

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

enum _Tone { good, warn, bad, info }

/// Two widths drive every layout here: a list becomes a table from [AppTheme.bpDesktop], and the statement
/// puts "Receive payment" beside the bills from this width.
const _splitWidth = 960.0;

String _initials(String name) {
  final w = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).take(2);
  return w.isEmpty ? '?' : w.map((e) => e[0].toUpperCase()).join();
}

String _day(String? iso) => (iso == null || iso.isEmpty) ? '—' : formatIsoDate(iso.split('T').first);

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// ──────────────────────────────────────────────────────────────────────────────
// Screen: Accounts | Register, or one customer's statement
// ──────────────────────────────────────────────────────────────────────────────

/// Credit accounts: everyone with a bill to pay later, what they owe, ageing, the register of bills and
/// payments, and one customer's statement with "Receive payment". Mirrors the web's CreditPage.
class CreditScreen extends ConsumerStatefulWidget {
  const CreditScreen({super.key});

  @override
  ConsumerState<CreditScreen> createState() => _CreditScreenState();
}

class _CreditScreenState extends ConsumerState<CreditScreen> {
  final _search = TextEditingController();
  String _view = 'accounts';
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(creditViewModelProvider.notifier).load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(creditViewModelProvider);
    final vm = ref.read(creditViewModelProvider.notifier);

    if (s.selected != null) {
      return _PartyDetail(
        key: ValueKey(s.selected!.party.id),
        detail: s.selected!,
        submitting: s.submitting,
        error: s.error,
        onBack: () {
          vm.close();
          vm.load();
        },
      );
    }

    return _PageFrame(
      children: [
        _Header(
          view: _view,
          onView: (v) => setState(() => _view = v),
        ),
        const SizedBox(height: AppTheme.s16),
        if (_view == 'register')
          const _RegisterView()
        else
          ..._accounts(s, vm),
      ],
    );
  }

  List<Widget> _accounts(CreditState s, CreditViewModel vm) {
    final parties = s.parties;
    final q = _search.text.trim().toLowerCase();
    final owing = parties.where((p) => p.outstanding > 0).toList();
    final counts = {
      'all': parties.length,
      'overdue': parties.where((p) => p.overdue > 0).length,
      'owing': owing.length,
      'settled': parties.length - owing.length,
    };
    final shown = parties.where((p) {
      if (q.isNotEmpty && ![p.name, p.phone ?? ''].any((v) => v.toLowerCase().contains(q))) return false;
      return switch (_filter) {
        'overdue' => p.overdue > 0,
        'owing' => p.outstanding > 0,
        'settled' => p.outstanding <= 0,
        _ => true,
      };
    }).toList()
      ..sort((a, b) => b.outstanding.compareTo(a.outstanding));
    final loading = s.isLoading && parties.isEmpty;

    return [
      _Summary(aging: s.aging, month: s.month, parties: parties),
      const SizedBox(height: AppTheme.s16),
      NeuField(
        controller: _search,
        label: 'Search',
        hint: 'Name or phone',
        dense: true,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: AppTheme.s12),
      Wrap(
        spacing: AppTheme.s8,
        runSpacing: AppTheme.s8,
        children: [
          for (final f in const [('all', 'All'), ('overdue', 'Overdue'), ('owing', 'Owing'), ('settled', 'Settled')])
            _Chip(label: f.$2, count: counts[f.$1], selected: _filter == f.$1, onTap: () => setState(() => _filter = f.$1)),
        ],
      ),
      const SizedBox(height: AppTheme.s12),
      if (s.error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: AppTheme.s8),
          child: Text(s.error!, style: const TextStyle(color: AppTheme.danger)),
        ),
      if (loading)
        const Padding(padding: EdgeInsets.all(AppTheme.s24), child: Center(child: CircularProgressIndicator()))
      else if (parties.isEmpty)
        const _Empty(
          icon: Icons.account_balance_wallet_outlined,
          title: 'No credit accounts yet',
          message: 'Choose “Put on credit” while billing a room, table, bar order or event, and the customer appears here.',
        )
      else if (shown.isEmpty)
        const _Empty(icon: Icons.search_off_rounded, title: 'No customer matches', message: 'Try another name or number, or change the filter.')
      else if (AppTheme.isDesktop(context))
        _LedgerTable(parties: shown, total: parties.length, onOpen: vm.open)
      else
        Column(
          children: [
            for (final p in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: AppTheme.s8),
                child: _PartyCard(party: p, onTap: () => vm.open(p.id)),
              ),
          ],
        ),
    ];
  }
}

/// The scrolling page with the app's gutter and width rules.
class _PageFrame extends StatelessWidget {
  final List<Widget> children;

  const _PageFrame({required this.children});

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: AppTheme.pageMaxWidth(context)),
      child: ListView(
        padding: EdgeInsets.fromLTRB(AppTheme.gutter(context), AppTheme.s16, AppTheme.gutter(context), AppTheme.s32),
        children: children,
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  final String view;
  final ValueChanged<String> onView;

  const _Header({required this.view, required this.onView});

  @override
  Widget build(BuildContext context) {
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        Text('Credit accounts', style: TextStyle(color: AppTheme.heading, fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
        SizedBox(height: 2),
        Text('Bills left to pay later: who owes what, and the payments received.', style: TextStyle(color: AppTheme.muted, fontSize: 14)),
      ],
    );
    final tabs = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppTheme.paper, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in const [('accounts', 'Accounts'), ('register', 'Register')])
            GestureDetector(
              onTap: () => onView(t.$1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: view == t.$1 ? AppTheme.card : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: view == t.$1 ? AppTheme.subtle : null,
                ),
                child: Text(t.$2, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: view == t.$1 ? AppTheme.heading : AppTheme.muted)),
              ),
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth < 560
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: AppTheme.s12), tabs])
          : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: title), const SizedBox(width: AppTheme.s16), tabs]),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// Small shared pieces
// ──────────────────────────────────────────────────────────────────────────────

class _Pill extends StatelessWidget {
  final String text;
  final _Tone tone;

  const _Pill(this.text, this.tone);

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      _Tone.good => (const Color(0xFFE3F4E8), const Color(0xFF1E7E34)),
      _Tone.warn => (const Color(0xFFFFF3D1), const Color(0xFF8A5B00)),
      _Tone.bad => (const Color(0xFFFDECEA), const Color(0xFFA8281C)),
      _Tone.info => (AppTheme.sidebarBrandWash, AppTheme.accent),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(text, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String name;
  final double size;

  const _Avatar(this.name, {this.size = 38});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: Color(0xFFFFF3D1), shape: BoxShape.circle),
    child: Text(_initials(name), style: TextStyle(color: const Color(0xFF8A5B00), fontWeight: FontWeight.w700, fontSize: size * 0.34)),
  );
}

class _Chip extends StatelessWidget {
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  const _Chip({required this.label, this.count, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppTheme.navbar : AppTheme.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? AppTheme.navbar : AppTheme.border2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppTheme.muted)),
            if (count != null) ...[
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(color: selected ? Colors.white24 : AppTheme.paper, borderRadius: BorderRadius.circular(999)),
                child: Text('$count', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? Colors.white : AppTheme.muted)),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _Empty({required this.icon, required this.title, required this.message});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppTheme.s32, horizontal: AppTheme.s16),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(color: AppTheme.sidebarBrandWash, shape: BoxShape.circle),
              child: Icon(icon, color: AppTheme.accent, size: 26),
            ),
            const SizedBox(height: AppTheme.s12),
            Text(title, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 16), textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(message, style: const TextStyle(color: AppTheme.muted, fontSize: 14), textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );
}

/// A card with a title and a count, and a hairline under the heading.
class _SectionCard extends StatelessWidget {
  final String title;
  final String? trailing;
  final Widget child;

  const _SectionCard({required this.title, this.trailing, required this.child});

  @override
  Widget build(BuildContext context) => NeuCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s16, AppTheme.s16, AppTheme.s12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text(title, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15))),
              if (trailing != null) Text(trailing!, style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
            ],
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        child,
      ],
    ),
  );
}

class _Stat extends StatelessWidget {
  final String label;
  final num value;
  final Color? color;
  final Color rule;

  const _Stat(this.label, this.value, {this.color, this.rule = AppTheme.border2});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(left: 12),
    decoration: BoxDecoration(border: Border(left: BorderSide(color: rule, width: 2))),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
        const SizedBox(height: 2),
        Text(formatPrice(value), style: _tabular.copyWith(color: color ?? AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 16)),
      ],
    ),
  );
}

// ──────────────────────────────────────────────────────────────────────────────
// Accounts: summary, ledger table (desktop), customer cards (phone)
// ──────────────────────────────────────────────────────────────────────────────

class _Summary extends StatelessWidget {
  final CreditAging? aging;
  final CreditMonth? month;
  final List<CreditParty> parties;

  const _Summary({required this.aging, required this.month, required this.parties});

  @override
  Widget build(BuildContext context) {
    num of(String k) => aging?.totals[k] ?? 0;
    final total = aging?.total ?? 0;
    final overdue = parties.fold<num>(0, (n, p) => n + p.overdue);
    final owingCount = parties.where((p) => p.outstanding > 0).length;
    final recovered = month?.recovered ?? 0;

    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('TOTAL OUTSTANDING', style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 2),
        Text(formatPrice(total), style: _tabular.copyWith(color: AppTheme.heading, fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
        Text(owingCount == 0 ? 'Nothing owed right now' : 'from $owingCount ${owingCount == 1 ? 'customer' : 'customers'}', style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
      ],
    );
    final stats = [
      _Stat('Overdue', overdue, color: overdue > 0 ? AppTheme.danger : null, rule: overdue > 0 ? AppTheme.danger : AppTheme.border2),
      _Stat('Given this month', month?.given ?? 0),
      _Stat('Recovered this month', recovered, color: recovered > 0 ? AppTheme.vacant : null, rule: recovered > 0 ? AppTheme.vacant : AppTheme.border2),
    ];

    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, c) => c.maxWidth >= 640
                ? Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(flex: 2, child: main), for (final s in stats) Expanded(child: s)])
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [main, const SizedBox(height: AppTheme.s12), Wrap(spacing: AppTheme.s24, runSpacing: AppTheme.s12, children: stats)],
                  ),
          ),
          const SizedBox(height: AppTheme.s16),
          _AgeBar(values: [for (final b in _bands) of(b.$1)]),
          const SizedBox(height: AppTheme.s12),
          Wrap(
            spacing: AppTheme.s16,
            runSpacing: AppTheme.s8,
            children: [
              for (final b in _bands)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(color: b.$3, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    Text('${b.$2}  ', style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
                    Text(formatPrice(of(b.$1)), style: _tabular.copyWith(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w700)),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AgeBar extends StatelessWidget {
  final List<num> values;

  const _AgeBar({required this.values});

  @override
  Widget build(BuildContext context) {
    final total = values.fold<num>(0, (a, b) => a + b);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 10,
        child: total <= 0
            ? const ColoredBox(color: AppTheme.border2, child: SizedBox.expand())
            : Row(
                children: [
                  for (var i = 0; i < values.length; i++)
                    if (values[i] > 0)
                      Expanded(
                        flex: (values[i] * 100).round().clamp(1, 1 << 30).toInt(),
                        child: Padding(
                          padding: EdgeInsets.only(left: i == 0 ? 0 : 1.5),
                          child: ColoredBox(color: _bands[i].$3, child: const SizedBox.expand()),
                        ),
                      ),
                ],
              ),
      ),
    );
  }
}

(String, _Tone) _statusOf(CreditParty p) {
  if (p.overdue > 0) return ('${formatPrice(p.overdue)} overdue', _Tone.bad);
  if (p.outstanding > 0) return ('Not due yet', _Tone.warn);
  return ('Settled', _Tone.good);
}

/// Desktop: one table, one row per customer.
class _LedgerTable extends StatelessWidget {
  final List<CreditParty> parties;
  final int total;
  final ValueChanged<int> onOpen;

  const _LedgerTable({required this.parties, required this.total, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    const head = TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8);
    return NeuCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
            decoration: const BoxDecoration(color: AppTheme.paper, borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.rMedium))),
            child: const Row(
              children: [
                Expanded(flex: 5, child: Text('CUSTOMER', style: head)),
                Expanded(flex: 3, child: Text('STATUS', style: head)),
                Expanded(flex: 3, child: Text('OUTSTANDING', style: head, textAlign: TextAlign.right)),
                SizedBox(width: 32),
              ],
            ),
          ),
          for (final p in parties) _LedgerRow(party: p, onTap: () => onOpen(p.id)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s12),
            decoration: const BoxDecoration(color: AppTheme.paper, border: Border(top: BorderSide(color: AppTheme.border)), borderRadius: BorderRadius.vertical(bottom: Radius.circular(AppTheme.rMedium))),
            child: Text('Showing ${parties.length} of $total ${total == 1 ? 'customer' : 'customers'}', style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  final CreditParty party;
  final VoidCallback onTap;

  const _LedgerRow({required this.party, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = party;
    final (text, tone) = _statusOf(p);
    return InkWell(
      onTap: onTap,
      hoverColor: AppTheme.sidebarBrandWash,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s8),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Row(
                children: [
                  _Avatar(p.name),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
                        Text('${(p.phone ?? '').isEmpty ? 'No phone' : p.phone}${p.isActive ? '' : ' · switched off'}', style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(flex: 3, child: Align(alignment: Alignment.centerLeft, child: _Pill(text, tone))),
            Expanded(
              flex: 3,
              child: Text(
                formatPrice(p.outstanding),
                textAlign: TextAlign.right,
                style: _tabular.copyWith(fontWeight: FontWeight.w700, fontSize: 16, color: p.outstanding > 0 ? AppTheme.heading : AppTheme.muted),
              ),
            ),
            const SizedBox(width: 32, child: Icon(Icons.chevron_right_rounded, color: AppTheme.muted)),
          ],
        ),
      ),
    );
  }
}

/// Phone: one card per customer.
class _PartyCard extends StatelessWidget {
  final CreditParty party;
  final VoidCallback onTap;

  const _PartyCard({required this.party, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = party;
    final (text, tone) = _statusOf(p);
    return NeuCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.s12),
          child: Row(
            children: [
              _Avatar(p.name, size: 42),
              const SizedBox(width: AppTheme.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
                    Text((p.phone ?? '').isEmpty ? 'No phone' : p.phone!, style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
                    const SizedBox(height: 6),
                    _Pill(text, tone),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatPrice(p.outstanding), style: _tabular.copyWith(fontWeight: FontWeight.w700, fontSize: 16, color: p.outstanding > 0 ? AppTheme.heading : AppTheme.muted)),
                  const SizedBox(height: 14),
                  const Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// One customer's statement
// ──────────────────────────────────────────────────────────────────────────────

class _PartyDetail extends ConsumerStatefulWidget {
  final CreditPartyDetail detail;
  final bool submitting;
  final String? error;
  final VoidCallback onBack;

  const _PartyDetail({super.key, required this.detail, required this.submitting, required this.error, required this.onBack});

  @override
  ConsumerState<_PartyDetail> createState() => _PartyDetailState();
}

class _PartyDetailState extends ConsumerState<_PartyDetail> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  String _method = 'CASH';
  String? _local;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _receive() async {
    final p = widget.detail.party;
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    if (amount <= 0) return setState(() => _local = 'Enter the amount received.');
    if (amount > p.outstanding + 0.005) return setState(() => _local = 'That is more than the ${formatPrice(p.outstanding)} owed.');
    setState(() => _local = null);
    final ok = await ref.read(creditViewModelProvider.notifier).receive(p.id, amount: amount, method: _method, reference: _reference.text, notes: _notes.text);
    if (ok && mounted) {
      _amount.clear();
      _reference.clear();
      _notes.clear();
    }
  }

  Future<void> _void(CreditReceipt r) async {
    final c = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Void ${r.receiptNumber}?'),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(labelText: 'Reason')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Void receipt')),
        ],
      ),
    );
    c.dispose();
    if (reason == null || reason.isEmpty) return;
    await ref.read(creditViewModelProvider.notifier).voidReceipt(r.id, reason);
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;
    final p = d.party;
    final settled = p.outstanding <= 0;
    final split = MediaQuery.sizeOf(context).width >= _splitWidth;

    final bills = _SectionCard(
      title: 'Bills on credit',
      trailing: '${d.entries.length} ${d.entries.length == 1 ? 'bill' : 'bills'}',
      child: d.entries.isEmpty
          ? const _Empty(icon: Icons.receipt_long_outlined, title: 'No bills on credit', message: 'Bills put on credit for this customer appear here.')
          : _BillsList(entries: d.entries, outstanding: p.outstanding),
    );
    final payments = _SectionCard(
      title: 'Payments received',
      trailing: '${d.receipts.where((r) => !r.isVoid).length} recorded',
      child: d.receipts.isEmpty
          ? const _Empty(icon: Icons.payments_outlined, title: 'Nothing received yet', message: 'Payments you record for this customer are listed here.')
          : Column(children: [for (final r in d.receipts) _PaymentRow(receipt: r, onVoid: () => _void(r))]),
    );
    final receive = settled ? _SettledCard(name: p.name) : _receiveCard(p);
    final err = _local ?? widget.error;

    return _PageFrame(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: widget.onBack, icon: const Icon(Icons.chevron_left_rounded, size: 20), label: const Text('All credit accounts')),
        ),
        _Profile(detail: d),
        if (err != null && settled)
          Padding(padding: const EdgeInsets.only(top: AppTheme.s8), child: Text(err, style: const TextStyle(color: AppTheme.danger))),
        const SizedBox(height: AppTheme.s16),
        if (split)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Column(children: [bills, const SizedBox(height: AppTheme.s16), payments])),
              const SizedBox(width: AppTheme.s16),
              SizedBox(width: 360, child: receive),
            ],
          )
        else ...[
          receive,
          const SizedBox(height: AppTheme.s16),
          bills,
          const SizedBox(height: AppTheme.s16),
          payments,
        ],
      ],
    );
  }

  Widget _receiveCard(CreditParty p) {
    final err = _local ?? widget.error;
    final entered = double.tryParse(_amount.text.trim()) ?? 0;
    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Receive payment', style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: AppTheme.s12),
          NeuField(controller: _amount, label: 'Amount (₹)', hint: '0', keyboardType: TextInputType.number, dense: true, onChanged: (_) => setState(() {})),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _amount.text = p.outstanding % 1 == 0 ? p.outstanding.toStringAsFixed(0) : p.outstanding.toStringAsFixed(2)),
              child: Text('Receive full ${formatPrice(p.outstanding)}'),
            ),
          ),
          const Text('Method', style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 6),
          Wrap(
            spacing: AppTheme.s8,
            runSpacing: AppTheme.s8,
            children: [for (final m in _methods.entries) _Chip(label: m.value, selected: _method == m.key, onTap: () => setState(() => _method = m.key))],
          ),
          if (_method != 'CASH') ...[
            const SizedBox(height: AppTheme.s12),
            NeuField(controller: _reference, label: _method == 'CHEQUE' ? 'Cheque number (optional)' : 'Transaction number (optional)', dense: true),
          ],
          const SizedBox(height: AppTheme.s12),
          NeuField(controller: _notes, label: 'Note (optional)', dense: true),
          if (err != null) Padding(padding: const EdgeInsets.only(top: AppTheme.s8), child: Text(err, style: const TextStyle(color: AppTheme.danger))),
          const SizedBox(height: AppTheme.s12),
          NeuButton(
            primary: true,
            expand: true,
            onPressed: widget.submitting ? null : _receive,
            child: Text(widget.submitting ? 'Saving…' : (entered > 0 ? 'Record ${formatPrice(entered)}' : 'Record payment')),
          ),
          const SizedBox(height: 6),
          const Text('Applied to the oldest bills first.', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.muted, fontSize: 12)),
        ],
      ),
    );
  }
}

class _Profile extends StatelessWidget {
  final CreditPartyDetail detail;

  const _Profile({required this.detail});

  @override
  Widget build(BuildContext context) {
    final p = detail.party;
    final settled = p.outstanding <= 0;
    final billed = detail.entries.fold<num>(0, (n, e) => n + e.amount);
    final paid = detail.entries.fold<num>(0, (n, e) => n + e.paidAmount);
    CreditReceipt? last;
    for (final r in detail.receipts) {
      if (!r.isVoid) {
        last = r;
        break;
      }
    }
    final who = Row(
      children: [
        _Avatar(p.name, size: 54),
        const SizedBox(width: AppTheme.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.name, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 19), maxLines: 2, overflow: TextOverflow.ellipsis),
              Text((p.phone ?? '').isEmpty ? 'No phone' : p.phone!, style: const TextStyle(color: AppTheme.muted, fontSize: 14)),
            ],
          ),
        ),
      ],
    );
    final owes = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('OUTSTANDING', style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        Text(formatPrice(p.outstanding), style: _tabular.copyWith(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: settled ? AppTheme.vacant : AppTheme.heading)),
        if (p.overdue > 0) _Pill('${formatPrice(p.overdue)} overdue', _Tone.bad) else if (settled) const _Pill('All settled', _Tone.good) else const _Pill('Not due yet', _Tone.warn),
      ],
    );
    Widget fact(String l, String v) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
        const SizedBox(height: 2),
        Text(v, style: _tabular.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
      ],
    );
    final facts = [
      fact('Bills on credit', '${detail.entries.length}'),
      fact('Billed on credit', formatPrice(billed)),
      fact('Paid so far', formatPrice(paid)),
      fact('Last payment', last == null ? '—' : _day(last.receivedAt)),
    ];

    return NeuCard(
      padding: const EdgeInsets.all(AppTheme.s16),
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 640;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide) Row(children: [Expanded(child: who), owes]) else ...[who, const SizedBox(height: AppTheme.s12), Align(alignment: Alignment.centerLeft, child: _OwesLeft(owes: p.outstanding, overdue: p.overdue)), ],
              const SizedBox(height: AppTheme.s16),
              const Divider(height: 1, color: AppTheme.border),
              const SizedBox(height: AppTheme.s12),
              wide
                  ? Row(children: [for (final f in facts) Expanded(child: f)])
                  : Wrap(spacing: AppTheme.s24, runSpacing: AppTheme.s12, children: [for (final f in facts) SizedBox(width: (c.maxWidth - AppTheme.s24) / 2 - 1, child: f)]),
            ],
          );
        },
      ),
    );
  }
}

/// The outstanding figure laid out left-aligned for a phone.
class _OwesLeft extends StatelessWidget {
  final num owes;
  final num overdue;

  const _OwesLeft({required this.owes, required this.overdue});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Text(formatPrice(owes), style: _tabular.copyWith(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: owes <= 0 ? AppTheme.vacant : AppTheme.heading)),
      const SizedBox(width: AppTheme.s12),
      if (overdue > 0) _Pill('${formatPrice(overdue)} overdue', _Tone.bad) else if (owes <= 0) const _Pill('All settled', _Tone.good) else const _Pill('Not due yet', _Tone.warn),
    ],
  );
}

class _SettledCard extends StatelessWidget {
  final String name;

  const _SettledCard({required this.name});

  @override
  Widget build(BuildContext context) => NeuCard(
    padding: const EdgeInsets.all(AppTheme.s24),
    child: Column(
      children: [
        Container(width: 52, height: 52, decoration: const BoxDecoration(color: Color(0xFFE3F4E8), shape: BoxShape.circle), child: const Icon(Icons.check_rounded, color: Color(0xFF1E7E34), size: 28)),
        const SizedBox(height: AppTheme.s12),
        const Text('Nothing to collect', style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        Text('$name has paid every bill on credit.', textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.muted, fontSize: 14)),
      ],
    ),
  );
}

(String, _Tone) _entryStatus(CreditEntry e) => switch (e.status) {
  'SETTLED' => ('Settled', _Tone.good),
  'PARTIAL' => ('Part paid', _Tone.warn),
  _ => ('Open', _Tone.warn),
};

class _BillsList extends StatelessWidget {
  final List<CreditEntry> entries;
  final num outstanding;

  const _BillsList({required this.entries, required this.outstanding});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final table = c.maxWidth >= 560;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (table) const _BillHead(),
          for (final e in entries) table ? _BillRow(entry: e) : _BillCard(entry: e),
          if (outstanding > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s12),
              decoration: const BoxDecoration(color: AppTheme.paper, border: Border(top: BorderSide(color: AppTheme.border)), borderRadius: BorderRadius.vertical(bottom: Radius.circular(AppTheme.rMedium))),
              child: Row(
                children: [
                  const Expanded(child: Text('Total outstanding', style: TextStyle(color: AppTheme.muted, fontSize: 13))),
                  Text(formatPrice(outstanding), style: _tabular.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _BillHead extends StatelessWidget {
  const _BillHead();

  @override
  Widget build(BuildContext context) {
    const h = TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8);
    return Container(
      height: 38,
      color: AppTheme.paper,
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
      child: const Row(
        children: [
          Expanded(flex: 5, child: Text('BILL', style: h)),
          Expanded(flex: 3, child: Text('DUE', style: h)),
          Expanded(flex: 3, child: Text('CREDIT', style: h, textAlign: TextAlign.right)),
          Expanded(flex: 3, child: Text('PAID', style: h, textAlign: TextAlign.right)),
          Expanded(flex: 4, child: Text('BALANCE', style: h, textAlign: TextAlign.right)),
        ],
      ),
    );
  }
}

class _BillRow extends StatelessWidget {
  final CreditEntry entry;

  const _BillRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final (label, tone) = _entryStatus(e);
    final pct = e.amount > 0 ? (e.paidAmount / e.amount).clamp(0, 1).toDouble() : 0.0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s12),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Bill ${e.billNumber}', style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
                Text('${_sources[e.sourceType] ?? e.sourceType} · ${_day(e.createdAt)}', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_day(e.dueDate), style: TextStyle(color: e.overdue ? const Color(0xFFA8281C) : AppTheme.heading, fontWeight: e.overdue ? FontWeight.w700 : FontWeight.w400, fontSize: 14)),
                if (e.overdue) const Text('Overdue', style: TextStyle(color: Color(0xFFA8281C), fontSize: 12)),
              ],
            ),
          ),
          Expanded(flex: 3, child: Text(formatPrice(e.amount), textAlign: TextAlign.right, style: _tabular.copyWith(color: AppTheme.heading, fontSize: 14))),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(formatPrice(e.paidAmount), style: _tabular.copyWith(color: AppTheme.heading, fontSize: 14)),
                const SizedBox(height: 4),
                SizedBox(width: 56, child: ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(value: pct, minHeight: 4, backgroundColor: AppTheme.paper, color: AppTheme.vacant))),
              ],
            ),
          ),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(formatPrice(e.balance), style: _tabular.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 4),
                _Pill(label, tone),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BillCard extends StatelessWidget {
  final CreditEntry entry;

  const _BillCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final (label, tone) = _entryStatus(e);
    final pct = e.amount > 0 ? (e.paidAmount / e.amount).clamp(0, 1).toDouble() : 0.0;
    Widget cell(String l, String v, {bool strong = false}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
          Text(v, style: _tabular.copyWith(color: AppTheme.heading, fontWeight: strong ? FontWeight.w700 : FontWeight.w600, fontSize: 14)),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Bill ${e.billNumber}', style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
                    Text('${_sources[e.sourceType] ?? e.sourceType} · ${_day(e.createdAt)}', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
                  ],
                ),
              ),
              _Pill(label, tone),
            ],
          ),
          const SizedBox(height: AppTheme.s8),
          Row(children: [cell('Credit', formatPrice(e.amount)), cell('Paid', formatPrice(e.paidAmount)), cell('Balance', formatPrice(e.balance), strong: true)]),
          const SizedBox(height: 8),
          ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(value: pct, minHeight: 4, backgroundColor: AppTheme.paper, color: AppTheme.vacant)),
          const SizedBox(height: 6),
          Text(e.dueDate == null ? 'No due date' : 'Due ${_day(e.dueDate)}${e.overdue ? ' · overdue' : ''}', style: TextStyle(color: e.overdue ? const Color(0xFFA8281C) : AppTheme.muted, fontSize: 12, fontWeight: e.overdue ? FontWeight.w700 : FontWeight.w400)),
        ],
      ),
    );
  }
}

class _PaymentRow extends StatelessWidget {
  final CreditReceipt receipt;
  final VoidCallback onVoid;

  const _PaymentRow({required this.receipt, required this.onVoid});

  @override
  Widget build(BuildContext context) {
    final r = receipt;
    final strike = r.isVoid ? TextDecoration.lineThrough : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s8),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.receiptNumber, style: TextStyle(color: r.isVoid ? AppTheme.muted : AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14, decoration: strike)),
                Text('${_day(r.receivedAt)}${(r.reference ?? '').isEmpty ? '' : ' · Ref ${r.reference}'}', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
              ],
            ),
          ),
          _Pill(_methods[r.method] ?? r.method, _Tone.info),
          const SizedBox(width: AppTheme.s12),
          Text(formatPrice(r.amount), style: _tabular.copyWith(color: r.isVoid ? AppTheme.muted : AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15, decoration: strike)),
          const SizedBox(width: 4),
          if (r.isVoid)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: _Pill('Void', _Tone.bad))
          else
            TextButton(onPressed: onVoid, style: TextButton.styleFrom(foregroundColor: AppTheme.muted, minimumSize: const Size(48, 36)), child: const Text('Void')),
        ],
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// Register: bills put on credit in a period, and the payments received
// ──────────────────────────────────────────────────────────────────────────────

class _RegisterView extends ConsumerStatefulWidget {
  const _RegisterView();

  @override
  ConsumerState<_RegisterView> createState() => _RegisterViewState();
}

class _RegisterViewState extends ConsumerState<_RegisterView> {
  late DateTime _from;
  late DateTime _to;
  String _source = '';

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _from = DateTime(now.year, now.month, 1);
    _to = now;
    Future.microtask(_load);
  }

  void _load() => ref.read(creditViewModelProvider.notifier).loadRegister(_iso(_from), _iso(_to), source: _source);

  void _range(DateTime f, DateTime t) {
    setState(() {
      _from = f;
      _to = t;
    });
    _load();
  }

  Future<void> _pick(bool from) async {
    final picked = await showAppDatePicker(
      context: context,
      initialDate: from ? _from : _to,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked == null) return;
    if (from) {
      _range(picked, _to.isBefore(picked) ? picked : _to);
    } else {
      _range(_from.isAfter(picked) ? picked : _from, picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(creditViewModelProvider);
    final r = s.register;
    final now = DateTime.now();
    final presets = [
      ('This month', DateTime(now.year, now.month, 1), now),
      ('Last month', DateTime(now.year, now.month - 1, 1), DateTime(now.year, now.month, 0)),
      ('Last 90 days', now.subtract(const Duration(days: 89)), now),
    ];

    Widget dateButton(String label, DateTime d, bool from) => InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _pick(from),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppTheme.border2)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.calendar_today_rounded, size: 15, color: AppTheme.muted),
            const SizedBox(width: 8),
            Text('$label  ', style: const TextStyle(color: AppTheme.muted, fontSize: 13)),
            Text(formatDate(d), style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeuCard(
          padding: const EdgeInsets.all(AppTheme.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppTheme.s8,
                runSpacing: AppTheme.s8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  dateButton('From', _from, true),
                  dateButton('To', _to, false),
                  for (final p in presets) _Chip(label: p.$1, selected: _iso(p.$2) == _iso(_from) && _iso(p.$3) == _iso(_to), onTap: () => _range(p.$2, p.$3)),
                ],
              ),
              const SizedBox(height: AppTheme.s12),
              Wrap(
                spacing: AppTheme.s8,
                runSpacing: AppTheme.s8,
                children: [
                  for (final o in [('', 'All bills'), ..._sources.entries.map((e) => (e.key, e.value))])
                    _Chip(
                      label: o.$2,
                      selected: _source == o.$1,
                      onTap: () {
                        setState(() => _source = o.$1);
                        _load();
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppTheme.s12),
        if (s.error != null) Padding(padding: const EdgeInsets.only(bottom: AppTheme.s8), child: Text(s.error!, style: const TextStyle(color: AppTheme.danger))),
        if (r == null || (s.registerLoading && r.entries.isEmpty && r.receipts.isEmpty && r.creditGiven == 0))
          const Padding(padding: EdgeInsets.all(AppTheme.s24), child: Center(child: CircularProgressIndicator()))
        else ...[
          _Kpis(register: r),
          const SizedBox(height: AppTheme.s12),
          Container(
            padding: const EdgeInsets.all(AppTheme.s12),
            decoration: BoxDecoration(color: AppTheme.sidebarBrandWash, borderRadius: BorderRadius.circular(10)),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.accent),
                SizedBox(width: 8),
                Expanded(child: Text('Billed on credit is sales, not cash. Received in period is cash, and includes payments for bills written earlier.', style: TextStyle(color: AppTheme.navbar, fontSize: 13))),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),
          _SectionCard(
            title: 'By customer',
            trailing: '${r.byParty.length} ${r.byParty.length == 1 ? 'customer' : 'customers'}',
            child: r.byParty.isEmpty
                ? const _Empty(icon: Icons.groups_outlined, title: 'No bills on credit in this period', message: 'Try a wider period, or choose All bills.')
                : Column(children: [for (final p in r.byParty) _RegParty(p: p)]),
          ),
          const SizedBox(height: AppTheme.s16),
          _SectionCard(
            title: 'Bills on credit',
            trailing: '${r.entries.length} ${r.entries.length == 1 ? 'bill' : 'bills'}',
            child: r.entries.isEmpty
                ? const _Empty(icon: Icons.receipt_long_outlined, title: 'No bills on credit', message: 'Nothing was put on credit in this period.')
                : Column(children: [for (final e in r.entries) _RegEntry(e: e)]),
          ),
          const SizedBox(height: AppTheme.s16),
          _SectionCard(
            title: 'Payments received',
            trailing: '${r.receipts.length} in this period',
            child: r.receipts.isEmpty
                ? const _Empty(icon: Icons.payments_outlined, title: 'No payments in this period', message: 'Payments received against credit show here.')
                : Column(
                    children: [
                      for (final p in r.receipts)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s8),
                          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('${p.receiptNumber} · ${p.party}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
                                    Text('${_day(p.receivedAt)}${(p.reference ?? '').isEmpty ? '' : ' · Ref ${p.reference}'}', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
                                  ],
                                ),
                              ),
                              _Pill(_methods[p.method] ?? p.method, _Tone.info),
                              const SizedBox(width: AppTheme.s12),
                              Text(formatPrice(p.amount), style: _tabular.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ],
    );
  }
}

class _Kpis extends StatelessWidget {
  final CreditRegister register;

  const _Kpis({required this.register});

  @override
  Widget build(BuildContext context) {
    final r = register;
    final methods = r.receivedByMethod.entries.map((e) => '${_methods[e.key] ?? e.key} ${formatPrice(e.value)}').join(' · ');
    final tiles = [
      _Kpi('BILLED ON CREDIT', r.creditGiven, 'Sales, not cash', AppTheme.border2),
      _Kpi('PAID SO FAR ON THESE', r.paidSoFar, r.creditGiven > 0 ? '${(r.paidSoFar / r.creditGiven * 100).round()}% of billed' : 'Nothing billed', AppTheme.border2),
      _Kpi('STILL OUTSTANDING', r.outstanding, r.outstanding > 0 ? 'Yet to be collected' : 'All collected', r.outstanding > 0 ? const Color(0xFFE2B33C) : AppTheme.border2),
      _Kpi('RECEIVED IN PERIOD', r.receivedInPeriod, methods.isEmpty ? 'Cash, incl. older bills' : methods, AppTheme.vacant),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth >= 900 ? 4 : (c.maxWidth >= 480 ? 2 : 1);
        final w = (c.maxWidth - AppTheme.s12 * (cols - 1)) / cols;
        return Wrap(spacing: AppTheme.s12, runSpacing: AppTheme.s12, children: [for (final t in tiles) SizedBox(width: w, child: t)]);
      },
    );
  }
}

class _Kpi extends StatelessWidget {
  final String label;
  final num value;
  final String sub;
  final Color edge;

  const _Kpi(this.label, this.value, this.sub, this.edge);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(AppTheme.s16),
    decoration: BoxDecoration(
      color: AppTheme.card,
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      border: Border(left: BorderSide(color: edge, width: 3), top: const BorderSide(color: AppTheme.border), right: const BorderSide(color: AppTheme.border), bottom: const BorderSide(color: AppTheme.border)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 4),
        Text(formatPrice(value), style: _tabular.copyWith(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 22, letterSpacing: -0.3)),
        const SizedBox(height: 2),
        Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
      ],
    ),
  );
}

class _RegParty extends StatelessWidget {
  final CreditRegisterParty p;

  const _RegParty({required this.p});

  @override
  Widget build(BuildContext context) {
    final pct = p.given > 0 ? (p.paid / p.given).clamp(0, 1).toDouble() : 0.0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s12),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
      child: Row(
        children: [
          _Avatar(p.party, size: 34),
          const SizedBox(width: AppTheme.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.party, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 4),
                SizedBox(width: 120, child: ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(value: pct, minHeight: 4, backgroundColor: AppTheme.paper, color: AppTheme.vacant))),
                const SizedBox(height: 3),
                Text('${formatPrice(p.paid)} of ${formatPrice(p.given)} paid', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
              ],
            ),
          ),
          Text(formatPrice(p.outstanding), style: _tabular.copyWith(color: p.outstanding > 0 ? AppTheme.heading : AppTheme.muted, fontWeight: FontWeight.w700, fontSize: 15)),
        ],
      ),
    );
  }
}

class _RegEntry extends StatelessWidget {
  final CreditRegisterEntry e;

  const _RegEntry({required this.e});

  @override
  Widget build(BuildContext context) {
    final (label, tone) = e.age == null
        ? ('Settled', _Tone.good)
        : e.age == 'current'
        ? ('Not due', _Tone.warn)
        : ('${_bands.firstWhere((b) => b.$1 == e.age).$2} late', _Tone.bad);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s12),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppTheme.border))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Bill ${e.billNumber} · ${e.party}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
                Text('${_sources[e.sourceType] ?? e.sourceType} · ${_day(e.billDate)} · due ${_day(e.dueDate)}', style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
                const SizedBox(height: 4),
                Text('Credit ${formatPrice(e.amount)} · paid ${formatPrice(e.paidAmount)}', style: _tabular.copyWith(color: AppTheme.muted, fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(width: AppTheme.s12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(formatPrice(e.outstanding), style: _tabular.copyWith(color: e.outstanding > 0 ? AppTheme.heading : AppTheme.muted, fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 4),
              _Pill(label, tone),
            ],
          ),
        ],
      ),
    );
  }
}
