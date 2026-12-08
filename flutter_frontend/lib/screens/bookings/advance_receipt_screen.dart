import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/booking.dart';
import '../../domain/models/draft.dart';
import '../../domain/models/invoice.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../../widgets/payment_row.dart';
import '../theme.dart';
import 'advance_receipt_pdf.dart';
import 'receipt_download.dart';

/// Advances against a stay — what has been taken, and taking more.
///
/// Opens straight onto the newest live receipt rather than a list, the same
/// way the web tape chart's own "Advance receipt" button does: most stays
/// hold exactly one, and it was likely raised seconds ago. A stay that took
/// its advance in two goes gets a small picker above the document; a stay
/// with none yet opens straight onto the form instead.
///
/// Returns true if anything here changed the booking's own figures — a
/// further advance taken or a receipt voided — so the caller knows to
/// reload it.
Future<bool?> openAdvanceReceiptScreen(BuildContext context, Booking booking) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => AdvanceReceiptScreen(booking: booking)),
  );
}

class AdvanceReceiptScreen extends ConsumerStatefulWidget {
  final Booking booking;

  const AdvanceReceiptScreen({super.key, required this.booking});

  @override
  ConsumerState<AdvanceReceiptScreen> createState() =>
      _AdvanceReceiptScreenState();
}

class _AdvanceReceiptScreenState extends ConsumerState<AdvanceReceiptScreen> {
  List<AdvanceReceipt>? _receipts;
  String? _loadError;
  AdvanceReceipt? _picked;
  bool _changed = false;

  bool _showTakeForm = false;
  final List<PaymentDraft> _lines = [PaymentDraft()];
  bool _taking = false;
  String? _takeError;

  bool _voiding = false;

  /// Which action is building the PDF, so only its own button spins.
  String? _busyAction;
  String? _pdfError;

  /// Same default stock as the web app's own paper picker — see
  /// [ReceiptPaperSize.defaultId].
  String _paperId = ReceiptPaperSize.defaultId;

  /// 'en' or 'mr', the web modal's language switch.
  String _lang = 'en';

  /// Print, download, share and WhatsApp all build the same file the same way and
  /// differ only in what they do with it once it exists — so the building,
  /// the busy state, and the one error message live here once.
  Future<void> _runPdfAction(String kind, Future<void> Function() action) async {
    setState(() {
      _busyAction = kind;
      _pdfError = null;
    });
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      // A refused send says why (no number on file, template not approved).
      setState(() => _pdfError = kind == 'whatsapp' ? apiErrorMessage(e) : 'Could not prepare the receipt PDF.');
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final receipts = await ref
          .read(billingUsecaseProvider)
          .advanceReceipts(widget.booking.id);
      if (!mounted) return;
      setState(() => _receipts = receipts);
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadError = 'Could not load advance receipts.');
    }
  }

  /// The newest issued one, unless the picker chose an earlier one — a void
  /// is never auto-picked, the same way the web modal never lands on one:
  /// it is not what anyone means by "show me the receipt".
  AdvanceReceipt? get _shown {
    if (_picked != null) return _picked;
    final list = _receipts;
    if (list == null) return null;
    for (final r in list) {
      if (r.status == 'ISSUED') return r;
    }
    return null;
  }

  num get _stayTotal => (widget.booking.totalPrice ?? 0).round();
  num get _alreadyHeld => widget.booking.advanceAmount ?? 0;
  num get _remaining {
    final r = _stayTotal - _alreadyHeld;
    return r < 0 ? 0 : r;
  }

  /// What the guest still owes: the stay and its unbilled services. [_remaining]
  /// stays room-only, as that is the most an advance may be.
  num get _stillToPay {
    final r = _stayTotal + widget.booking.servicesOpenTotal - _alreadyHeld;
    return r < 0 ? 0 : r;
  }

  bool get _canTakeMore =>
      widget.booking.status != 'CANCELLED' && _remaining > 0;

  num get _amount => sumPayments(_lines);

  Future<void> _take() async {
    final paid = _lines.where((l) => l.value > 0).toList();
    if (paid.isEmpty) return;
    final problem = paymentLinesError(paid);
    if (problem != null) {
      setState(() => _takeError = problem);
      return;
    }

    setState(() {
      _taking = true;
      _takeError = null;
    });
    try {
      final body = <String, dynamic>{
        'amountReceived': sumPayments(paid),
        if (paid.length == 1) 'paymentMethod': paid.first.method,
        if (paid.length == 1 &&
            needsPaymentReference(paid.first.method) &&
            paid.first.reference.trim().isNotEmpty)
          'paymentReference': paid.first.reference.trim(),
        if (paid.length > 1)
          'paymentLines': paid.map((l) => l.toJson()).toList(),
      };
      final receipt = await ref
          .read(billingUsecaseProvider)
          .issueAdvanceReceipt(widget.booking.id, body);
      if (!mounted) return;
      setState(() {
        _receipts = [receipt, ...?_receipts];
        _picked = receipt;
        _lines
          ..clear()
          ..add(PaymentDraft());
        _taking = false;
        _showTakeForm = false;
        _changed = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _taking = false;
        _takeError = 'Could not record this advance. Try again.';
      });
    }
  }

  Future<void> _void() async {
    final shown = _shown;
    if (shown == null) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _VoidReasonDialog(),
    );
    if (reason == null || reason.trim().isEmpty || !mounted) return;

    setState(() => _voiding = true);
    try {
      final voided = await ref
          .read(billingUsecaseProvider)
          .voidAdvanceReceipt(shown.id, reason.trim());
      if (!mounted) return;
      setState(() {
        _receipts = [
          for (final r in _receipts ?? const <AdvanceReceipt>[])
            r.id == voided.id ? voided : r,
        ];
        _picked = voided;
        _voiding = false;
        _changed = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _voiding = false);
      _say('Could not void the receipt. Try again.');
    }
  }

  void _say(String message, {SnackBarAction? action}) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), backgroundColor: AppTheme.heading, action: action),
  );

  @override
  Widget build(BuildContext context) {
    final b = widget.booking;
    final shown = _shown;
    final loaded = _receipts != null;
    final existing = shown != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(
          title: Text(
            existing
                                ? (shown.receiptNumber ?? 'Receipt')
                                : 'Advance receipt',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          actions: [
                      Padding(
                        padding: const EdgeInsets.only(right: AppTheme.s16),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.accent.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Room ${b.roomNumber ?? '—'}',
                              style: const TextStyle(
                                color: AppTheme.accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
        ),
        body: SafeArea(
          child: (!loaded && _loadError == null)
              ? const Center(child: CircularProgressIndicator())
              : _showTakeForm
              ? _takeForm()
              : _receiptView(shown, loaded),
        ),
      ),
    );
  }

  /// A wide window puts the controls on the left and the receipt beside them at
  /// the window's full height; anything narrower stacks the two and scrolls.
  Widget _receiptView(AdvanceReceipt? shown, bool loaded) {
    final header = _header(shown, loaded, shown != null);
    const gap = SizedBox(height: AppTheme.s12);

    return LayoutBuilder(
      builder: (context, box) {
        if (shown != null && box.maxWidth >= 900) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Padding(
                padding: const EdgeInsets.all(AppTheme.s16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 420,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [header, gap, _paperCard(), gap, _shareCard(shown)],
                        ),
                      ),
                    ),
                    const SizedBox(width: AppTheme.s16),
                    Expanded(child: _preview(shown)),
                  ],
                ),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppTheme.s16, 0, AppTheme.s16, AppTheme.s16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  if (shown != null) ...[
                    gap,
                    _paperCard(),
                    gap,
                    // PdfPreview needs a bounded height inside a scroll view.
                    SizedBox(height: MediaQuery.sizeOf(context).height * 0.55, child: _preview(shown)),
                    gap,
                    _shareCard(shown),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _paperCard() => NeuCard(
    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s4),
    child: Column(
      children: [
        _PaperPicker(value: _paperId, onChanged: (id) => setState(() => _paperId = id)),
        const SizedBox(height: AppTheme.s8),
        Row(
          children: [
            const Icon(Icons.translate_rounded, size: 16, color: AppTheme.muted),
            const SizedBox(width: 6),
            const Text('Language', style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(width: AppTheme.s8),
            Expanded(
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'en', label: Text('English')),
                  ButtonSegment(value: 'mr', label: Text('मराठी')),
                ],
                selected: {_lang},
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  selectedBackgroundColor: AppTheme.accent,
                  selectedForegroundColor: Colors.white,
                ),
                onSelectionChanged: (v) => setState(() => _lang = v.first),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTheme.s8),
      ],
    ),
  );

  Widget _preview(AdvanceReceipt shown) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: AppTheme.card,
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      border: Border.all(color: AppTheme.border),
      boxShadow: AppTheme.subtle,
    ),
    child: PdfPreview(
      key: ValueKey('${shown.id}-$_paperId-$_lang'),
      build: (format) => AdvanceReceiptPdf.build(shown, paperId: _paperId, lang: _lang),
      // Left to itself the page fills the width, which blows a small receipt
      // up to poster size on a desktop.
      maxPageWidth: 560,
      // The preview picks its resolution from this width. Unset, it assumes A4
      // and draws an A6 slip at half the pixels it is shown at: blurred.
      initialPageFormat: ReceiptPaperSize.byId(_paperId).format,
      canChangePageFormat: false,
      canChangeOrientation: false,
      canDebug: false,
      // The share card carries print/share; this widget's own bar would offer
      // them a second time.
      useActions: false,
      pdfFileName: '${shown.receiptNumber ?? shown.id}.pdf',
    ),
  );

  Widget _button(String kind, IconData icon, String label, Future<void> Function() action, {bool filled = false, Color? tint}) =>
      Expanded(
        child: _ReceiptActionButton(
          icon: icon,
          label: label,
          filled: filled,
          tint: tint,
          busy: _busyAction == kind,
          // One at a time; the others wait without pretending to work.
          onPressed: _busyAction == null ? () => _runPdfAction(kind, action) : null,
        ),
      );

  Future<void> _downloadReceipt(AdvanceReceipt shown) async {
    final where = await AdvanceReceiptPdf.download(shown, paperId: _paperId, lang: _lang);
    if (!mounted) return;
    _say(
      'PDF saved.',
      action: canOpenSavedFile
          ? SnackBarAction(label: 'Open', textColor: Colors.white, onPressed: () => openSavedFile(where, 'receipt.pdf'))
          : null,
    );
  }

  /// The server texts the guest a link to this PDF, as the web does.
  Future<void> _sendOnWhatsApp(AdvanceReceipt shown) async {
    final bytes = await AdvanceReceiptPdf.build(shown, paperId: _paperId, lang: _lang);
    final name = (shown.receiptNumber ?? '${shown.id}').replaceAll(RegExp(r'[\\/]'), '-');
    final result = await ref.read(billingUsecaseProvider).shareAdvanceReceiptWhatsApp(shown.id, bytes, '$name.pdf');
    if (mounted) _say('Receipt sent on WhatsApp to ${result.phone}.');
  }

  Widget _shareCard(AdvanceReceipt shown) => NeuCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.ios_share_rounded, size: 15, color: AppTheme.muted),
            SizedBox(width: 6),
            Text('Share this receipt', style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: AppTheme.s12),
        Row(
          children: [
            _button('download', Icons.download_rounded, 'Download', () => _downloadReceipt(shown), filled: true),
            const SizedBox(width: AppTheme.s8),
            _button('print', Icons.print_rounded, 'Print', () => AdvanceReceiptPdf.print(shown, paperId: _paperId, lang: _lang)),
          ],
        ),
        const SizedBox(height: AppTheme.s8),
        Row(
          children: [
            _button('share', Icons.share_rounded, 'Share', () => AdvanceReceiptPdf.share(shown, paperId: _paperId, lang: _lang)),
            const SizedBox(width: AppTheme.s8),
            _button('whatsapp', Icons.chat_rounded, 'WhatsApp', () => _sendOnWhatsApp(shown), tint: const Color(0xFF128C7E)),
          ],
        ),
        if (_pdfError != null) ...[
          const SizedBox(height: AppTheme.s8),
          Text(_pdfError!, style: const TextStyle(color: AppTheme.danger, fontSize: 12)),
        ],
      ],
    ),
  );

  Widget _header(AdvanceReceipt? shown, bool loaded, bool existing) {
    final b = widget.booking;
    final paidInFull = loaded && _stillToPay <= 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NeuCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.person_rounded,
                      color: AppTheme.accent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          b.guestName ?? 'Guest',
                          style: const TextStyle(
                            color: AppTheme.heading,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Stay total ${formatPrice(_stayTotal)}'
                          '${widget.booking.servicesOpenTotal > 0 ? ' · Services ${formatPrice(widget.booking.servicesOpenTotal)}' : ''}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (loaded) _StatusPill(paidInFull: paidInFull),
                ],
              ),
              const SizedBox(height: AppTheme.s16),
              Row(
                children: [
                  Expanded(
                    child: _MoneyStat(
                      label: 'Advance held',
                      value: _alreadyHeld,
                      color: AppTheme.vacant,
                      icon: Icons.savings_rounded,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: _MoneyStat(
                      label: paidInFull ? 'Balance' : 'Still to pay',
                      value: _stillToPay,
                      color: paidInFull ? AppTheme.muted : AppTheme.draft,
                      icon: paidInFull
                          ? Icons.check_circle_rounded
                          : Icons.hourglass_bottom_rounded,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Outside the "no receipt" branch on purpose — a stay whose advance
        // arrived in two goes still has to be able to reach the first
        // receipt again.
        if (loaded && (_receipts?.length ?? 0) > 1) ...[
          const SizedBox(height: AppTheme.s12),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final r in _receipts!)
                  Padding(
                    padding: const EdgeInsets.only(right: AppTheme.s8),
                    child: _ReceiptChip(
                      receipt: r,
                      active: r.id == shown?.id,
                      onTap: () => setState(() {
                        _picked = r;
                        _showTakeForm = false;
                      }),
                    ),
                  ),
              ],
            ),
          ),
        ],

        if (loaded && shown == null) ...[
          const SizedBox(height: AppTheme.s12),
          Text(
            _alreadyHeld > 0
                ? '${formatPrice(_alreadyHeld)} is recorded against this stay but has no receipt.'
                : 'No advance has been taken against this stay yet.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],

        if (shown != null && shown.isVoid) ...[
          const SizedBox(height: AppTheme.s12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.danger.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              'Void — ${shown.voidReason ?? 'No reason recorded.'}',
              style: const TextStyle(color: AppTheme.danger, fontSize: 12),
            ),
          ),
        ],

        if (_loadError != null) ...[
          const SizedBox(height: AppTheme.s12),
          Text(
            _loadError!,
            style: const TextStyle(color: AppTheme.danger, fontSize: 13),
          ),
        ],

        const SizedBox(height: AppTheme.s12),

        // Take another advance / Done / Void, wrapped onto a second line on
        // a narrow phone rather than being forced to share one with the
        // three icons above.
        Wrap(
          spacing: AppTheme.s8,
          runSpacing: AppTheme.s8,
          children: [
            if (_canTakeMore)
              NeuButton(
                onPressed: () => setState(() => _showTakeForm = true),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_circle_outline_rounded,
                      size: 16,
                      color: AppTheme.accent,
                    ),
                    SizedBox(width: 6),
                    Text('Take another advance'),
                  ],
                ),
              ),
            NeuButton(
              primary: true,
              onPressed: () => Navigator.of(context).pop(_changed),
              child: const Text('Done'),
            ),
            if (shown != null && !shown.isVoid)
              TextButton.icon(
                onPressed: _voiding ? null : _void,
                style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
                icon: const Icon(Icons.block_rounded, size: 16),
                label: Text(_voiding ? 'Voiding…' : 'Void this receipt'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _takeForm() {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: AppTheme.formMaxWidth(context)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s12,
            0,
            AppTheme.s12,
            AppTheme.s16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NeuCard(
                radius: AppTheme.rLarge,
                shadow: AppTheme.elevated,
                padding: const EdgeInsets.all(AppTheme.s12 + 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [AppTheme.accent, Color(0xFF10499A)],
                            ),
                            shape: BoxShape.circle,
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x2A1457AD),
                                offset: Offset(0, 2),
                                blurRadius: 5,
                              ),
                            ],
                          ),
                          child: const Icon(Icons.payments_rounded, color: Colors.white, size: 14),
                        ),
                        const SizedBox(width: AppTheme.s12),
                        Text(
                          'ADVANCE RECEIVED NOW',
                          style: const TextStyle(
                            color: AppTheme.heading,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.s4),
                    Text(
                      'Up to ${formatPrice(_remaining)} still to pay.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: AppTheme.s12),
                    for (var i = 0; i < _lines.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppTheme.s8),
                        child: PaymentRow(
                          key: ValueKey(_lines[i]),
                          line: _lines[i],
                          onRemove: _lines.length == 1
                              ? null
                              : () => setState(() => _lines.removeAt(i)),
                          onChanged: () => setState(() {}),
                        ),
                      ),
                    if (_lines.length < 5)
                      GestureDetector(
                        onTap: () => setState(() => _lines.add(PaymentDraft())),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: AppTheme.s8),
                          decoration: BoxDecoration(
                            color: AppTheme.accent.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppTheme.accent.withValues(alpha: 0.3)),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_rounded, color: AppTheme.accent, size: 16),
                              SizedBox(width: 4),
                              Text(
                                'Add another payment',
                                style: TextStyle(color: AppTheme.accent, fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: AppTheme.s12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(AppTheme.rMedium),
                        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.18)),
                      ),
                      child: Row(
                        children: [
                          const Text(
                            'Amount',
                            style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w400),
                          ),
                          const Spacer(),
                          Text(
                            formatPrice(_amount),
                            style: const TextStyle(color: AppTheme.accent, fontWeight: FontWeight.w700, fontSize: 17),
                          ),
                        ],
                      ),
                    ),
                    if (_takeError != null) ...[
                      const SizedBox(height: AppTheme.s8),
                      Text(
                        _takeError!,
                        style: const TextStyle(color: AppTheme.danger, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s12),
              Row(
                children: [
                  Expanded(
                    child: NeuButton(
                      onPressed: _taking
                          ? null
                          : () => setState(() => _showTakeForm = false),
                      padding: const EdgeInsets.symmetric(vertical: AppTheme.s12),
                      child: const Text('Back'),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    flex: 2,
                    child: NeuButton(
                      primary: true,
                      padding: const EdgeInsets.symmetric(vertical: AppTheme.s12),
                      onPressed: (_taking || _amount <= 0) ? null : _take,
                      child: Text(
                        _taking ? 'Recording…' : 'Record & print receipt',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Paid in full" in the vacant green, "₹X left" in the same amber the tape
/// chart marks a draft with — so the state of the money reads at a glance
/// without parsing a sentence.
class _StatusPill extends StatelessWidget {
  final bool paidInFull;

  const _StatusPill({required this.paidInFull});

  @override
  Widget build(BuildContext context) {
    final color = paidInFull ? AppTheme.vacant : AppTheme.draft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            paidInFull ? Icons.check_circle_rounded : Icons.pending_rounded,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            paidInFull ? 'Paid in full' : 'Part paid',
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// One of the two money figures under the guest's name — what has been
/// taken, and what is left — each in its own tinted tile so the two never
/// have to be told apart by reading the label first.
class _MoneyStat extends StatelessWidget {
  final String label;
  final num value;
  final Color color;
  final IconData icon;

  const _MoneyStat({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTheme.s12,
        vertical: AppTheme.s8,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            formatPrice(value),
            style: const TextStyle(
              color: AppTheme.heading,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// One of the two ways to hand the receipt off the phone — a full-width
/// pill button with icon and label side by side, the primary ([filled])
/// action reading as an accent-filled call to action and the other as its
/// quieter outlined companion, so the pair reads as one deliberate choice
/// rather than two small icon taps guessed at by their glyph alone.
class _ReceiptActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool busy;
  final bool filled;
  final VoidCallback? onPressed;

  /// Colour of an outlined button's border, icon and label.
  final Color? tint;

  const _ReceiptActionButton({
    required this.icon,
    required this.label,
    required this.busy,
    required this.onPressed,
    this.filled = false,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AppTheme.accent : AppTheme.card,
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        onTap: onPressed,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.rMedium),
            border: filled ? null : Border.all(color: tint ?? AppTheme.border),
            boxShadow: filled
                ? [
                    BoxShadow(
                      color: AppTheme.accent.withValues(alpha: 0.28),
                      offset: const Offset(0, 6),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: filled ? Colors.white : (tint ?? AppTheme.accent),
                  ),
                )
              else
                Icon(
                  icon,
                  size: 16,
                  color: filled ? Colors.white : (tint ?? AppTheme.accent),
                ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(
                    color: filled ? Colors.white : (tint ?? AppTheme.heading),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same "Paper" dropdown the web modal offers above its receipt — Print
/// and the download have to agree about the sheet, which is why one choice
/// governs both here too.
class _PaperPicker extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;

  const _PaperPicker({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.description_outlined, size: 16, color: AppTheme.muted),
        const SizedBox(width: 6),
        const Text(
          'Paper',
          style: TextStyle(
            color: AppTheme.muted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: AppTheme.s8),
        Expanded(
          child: NeuPressed(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: value,
                isExpanded: true,
                dropdownColor: AppTheme.bg,
                style: const TextStyle(color: AppTheme.heading, fontSize: 13),
                items: [
                  for (final p in ReceiptPaperSize.all)
                    DropdownMenuItem(
                      value: p.id,
                      child: Text('${p.label} — ${p.hint}'),
                    ),
                ],
                onChanged: (id) {
                  if (id != null) onChanged(id);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReceiptChip extends StatelessWidget {
  final AdvanceReceipt receipt;
  final bool active;
  final VoidCallback onTap;

  const _ReceiptChip({
    required this.receipt,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppTheme.accent : AppTheme.card,
          border: Border.all(color: active ? AppTheme.accent : AppTheme.border),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '${receipt.receiptNumber ?? '#${receipt.id}'}'
          '${receipt.isVoid ? ' · void' : ''} · ${formatPrice(receipt.amountReceived)}',
          style: TextStyle(
            color: active ? Colors.white : AppTheme.text,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _VoidReasonDialog extends StatefulWidget {
  const _VoidReasonDialog();

  @override
  State<_VoidReasonDialog> createState() => _VoidReasonDialogState();
}

class _VoidReasonDialogState extends State<_VoidReasonDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.bg,
      title: const Text(
        'Void this receipt?',
        style: TextStyle(color: AppTheme.heading),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The advance comes back off the booking, so the balance at '
            'checkout is the full amount again. Say why.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppTheme.s16),
          NeuField(controller: _reason, label: 'Reason'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Keep it'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _reason.text),
          child: const Text('Void receipt'),
        ),
      ],
    );
  }
}
