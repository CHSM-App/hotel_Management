import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/credit.dart';
import '../presentation/providers/view_model_provider.dart';
import '../screens/theme.dart';
import 'format.dart';

/// A returning customer who still owes money from earlier bills: said at the moment of booking, once the
/// mobile number is complete, so the desk can raise it before taking on more. Nothing is shown for a number
/// with no credit account or with nothing outstanding; quiet if the lookup fails.
class PendingCreditNotice extends ConsumerStatefulWidget {
  final String phone;

  const PendingCreditNotice({super.key, required this.phone});

  @override
  ConsumerState<PendingCreditNotice> createState() => _PendingCreditNoticeState();
}

class _PendingCreditNoticeState extends ConsumerState<PendingCreditNotice> {
  String _checked = '';
  CreditParty? _party;

  static String _last10(String s) {
    final d = s.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(covariant PendingCreditNotice old) {
    super.didUpdateWidget(old);
    _check();
  }

  Future<void> _check() async {
    final p = _last10(widget.phone);
    if (p == _checked) return;
    _checked = p;
    if (p.length != 10) {
      if (_party != null) setState(() => _party = null);
      return;
    }
    final found = await ref.read(creditViewModelProvider.notifier).search(p);
    if (!mounted || _checked != p) return;
    CreditParty? hit;
    for (final r in found) {
      if (_last10(r.phone ?? '') == p) {
        hit = r;
        break;
      }
    }
    setState(() => _party = hit);
  }

  @override
  Widget build(BuildContext context) {
    final p = _party;
    if (p == null || p.outstanding <= 0) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppTheme.s8),
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E6),
        border: Border.all(color: const Color(0xFFF0D28A)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Pending credit: ${formatPrice(p.outstanding)}', style: const TextStyle(color: Color(0xFF5A3F04), fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 2),
          Text(
            '${p.name} still owes this from earlier bills${p.overdue > 0 ? ', ${formatPrice(p.overdue)} of it overdue' : ''}. Ask for it before taking this booking.',
            style: const TextStyle(color: Color(0xFF6B4E08), fontSize: 13),
          ),
        ],
      ),
    );
  }
}
