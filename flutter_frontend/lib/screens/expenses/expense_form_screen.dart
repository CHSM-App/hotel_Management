import 'dart:typed_data';

import 'package:dio/dio.dart' as dio;
import 'package:flutter/material.dart';
import '../../widgets/compact_date_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/network/api_error_message.dart';
import '../../domain/models/asset.dart' show Vendor;
import '../../domain/models/expense.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../widgets/attachment_field.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../bookings/id_proof_viewer_screen.dart';
import '../rooms/room_form_pieces.dart';
import '../theme.dart';
import 'expense_combo_fields.dart';

// Full option set for the payment-status dropdown — kPaymentStatusLabel
// (domain/models/expense.dart) deliberately omits PAID since it's only used
// for the "Partially paid"/"Pending" tags shown elsewhere.
const _paymentStatusOptionLabel = {'PAID': 'Paid in full', 'PARTIAL': 'Partially paid', 'PENDING': 'Pending'};

/// Log, view or edit a spend. Mirrors the expense form/detail modal in
/// ExpensesPanel.jsx: a row tap opens read-only first ([viewMode]), with an
/// "Edit details" action to switch the same screen into the editable form.
Future<void> showExpenseFormSheet(BuildContext context, {Expense? expense, bool viewMode = false}) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => ExpenseFormScreen(expense: expense, viewMode: viewMode)),
  );
}

/// "Log this month" — opens this same form pre-filled from a recurring
/// template (category, title, due date), amount left blank for the desk to
/// type. Submitting posts to /expenses/recurring/:id/log instead of the
/// plain create endpoint — mirrors openOccurrenceForm in ExpensesPanel.jsx.
Future<void> showLogOccurrenceFormSheet(BuildContext context, {required RecurringTemplate template}) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => ExpenseFormScreen(loggingTemplate: template)),
  );
}

class ExpenseFormScreen extends ConsumerStatefulWidget {
  final Expense? expense;
  final bool viewMode;
  final RecurringTemplate? loggingTemplate;
  const ExpenseFormScreen({super.key, this.expense, this.viewMode = false, this.loggingTemplate});

  @override
  ConsumerState<ExpenseFormScreen> createState() => _ExpenseFormScreenState();
}

class _ExpenseFormScreenState extends ConsumerState<ExpenseFormScreen> {
  bool get _isEdit => widget.expense != null;
  bool get _isLogging => widget.loggingTemplate != null;
  // Always false for a brand-new expense — nothing to view yet. "Edit
  // details" flips this off to turn the same screen into the form.
  late bool _viewMode = widget.viewMode && _isEdit;

  late final _category = TextEditingController(text: widget.expense?.categoryName ?? widget.loggingTemplate?.categoryName ?? '');
  late final _vendor = TextEditingController(text: widget.expense?.vendorName ?? '');
  late final _vendorContact = TextEditingController();
  late final _vendorPhone = TextEditingController();
  late final _vendorAltPhone = TextEditingController();
  late final _vendorEmail = TextEditingController();
  late final _vendorSpecialty = TextEditingController();
  // The vendor taken from the suggestions (or already on the expense).
  Vendor? _picked;
  String _paymentMethod = 'CASH';
  String _paymentStatus = 'PAID';
  late final _amountPaid = TextEditingController();
  late final _referenceNumber = TextEditingController();
  late final _title = TextEditingController(text: widget.expense?.title ?? widget.loggingTemplate?.title ?? '');
  late final _description = TextEditingController(text: widget.expense?.description ?? '');
  late final _amount = TextEditingController(text: widget.expense?.amount == null ? '' : widget.expense!.amount.toString());
  late final _expenseDate = TextEditingController(
    text: widget.expense?.expenseDate.split('T').first ??
        (widget.loggingTemplate == null ? null : occurrenceDate(widget.loggingTemplate!.nextDueDate, _isoToday())) ??
        _isoToday(),
  );
  XFile? _billPhoto;
  String? _error;
  // Set once Save is first pressed — before that, an empty required field
  // shouldn't shout at someone who hasn't gotten to it yet. Mirrors the same
  // flag in InventoryPanel's material form.
  bool _submitAttempted = false;

  String? get _titleError =>
      (_submitAttempted && _title.text.trim().isEmpty) ? 'Give this expense a title.' : null;
  String? get _categoryError =>
      (_submitAttempted && _category.text.trim().isEmpty) ? 'Enter or choose a category.' : null;
  String? get _amountError {
    if (!_submitAttempted) return null;
    final amount = num.tryParse(_amount.text.trim());
    return (amount == null || amount < 0) ? 'Enter a valid amount.' : null;
  }

  String? get _dateError {
    if (!_submitAttempted) return null;
    final date = _expenseDate.text.trim();
    if (date.isEmpty) return 'Enter the expense date.';
    return date.compareTo(_isoToday()) > 0 ? 'Expense date cannot be in the future.' : null;
  }

  String? _mobileError(TextEditingController c) =>
      (_submitAttempted && c.text.isNotEmpty && !RegExp(r'^[6-9]\d{9}$').hasMatch(c.text))
          ? 'Enter a valid 10-digit mobile number.'
          : null;

  void _fillVendor(Vendor v) {
    _picked = v;
    _vendorContact.text = v.contactPerson;
    _vendorPhone.text = v.phone;
    _vendorAltPhone.text = v.altPhone;
    _vendorEmail.text = v.email;
    _vendorSpecialty.text = v.specialty;
    setState(() {});
  }

  void _onVendorChanged() {
    // Typing over a picked vendor must not hand their details to a new one.
    if (_picked != null && _vendor.text != _picked!.name) {
      _picked = null;
      for (final c in [_vendorContact, _vendorPhone, _vendorAltPhone, _vendorEmail, _vendorSpecialty]) {
        c.clear();
      }
    }
    setState(() {});
  }

  Future<void> _loadCatalogue() async {
    await ref.read(expensesViewModelProvider.notifier).loadCatalogue();
    final id = widget.expense?.vendorId;
    if (!mounted || id == null) return;
    for (final v in ref.read(expensesViewModelProvider).vendors) {
      if (v.id == id && _vendor.text == v.name) return _fillVendor(v);
    }
  }

  // Keyed so a failed Save can scroll straight to whichever required field
  // is empty — this form runs long enough that an error message left where
  // it was typed can sit off-screen, unseen, while the person keeps
  // re-pressing Save. Mirrors focusFirstError in ExpensesPanel.jsx, adapted
  // for a scrollable page instead of a modal.
  final _titleFieldKey = GlobalKey();
  final _categoryFieldKey = GlobalKey();
  final _amountFieldKey = GlobalKey();
  final _dateFieldKey = GlobalKey();
  final _titleFocus = FocusNode();
  final _amountFocus = FocusNode();

  void _scrollToFirstError() {
    GlobalKey? key;
    FocusNode? focus;
    if (_titleError != null) {
      key = _titleFieldKey;
      focus = _titleFocus;
    } else if (_categoryError != null) {
      key = _categoryFieldKey;
    } else if (_amountError != null) {
      key = _amountFieldKey;
      focus = _amountFocus;
    } else if (_dateError != null) {
      key = _dateFieldKey;
    }
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key!.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), curve: Curves.easeOut, alignment: 0.15);
      }
      focus?.requestFocus();
    });
  }

  // ── Payments — mirrors the "Payments" section in ExpensesPanel.jsx. Only
  // meaningful once the expense exists; kept as running local state updated
  // from every add/delete response rather than re-fetching the expense.
  List<ExpensePayment> _payments = [];
  bool _loadingPayments = false;
  num _currentAmountPaid = 0;
  final _newPaymentAmount = TextEditingController();
  String _newPaymentMethod = 'CASH';
  late final _newPaymentDate = TextEditingController(text: _isoToday());
  final _newPaymentReference = TextEditingController();
  bool _addingPayment = false;
  String? _paymentError;

  static String _isoToday() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _paymentMethod = widget.expense?.paymentMethod ?? 'CASH';
    _paymentStatus = widget.expense?.paymentStatus ?? 'PAID';
    _currentAmountPaid = widget.expense?.amountPaid ?? 0;
    if (widget.expense?.amountPaid != null) {
      _amountPaid.text = widget.expense!.amountPaid.toString();
    }
    Future.microtask(_loadCatalogue);
    _vendor.addListener(_onVendorChanged);
    _title.addListener(_onCategoryChanged);
    if (_isEdit) _loadPayments();
    // CategoryComboField has no onChanged of its own — its error only clears
    // live (rather than waiting for the next Save press) if this screen
    // rebuilds when the shared controller's text changes.
    _category.addListener(_onCategoryChanged);
  }

  void _onCategoryChanged() {
    if (_submitAttempted) setState(() {});
  }

  Future<void> _loadPayments() async {
    setState(() => _loadingPayments = true);
    final payments = await ref.read(expensesViewModelProvider.notifier).loadPayments(widget.expense!.id);
    if (!mounted) return;
    setState(() {
      _payments = payments;
      _loadingPayments = false;
    });
  }

  @override
  void dispose() {
    _category.removeListener(_onCategoryChanged);
    _category.dispose();
    _vendor.dispose();
    _vendorContact.dispose();
    _vendorPhone.dispose();
    _vendorAltPhone.dispose();
    _vendorEmail.dispose();
    _vendorSpecialty.dispose();
    _amountPaid.dispose();
    _referenceNumber.dispose();
    _title.dispose();
    _description.dispose();
    _amount.dispose();
    _expenseDate.dispose();
    _newPaymentAmount.dispose();
    _newPaymentDate.dispose();
    _newPaymentReference.dispose();
    _titleFocus.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  Future<void> _pickDate() => _pickDateInto(_expenseDate);

  Future<void> _pickDateInto(TextEditingController controller) async {
    final now = DateTime.now();
    final initial = DateTime.tryParse(controller.text) ?? now;
    final picked = await showAppDatePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
      initialDate: initial.isAfter(now) ? now : initial,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(primary: AppTheme.accent, onPrimary: Colors.white, surface: AppTheme.bg, onSurface: AppTheme.heading),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    setState(() {
      controller.text = '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    });
  }

  num get _remaining => (num.tryParse(_amount.text.trim()) ?? 0) - _currentAmountPaid;

  /// Logs a new payment against the already-saved expense — mirrors
  /// handleAddPayment in ExpensesPanel.jsx.
  Future<void> _addPayment() async {
    setState(() => _paymentError = null);
    final amount = num.tryParse(_newPaymentAmount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _paymentError = 'Enter a valid amount.');
      return;
    }
    if (_newPaymentDate.text.trim().isEmpty) {
      setState(() => _paymentError = 'Enter when this was paid.');
      return;
    }

    setState(() => _addingPayment = true);
    final expense = await ref.read(expensesViewModelProvider.notifier).addPayment(widget.expense!.id, {
      'amount': amount.toString(),
      'paymentMethod': _newPaymentMethod,
      'referenceNumber': _newPaymentReference.text.trim(),
      'paidDate': _newPaymentDate.text.trim(),
    });
    if (!mounted) return;
    if (expense == null) {
      setState(() {
        _addingPayment = false;
        _paymentError = ref.read(expensesViewModelProvider).error ?? 'Could not add that payment.';
      });
      return;
    }
    _newPaymentAmount.clear();
    _newPaymentReference.clear();
    _newPaymentDate.text = _isoToday();
    setState(() {
      _addingPayment = false;
      _currentAmountPaid = expense.amountPaid ?? 0;
      _paymentStatus = expense.paymentStatus;
    });
    await _loadPayments();
  }

  Future<void> _deletePayment(ExpensePayment payment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTheme.bg,
        title: const Text('Remove this payment?', style: TextStyle(color: AppTheme.heading)),
        content: Text('${formatPrice(payment.amount)} · ${kPaymentMethodLabel[payment.paymentMethod] ?? payment.paymentMethod}', style: const TextStyle(color: AppTheme.text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove', style: TextStyle(color: AppTheme.danger))),
        ],
      ),
    );
    if (confirmed != true) return;
    final expense = await ref.read(expensesViewModelProvider.notifier).deletePayment(widget.expense!.id, payment.id);
    if (!mounted || expense == null) return;
    setState(() {
      _currentAmountPaid = expense.amountPaid ?? 0;
      _paymentStatus = expense.paymentStatus;
    });
    await _loadPayments();
  }

  void _viewBill(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => IdProofViewerScreen(
          title: 'Receipt · ${widget.expense!.title}',
          load: () async {
            final res = await ref.read(expensesViewModelProvider.notifier).usecase.expenseBill(widget.expense!.id);
            return (Uint8List.fromList(res.data!), res.headers.value('content-type'));
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(expensesViewModelProvider);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: Text(
          _isEdit ? 'Edit expense' : (_isLogging ? 'Log this month' : 'Log an expense'),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        ),
      ),
      // Pinned, so Save is reachable without scrolling to the end of a long form.
      bottomNavigationBar: _viewMode
          ? null
          : _SaveBar(
              label: _isEdit ? 'Save changes' : (_isLogging ? 'Log this occurrence' : 'Log expense'),
              submitting: state.submitting,
              onSave: _submit,
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            // The form takes two columns on a desktop; the read-only summary stays narrow.
            constraints: BoxConstraints(maxWidth: _viewMode ? 640 : _kFormWidth),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppTheme.s16, AppTheme.s16, AppTheme.s16, AppTheme.s32),
              children: [
            if (_viewMode) ...[
              // Read-only summary — a row tap lands here first, not in the
              // editable form. "Edit details" below switches this same
              // screen into the form. Mirrors the hero + facts layout of
              // AssetDetailScreen: a big headline amount up top, then the
              // rest as compact label/value rows in their own card.
              if (_error != null) ...[
                _ErrorBanner(_error!),
                const SizedBox(height: AppTheme.s12),
              ],
              _ExpenseHeroCard(expense: widget.expense!),
              const SizedBox(height: AppTheme.s8),
              Row(
                children: [
                  Expanded(
                    child: _FactTile(
                      icon: Icons.event_rounded,
                      label: 'Date',
                      value: formatIsoDate(widget.expense!.expenseDate),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Expanded(
                    child: _FactTile(
                      icon: Icons.account_balance_wallet_rounded,
                      label: widget.expense!.paymentStatus == 'PENDING' ? 'Status' : 'Paid via',
                      value: widget.expense!.paymentStatus == 'PENDING'
                          ? (kPaymentStatusLabel[widget.expense!.paymentStatus] ?? 'Pending')
                          : (kPaymentMethodLabel[widget.expense!.paymentMethod] ?? widget.expense!.paymentMethod),
                    ),
                  ),
                ],
              ),
              if (widget.expense!.description.isNotEmpty) ...[
                const SizedBox(height: AppTheme.s8),
                NeuCard(
                  padding: const EdgeInsets.all(AppTheme.s12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.notes_rounded, size: 16, color: AppTheme.muted),
                      const SizedBox(width: AppTheme.s8),
                      Expanded(
                        child: Text(widget.expense!.description, style: const TextStyle(color: AppTheme.text, fontSize: 13, height: 1.35)),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppTheme.s8),
              InkWell(
                onTap: widget.expense!.hasBillDocument ? () => _viewBill(context) : null,
                borderRadius: BorderRadius.circular(AppTheme.rMedium),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 10),
                  decoration: BoxDecoration(
                    color: widget.expense!.hasBillDocument ? AppTheme.accent.withValues(alpha: 0.06) : AppTheme.card,
                    borderRadius: BorderRadius.circular(AppTheme.rMedium),
                    border: Border.all(color: widget.expense!.hasBillDocument ? AppTheme.accent.withValues(alpha: 0.3) : AppTheme.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.receipt_long_rounded,
                        size: 18,
                        color: widget.expense!.hasBillDocument ? AppTheme.accent : AppTheme.muted,
                      ),
                      const SizedBox(width: AppTheme.s8),
                      Expanded(
                        child: Text(
                          widget.expense!.hasBillDocument ? 'View receipt' : 'No receipt uploaded',
                          style: TextStyle(
                            color: widget.expense!.hasBillDocument ? AppTheme.accent : AppTheme.muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (widget.expense!.hasBillDocument) const Icon(Icons.chevron_right_rounded, size: 18, color: AppTheme.accent),
                    ],
                  ),
                ),
              ),
            ] else ...[
              if (_error != null) ...[
                _ErrorBanner(_error!),
                const SizedBox(height: AppTheme.s12),
              ],
              _FormColumns(
                left: [
                  NeuCard(
                radius: AppTheme.rLarge,
                shadow: AppTheme.elevated,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionLabel('What was this for', number: 1, icon: Icons.receipt_rounded),
                    const SizedBox(height: AppTheme.s12),
                    ExpenseTitleField(
                      key: _titleFieldKey,
                      controller: _title,
                      focusNode: _titleFocus,
                      errorText: _titleError,
                    ),
                    const SizedBox(height: AppTheme.s12),
                    CategoryComboField(
                      key: _categoryFieldKey,
                      controller: _category,
                      options: {...state.categories.map((c) => c.name), ...kSuggestedExpenseCategories}.where((c) => c != kSalaryCategory).toList()..sort(),
                      errorText: _categoryError,
                    ),
                    if (_categoryError == null)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text('Pick one or type a new one.', style: TextStyle(color: AppTheme.muted, fontSize: 12)),
                      ),
                  ],
                ),
              ),
                  NeuCard(
                radius: AppTheme.rLarge,
                shadow: AppTheme.elevated,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionLabel('Vendor', number: 2, icon: Icons.storefront_rounded),
                    const SizedBox(height: AppTheme.s12),
                    _Pair(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          VendorComboField(controller: _vendor, vendors: state.vendors, label: 'Vendor', onPick: _fillVendor),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _picked != null
                                  ? 'Existing vendor — details are theirs on file.'
                                  : _vendor.text.trim().isEmpty
                                      ? 'Search by name or phone, or type a new vendor.'
                                      : state.vendors.any((v) => v.name.toLowerCase() == _vendor.text.trim().toLowerCase())
                                          ? 'Existing vendor.'
                                          : 'No match — this will be added as a new vendor.',
                              style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      NeuField(dense: true, controller: _vendorContact, label: 'Contact person', forceCapitalizeWords: true),
                    ),
                    const SizedBox(height: AppTheme.s12),
                    _Pair(
                      NeuField(
                        dense: true,
                        controller: _vendorPhone,
                        label: 'Phone',
                        hint: '10-digit mobile',
                        keyboardType: TextInputType.phone,
                        errorText: _mobileError(_vendorPhone),
                        onChanged: (_) => setState(() {}),
                      ),
                      NeuField(
                        dense: true,
                        controller: _vendorAltPhone,
                        label: 'Alternate phone',
                        hint: 'Optional',
                        keyboardType: TextInputType.phone,
                        errorText: _mobileError(_vendorAltPhone),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(height: AppTheme.s12),
                    _Pair(
                      NeuField(dense: true, controller: _vendorEmail, label: 'Email', keyboardType: TextInputType.emailAddress),
                      NeuField(dense: true, controller: _vendorSpecialty, label: 'Specialty', hint: 'AC service, Electrical…'),
                    ),
                  ],
                ),
              ),
                ],
                right: [
                  NeuCard(
                radius: AppTheme.rLarge,
                shadow: AppTheme.elevated,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionLabel('Amount & payment', number: 3, icon: Icons.payments_rounded),
                    const SizedBox(height: AppTheme.s12),
                    _Pair(
                      NeuField(
                        dense: true,
                        key: _amountFieldKey,
                        controller: _amount,
                        label: 'Amount (₹)',
                        keyboardType: TextInputType.number,
                        required: true,
                        errorText: _amountError,
                        focusNode: _amountFocus,
                        onChanged: (_) => setState(() {}),
                      ),
                      NeuField(
                        dense: true,
                        key: _dateFieldKey,
                        controller: _expenseDate,
                        label: 'Date',
                        readOnly: true,
                        onTap: _pickDate,
                        required: true,
                        errorText: _dateError,
                      ),
                    ),
                    // Status/method/reference/amountPaid only make sense
                    // while logging a new expense — mirrors ExpensesPanel.jsx,
                    // where editing an existing one hides these in favour of
                    // the Payments section below (payment_method/status/
                    // amount_paid are never edited directly once payments
                    // exist).
                    if (!_isEdit) ...[
                      const SizedBox(height: AppTheme.s12),
                      _Pair(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const RequiredLabel('Payment status'),
                            const SizedBox(height: AppTheme.s8),
                            OptionDropdown(
                              values: kPaymentStatuses,
                              labels: _paymentStatusOptionLabel,
                              selected: _paymentStatus,
                              onSelect: (v) => setState(() => _paymentStatus = v),
                            ),
                          ],
                        ),
                        _paymentStatus == 'PENDING'
                            ? const SizedBox.shrink()
                            : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const RequiredLabel('Paid via'),
                            const SizedBox(height: AppTheme.s8),
                            OptionDropdown(
                              values: kPaymentMethods,
                              labels: kPaymentMethodLabel,
                              selected: _paymentMethod,
                              onSelect: (v) => setState(() => _paymentMethod = v),
                            ),
                          ],
                        ),
                      ),
                      if (_paymentStatus != 'PENDING') ...[
                        if (kPaymentReferenceLabel[_paymentMethod] != null) ...[
                          const SizedBox(height: AppTheme.s12),
                          NeuField(dense: true, controller: _referenceNumber, label: kPaymentReferenceLabel[_paymentMethod]!),
                        ],
                      ],
                      if (_paymentStatus == 'PARTIAL') ...[
                        const SizedBox(height: AppTheme.s12),
                        NeuField(dense: true, controller: _amountPaid, label: 'Amount paid so far', keyboardType: TextInputType.number),
                      ],
                    ],
                  ],
                ),
              ),
                  NeuCard(
                radius: AppTheme.rLarge,
                shadow: AppTheme.elevated,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionLabel('Notes & receipt', number: 4, icon: Icons.attachment_rounded),
                    const SizedBox(height: AppTheme.s12),
                    NeuField(dense: true, controller: _description, label: 'Notes', maxLength: 400),
                    const SizedBox(height: AppTheme.s12),
                    AttachmentField(
                      file: _billPhoto,
                      title: 'Add the receipt / bill',
                      hasExisting: _isEdit && widget.expense!.hasBillDocument,
                      onPicked: (f) => setState(() => _billPhoto = f),
                    ),
                  ],
                ),
              ),
                  if (_isEdit) _PaymentsSection(
                amount: num.tryParse(_amount.text.trim()) ?? 0,
                amountPaid: _currentAmountPaid,
                remaining: _remaining,
                payments: _payments,
                loading: _loadingPayments,
                onDeletePayment: _deletePayment,
                paymentError: _paymentError,
                newAmount: _newPaymentAmount,
                newMethod: _newPaymentMethod,
                newDate: _newPaymentDate,
                newReference: _newPaymentReference,
                addingPayment: _addingPayment,
                onMethodChanged: (v) => setState(() => _newPaymentMethod = v),
                onPickDate: () => _pickDateInto(_newPaymentDate),
                onAddPayment: _addPayment,
              ),
                ],
              ),
            ],
            if (_viewMode && _isEdit) ...[
              const SizedBox(height: AppTheme.s12),
              _PaymentsSection(
                amount: num.tryParse(_amount.text.trim()) ?? 0,
                amountPaid: _currentAmountPaid,
                remaining: _remaining,
                payments: _payments,
                loading: _loadingPayments,
                onDeletePayment: _deletePayment,
                paymentError: _paymentError,
                newAmount: _newPaymentAmount,
                newMethod: _newPaymentMethod,
                newDate: _newPaymentDate,
                newReference: _newPaymentReference,
                addingPayment: _addingPayment,
                onMethodChanged: (v) => setState(() => _newPaymentMethod = v),
                onPickDate: () => _pickDateInto(_newPaymentDate),
                onAddPayment: _addPayment,
              ),
            ],
            const SizedBox(height: AppTheme.s16),
            if (_viewMode)
              Row(
                children: [
                  Expanded(
                    child: NeuButton(
                      expand: true,
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ),
                  const SizedBox(width: AppTheme.s12),
                  Expanded(
                    child: NeuButton(
                      primary: true,
                      expand: true,
                      onPressed: () => setState(() => _viewMode = false),
                      child: const Text('Edit details'),
                    ),
                  ),
                ],
              )
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    setState(() {
      _error = null;
      _submitAttempted = true;
    });
    final amount = num.tryParse(_amount.text.trim());
    if (_titleError != null ||
        _categoryError != null ||
        _amountError != null ||
        _dateError != null ||
        _mobileError(_vendorPhone) != null ||
        _mobileError(_vendorAltPhone) != null) {
      _scrollToFirstError();
      return;
    }

    final vm = ref.read(expensesViewModelProvider.notifier);
    int categoryId;
    int? vendorId;
    try {
      categoryId = await vm.resolveCategoryId(_category.text);
      vendorId = await vm.resolveVendorId(
        _vendor.text,
        pickedId: _picked?.id,
        details: {
          'contactPerson': _vendorContact.text.trim(),
          'phone': _vendorPhone.text.trim(),
          'altPhone': _vendorAltPhone.text.trim(),
          'email': _vendorEmail.text.trim(),
          'specialty': _vendorSpecialty.text.trim(),
        },
      );
    } catch (e) {
      if (!mounted) return;
      // The server's own words, e.g. a phone number another vendor already has.
      setState(() => _error = apiErrorMessage(e));
      return;
    }

    final formMap = <String, dynamic>{
      'categoryId': '$categoryId',
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      'amount': amount!.toString(),
      'paymentMethod': _paymentMethod,
      'paymentStatus': _paymentStatus,
      'amountPaid': _paymentStatus == 'PARTIAL' ? _amountPaid.text.trim() : '',
      'referenceNumber': _paymentStatus != 'PENDING' ? _referenceNumber.text.trim() : '',
      'expenseDate': _expenseDate.text.trim(),
      'vendorId': vendorId?.toString() ?? '',
    };
    if (_billPhoto != null) {
      formMap['billDocument'] = dio.MultipartFile.fromFileSync(_billPhoto!.path, filename: _billPhoto!.name);
    }
    final form = dio.FormData.fromMap(formMap);
    final ok = _isLogging
        ? await vm.logOccurrence(widget.loggingTemplate!.id, form)
        : await vm.saveExpense(form, id: widget.expense?.id);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _error = ref.read(expensesViewModelProvider).error ?? 'Could not save the expense.');
    }
  }
}

const _kFormWidth = 1120.0;

/// One column on a phone or tablet; details and vendor beside money and notes
/// once there is room for two.
class _FormColumns extends StatelessWidget {
  final List<Widget> left, right;
  const _FormColumns({required this.left, required this.right});

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const SizedBox(height: AppTheme.s12),
          item,
        ],
      ],
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 960
          ? column([...left, ...right])
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: column(left)),
                const SizedBox(width: AppTheme.s12),
                Expanded(child: column(right)),
              ],
            ),
    );
  }
}

class _SaveBar extends StatelessWidget {
  final String label;
  final bool submitting;
  final VoidCallback onSave;
  const _SaveBar({required this.label, required this.submitting, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Container(
      decoration: const BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
      // Rides above the on-screen keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16, vertical: AppTheme.s8),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _kFormWidth - AppTheme.s32),
              child: Align(
                alignment: Alignment.centerRight,
                heightFactor: 1,
                child: SizedBox(
                  width: phone ? double.infinity : 240,
                  // A bottom bar is offered the whole screen's height, and the
                  // button would take all of it.
                  height: 44,
                  child: NeuButton(
                    primary: true,
                    expand: true,
                    onPressed: submitting ? null : onSave,
                    child: submitting
                        ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(label),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two fields side by side where there is room, stacked on a phone.
class _Pair extends StatelessWidget {
  final Widget first, second;
  const _Pair(this.first, this.second);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth < 440
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, const SizedBox(height: AppTheme.s12), second])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Expanded(child: first), const SizedBox(width: AppTheme.s12), Expanded(child: second)],
          ),
  );
}

/// A compact icon/label/value tile — two sit side by side under the hero
/// card (Date, Paid via/Status) instead of a stacked label/value list, so
/// the read-only view scans as a quick glance rather than a form to read.
class _FactTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _FactTile({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppTheme.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: const TextStyle(color: AppTheme.muted, fontSize: 11, fontWeight: FontWeight.w600)),
                Text(value, style: const TextStyle(color: AppTheme.heading, fontSize: 13, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A stable, category-name-derived color and icon — the same visual
/// shorthand the Expenses list uses, carried onto this detail screen's hero
/// so a glance at the icon says "what kind of spend" before reading a word.
const _kCategoryPalette = [
  AppTheme.accent,
  AppTheme.edit,
  AppTheme.checkout,
  Color(0xFF9F7AEA),
  Color(0xFF38A169),
  Color(0xFFD53F8C),
];

Color _categoryColor(String name) => _kCategoryPalette[name.codeUnits.fold<int>(0, (a, b) => a + b) % _kCategoryPalette.length];

/// The headline card at the top of the read-only view — big amount, a
/// colored category badge, and the payment-status pill, mirroring the
/// prominence AssetDetailScreen gives status at the top of its own detail
/// screen instead of burying it in a label/value row.
class _ExpenseHeroCard extends StatelessWidget {
  final Expense expense;
  const _ExpenseHeroCard({required this.expense});

  @override
  Widget build(BuildContext context) {
    final color = _categoryColor(expense.categoryName);
    final statusLabel = kPaymentStatusLabel[expense.paymentStatus];
    return Container(
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withValues(alpha: 0.14), color.withValues(alpha: 0.04)],
        ),
        borderRadius: BorderRadius.circular(AppTheme.rMedium),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(AppTheme.rSmall)),
                child: Icon(Icons.receipt_long_rounded, size: 16, color: color),
              ),
              if (statusLabel != null) ...[
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: (expense.paymentStatus == 'PENDING' ? AppTheme.danger : AppTheme.checkout).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      color: expense.paymentStatus == 'PENDING' ? AppTheme.danger : AppTheme.checkout,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(formatPrice(expense.amount), style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 20)),
          const SizedBox(height: 1),
          Text(expense.title, style: const TextStyle(color: AppTheme.text, fontSize: 13, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
                child: Text(expense.categoryName, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w700)),
              ),
              if ((expense.vendorName ?? '').isNotEmpty)
                Text(expense.vendorName!, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Payments" — mirrors AssetDetailScreen's `_PurchasePaymentsSection`: a
/// running total/remaining, the payment list in its own card, and a mini
/// add-payment form below it once anything is still owed. Shown for both the
/// read-only view and the edit form, same as before.
class _PaymentsSection extends StatelessWidget {
  final num amount;
  final num amountPaid;
  final num remaining;
  final List<ExpensePayment> payments;
  final bool loading;
  final ValueChanged<ExpensePayment> onDeletePayment;
  final String? paymentError;
  final TextEditingController newAmount;
  final String newMethod;
  final TextEditingController newDate;
  final TextEditingController newReference;
  final bool addingPayment;
  final ValueChanged<String> onMethodChanged;
  final VoidCallback onPickDate;
  final VoidCallback onAddPayment;

  const _PaymentsSection({
    required this.amount,
    required this.amountPaid,
    required this.remaining,
    required this.payments,
    required this.loading,
    required this.onDeletePayment,
    required this.paymentError,
    required this.newAmount,
    required this.newMethod,
    required this.newDate,
    required this.newReference,
    required this.addingPayment,
    required this.onMethodChanged,
    required this.onPickDate,
    required this.onAddPayment,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Payments', style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 4),
        Text(
          '${formatPrice(amountPaid)} of ${formatPrice(amount)} paid${remaining > 0.01 ? ' · ${formatPrice(remaining)} left' : ''}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: AppTheme.s8),
        if (loading)
          const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
        else ...[
          if (payments.isNotEmpty)
            NeuCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final p in payments)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: AppTheme.s4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${formatPrice(p.amount)} · ${kPaymentMethodLabel[p.paymentMethod] ?? p.paymentMethod}',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    formatIsoDate(p.paidDate),
                                    if (p.referenceNumber != null && p.referenceNumber!.isNotEmpty)
                                      '${kPaymentReferenceLabel[p.paymentMethod] ?? 'Ref'}: ${p.referenceNumber}',
                                  ].join(' · '),
                                  style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppTheme.danger),
                            onPressed: () => onDeletePayment(p),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          if (paymentError != null) ...[
            const SizedBox(height: AppTheme.s8),
            _ErrorBanner(paymentError!),
          ],
          if (remaining > 0.01) ...[
            const SizedBox(height: AppTheme.s12),
            NeuCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Add a payment against what's left", style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: AppTheme.s12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: NeuField(dense: true, controller: newAmount, label: 'Amount', keyboardType: TextInputType.number),
                      ),
                      const SizedBox(width: AppTheme.s8),
                      Expanded(
                        child: NeuField(dense: true, controller: newDate, label: 'Date', readOnly: true, onTap: onPickDate),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s12),
                  OptionDropdown(
                    values: kPaymentMethods,
                    labels: kPaymentMethodLabel,
                    selected: newMethod,
                    onSelect: onMethodChanged,
                  ),
                  if (kPaymentReferenceLabel[newMethod] != null) ...[
                    const SizedBox(height: AppTheme.s12),
                    NeuField(dense: true, controller: newReference, label: kPaymentReferenceLabel[newMethod]!),
                  ],
                  const SizedBox(height: AppTheme.s12),
                  NeuButton(
                    expand: true,
                    soft: true,
                    onPressed: addingPayment ? null : onAddPayment,
                    child: addingPayment
                        ? const SizedBox(
                            height: 16,
                            width: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.sidebarBrandInk),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.add_rounded, size: 18, color: AppTheme.sidebarBrandInk),
                              SizedBox(width: 4),
                              Text('Add another payment'),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;
  const _ErrorBanner(this.message);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.s12),
      decoration: BoxDecoration(color: AppTheme.danger.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(AppTheme.rSmall)),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: AppTheme.danger, size: 18),
          const SizedBox(width: AppTheme.s8),
          Expanded(child: Text(message, style: const TextStyle(color: AppTheme.danger, fontSize: 13))),
        ],
      ),
    );
  }
}
