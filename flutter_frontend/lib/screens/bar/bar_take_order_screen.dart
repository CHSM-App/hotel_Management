import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/bar.dart';
import '../../domain/models/invoice.dart' show FoodTab;
import '../../domain/models/menu.dart';
import '../../domain/models/receipt_doc.dart';
import '../../domain/models/room.dart';
import '../billing/issue_food_bill_screen.dart';
import '../printing/thermal_print_action.dart';
import '../../presentation/providers/usecase_provider.dart';
import '../../presentation/providers/view_model_provider.dart';
import '../../presentation/view_models/bar_viewmodel.dart';
import '../../widgets/format.dart';
import '../../widgets/neu.dart';
import '../theme.dart';
import 'bar_billing_panel.dart';
import 'bar_common.dart';

/// Take a bar order — drinks and, optionally, restaurant dishes — or add more
/// to an open one ([existing]). Mirrors BarTakeOrder.jsx.
///
/// With [initialSide] set it is the one form for both sides: a Restaurant | Bar
/// switch decides where the order is posted and which bill it lands on. Only
/// pass it for a login that can take both (orders.take and bar.take).
class BarTakeOrderScreen extends ConsumerStatefulWidget {
  final BarOrder? existing;

  /// A saved quotation being converted: bar size id -> quantity, plus guest.
  final Map<int, int>? prefillDrinks;
  final String? prefillName;
  final String? prefillPhone;

  /// 'restaurant' or 'bar'; null is a plain bar order with no switch.
  final String? initialSide;

  const BarTakeOrderScreen({super.key, this.existing, this.prefillDrinks, this.prefillName, this.prefillPhone, this.initialSide});

  @override
  ConsumerState<BarTakeOrderScreen> createState() => _BarTakeOrderScreenState();
}

class _BarTakeOrderScreenState extends ConsumerState<BarTakeOrderScreen> {
  String _source = 'COUNTER';
  int? _tableId;
  BarGuest? _guest;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _search = TextEditingController();
  final _note = TextEditingController();

  late bool _restaurant = widget.initialSide == 'restaurant';
  // The restaurant side's own destinations; its tables are not the bar's.
  List<DiningTable> _restTables = const [];
  List<RoomListing> _restRooms = const [];
  RoomListing? _restRoom;

  late bool _food = _restaurant;
  int? _category;
  int? _section;

  /// Desktop order panel width, dragged by the bar beside it.
  static const _widthKey = 'takeOrderPanelWidth';
  static const _store = FlutterSecureStorage();
  double _panel = 450;
  /// Food only: null = all, true = veg, false = non-veg.
  bool? _veg; // null = all
  final Map<int, int> _drinkQty = {}; // size id -> qty
  final Map<String, int> _foodQty = {}; // 'item:portion' -> qty
  List<MenuSection> _sections = const [];
  String? _error;
  bool _busy = false;

  /// Set by the "Issue bill" button: bill the order as soon as it is placed.
  bool _billNow = false;

  /// A room's order goes on the stay's bill; otherwise the side's own billing right.
  bool get _canBillNow =>
      !_adding && _source != 'ROOM' && (ref.read(authViewModelProvider).me?.user.can(_restaurant ? 'billing.manage' : 'bar.bill') ?? false);

  Future<void> _place({bool bill = false}) {
    _billNow = bill;
    return _submit();
  }

  static const _buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)));

  /// The web's second button beside "Place order".
  Widget _billButton(VoidCallback? onPressed) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: AppTheme.card,
      foregroundColor: AppTheme.text,
      disabledBackgroundColor: const Color(0xFFF8F9FB),
      minimumSize: const Size.fromHeight(42),
      elevation: 1,
      shape: _buttonShape,
    ),
    onPressed: onPressed,
    child: const Text('Issue bill', style: TextStyle(fontWeight: FontWeight.w600)),
  );

  Widget _placeButton() => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: AppTheme.cta,
      foregroundColor: AppTheme.ctaInk,
      minimumSize: const Size.fromHeight(42),
      shape: _buttonShape,
    ),
    onPressed: _busy || (_lines == 0 && !_adding) ? null : _place,
    child: Text(
      _busy ? 'Saving…' : '${_adding ? 'Add to order' : 'Place order'}${_count > 0 ? ' · $_count' : ''}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
  );

  /// Set while the review sheet is open, so a quantity changed inside it
  /// redraws the sheet too (it lives outside this widget's own build).
  VoidCallback? _sheetRefresh;

  void _edit(VoidCallback change) {
    setState(change);
    _sheetRefresh?.call();
  }

  bool get _adding => widget.existing != null;

  /// A dialog, not a snackbar: the review sheet would cover a snackbar.
  void _noStock(String name) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Insufficient stock'),
      content: Text('There is not enough stock of $name.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );

  /// Every size of a drink pours from the same bottles, so the other sizes' ml
  /// come off before saying how many of this one fit.
  int _mostDrink(BarProduct p, BarSize size) {
    var left = p.stockMl;
    for (final s in p.sizes) {
      if (s.id != size.id) left -= s.ml * (_drinkQty[s.id] ?? 0);
    }
    return size.ml <= 0 ? 100 : (left ~/ size.ml).clamp(0, 100);
  }

  /// Sets a quantity, or says there isn't the stock for it.
  void _setQty<K>(Map<K, int> into, K key, int want, int max, String name) {
    if (want > max && max < 100) _noStock(name);
    _edit(() => into[key] = want.clamp(0, max));
  }

  @override
  void initState() {
    super.initState();
    _store.read(key: _widthKey).then((v) {
      final w = double.tryParse(v ?? '');
      if (w != null && mounted) setState(() => _panel = w);
    }).catchError((_) {});
    if (!_adding) {
      _drinkQty.addAll(widget.prefillDrinks ?? const {});
      _name.text = widget.prefillName ?? '';
      _phone.text = widget.prefillPhone ?? '';
    }
    Future.microtask(() {
      ref.read(barSetupViewModelProvider.notifier).load();
      if (!_adding) ref.read(barViewModelProvider.notifier).loadTargets();
      _reloadDishes();
      if (widget.initialSide != null) _loadRestaurantTargets();
    });
  }

  /// Also run after a refused order, so sold-out counts are current.
  Future<void> _reloadDishes() async {
    try {
      final sections = await ref.read(barUsecaseProvider).foodMenu();
      if (mounted) setState(() => _sections = sections);
    } catch (_) {
      // Dishes are optional; the Food switch simply stays empty.
    }
  }

  Future<void> _loadRestaurantTargets() async {
    final vm = ref.read(ordersViewModelProvider.notifier);
    final lodge = ref.read(authViewModelProvider).me?.lodge;
    try {
      if (lodge?.foodTableService ?? false) {
        final tables = await vm.tables();
        if (mounted) setState(() => _restTables = tables.where((t) => t.isActive).toList());
      }
      if ((lodge?.hasRooms ?? false) && (lodge?.foodRoomService ?? false)) {
        // 403 for a login without rooms.manage: nothing to offer, as at the counter.
        final rooms = await vm.roomsForOrder();
        if (mounted) setState(() => _restRooms = rooms.where((r) => r.isActive && r.isOccupied).toList());
      }
    } catch (_) {
      // Counter and parcel still work.
    }
  }

  /// Keeps the cart, starts the destination over.
  void _setSide(bool restaurant) => setState(() {
    _restaurant = restaurant;
    _source = 'COUNTER';
    _tableId = null;
    _guest = null;
    _restRoom = null;
    _error = null;
  });

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _search.dispose();
    _note.dispose();
    super.dispose();
  }

  Map<int, (BarProduct, BarSize)> _sizeIndex(BarMenu menu) => {
    for (final p in menu.products)
      for (final s in p.sizes) s.id: (p, s),
  };

  double _total(BarMenu menu) {
    final idx = _sizeIndex(menu);
    var t = 0.0;
    _drinkQty.forEach((id, q) => t += (idx[id]?.$2.price ?? 0) * q);
    for (final sec in _sections) {
      for (final i in sec.items) {
        if (i.hasPortions) {
          for (final p in i.portions) {
            t += (_foodQty['${i.id}:${p.id}'] ?? 0) * p.price;
          }
        } else {
          t += (_foodQty['${i.id}:0'] ?? 0) * i.price;
        }
      }
    }
    return t;
  }

  /// Units on the order (the web's "8 items"), not distinct lines.
  int get _count => _drinkQty.values.fold(0, (a, q) => a + q) + _foodQty.values.fold(0, (a, q) => a + q);

  int get _lines => _drinkQty.values.where((q) => q > 0).length + _foodQty.values.where((q) => q > 0).length;

  Future<void> _submit() async {
    if (_lines == 0) return setState(() => _error = 'Add at least one item.');
    if (!_adding && _source == 'TABLE' && _tableId == null) return setState(() => _error = 'Choose a table.');
    if (!_adding && _source == 'ROOM' && (_restaurant ? _restRoom == null : _guest == null)) return setState(() => _error = 'Choose a room.');
    final phone = barCleanPhone(_phone.text);
    if (phone.isNotEmpty && phone.length != 10) return setState(() => _error = 'Enter a 10-digit mobile number.');
    final items = [
      for (final e in _drinkQty.entries)
        if (e.value > 0) {'menuItemId': e.key, 'quantity': e.value},
    ];
    final foodItems = [
      for (final e in _foodQty.entries)
        if (e.value > 0)
          {
            'itemId': int.parse(e.key.split(':')[0]),
            if (e.key.split(':')[1] != '0') 'portionId': int.parse(e.key.split(':')[1]),
            'quantity': e.value,
          },
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    if (_restaurant) return _submitRestaurant(phone);
    final vm = ref.read(barViewModelProvider.notifier);
    int? newId;
    final ok = _adding
        ? await vm.addItems(widget.existing!.id, {'items': items, 'foodItems': foodItems})
        : (newId = await vm.placeOrder({
            'source': _source == 'PARCEL' ? 'COUNTER' : _source,
            if (_source == 'PARCEL') 'isParcel': true,
            if (_source == 'TABLE') 'tableId': _tableId,
            if (_source == 'ROOM') ...{'roomId': _guest!.roomId, 'bookingId': _guest!.bookingId},
            if (_name.text.trim().isNotEmpty) 'guestName': _name.text.trim(),
            if (_source == 'TABLE' && _name.text.trim().isNotEmpty) 'customerTag': _name.text.trim(),
            if (phone.isNotEmpty) 'guestPhone': phone,
            'items': items,
            'foodItems': foodItems,
          })) != null;
    if (!mounted) return;
    if (ok) {
      {
        final bar = ref.read(barViewModelProvider);
        final names = _kotNames();
        final where = _adding
            ? 'Bar - ${widget.existing!.tableLabel != null ? 'Table ${widget.existing!.tableLabel}' : widget.existing!.roomNumber != null ? 'Room ${widget.existing!.roomNumber}' : 'Counter'}'
            : _source == 'TABLE'
                ? 'Bar - ${bar.targets.tables.where((t) => t.id == _tableId).map((t) => t.label).firstOrNull ?? 'Table'}'
                : _source == 'ROOM'
                    ? 'Bar - Room ${_guest?.roomNumber ?? ''}'
                    : _source == 'PARCEL'
                        ? 'Bar - Parcel'
                        : 'Bar - Counter';
        await offerKot(
          context,
          ref,
          ReceiptDocs.kot(
            lodgeName: ref.read(authViewModelProvider).me?.lodge.name ?? '',
            where: where,
            items: names,
            guest: _name.text,
            title: _adding ? 'KOT - ADD-ON' : 'KOT',
          ),
          message: _adding ? 'Items added.' : 'Bar order placed.',
        );
        if (!mounted) return;
      }
      if (_billNow && newId != null && _source != 'ROOM') {
        await vm.loadTabs();
        if (!mounted) return;
        final tab = ref.read(barViewModelProvider).tabs.where((t) => t.orderIds.contains(newId)).firstOrNull;
        if (tab != null) {
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => BarIssueBillScreen(tab: tab)));
          return;
        }
        barSnack(context, 'Order placed, but the bill could not be opened. Use Issue bill on Open orders.');
      }
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = ref.read(barViewModelProvider).error ?? 'Could not save the order.';
      });
      if (isStockShortage(_error)) await showStockShortDialog(context, _error!);
      if (!mounted) return;
      await _reloadDishes();
    }
  }

  List<({String name, int qty})> _kotNames() {
    final idx = _sizeIndex(ref.read(barSetupViewModelProvider).menu);
    return [
      for (final e in _drinkQty.entries)
        if (e.value > 0 && idx[e.key] != null) (name: '${idx[e.key]!.$1.name} ${idx[e.key]!.$2.label}', qty: e.value),
      for (final l in _foodLines()) (name: '${l.item.name}${l.portion == null ? '' : ' ${l.portion!.label}'}', qty: l.quantity),
    ];
  }

  List<OrderLineDraft> _foodLines() => [
    for (final sec in _sections)
      for (final i in sec.items)
        for (final p in (i.hasPortions ? i.portions : <MenuPortion?>[null]))
          if ((_foodQty['${i.id}:${p?.id ?? 0}'] ?? 0) > 0)
            OrderLineDraft(item: i, portion: p, quantity: _foodQty['${i.id}:${p?.id ?? 0}']!),
  ];

  /// A restaurant order: the counter's own endpoint, with any bar drinks riding on it.
  Future<void> _submitRestaurant(String phone) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final vm = ref.read(ordersViewModelProvider.notifier);
    final walkIn = _source == 'COUNTER' || _source == 'PARCEL';
    final names = _kotNames();
    final order = await vm.placeCounterOrder(
      roomId: _source == 'ROOM' ? _restRoom!.id : null,
      tableId: _source == 'TABLE' ? _tableId : null,
      guestName: walkIn ? _name.text : '',
      guestPhone: walkIn ? phone : '',
      customerTag: _source == 'TABLE' ? _name.text : '',
      isParcel: _source == 'PARCEL',
      note: _note.text,
      lines: _foodLines(),
      drinkItems: [
        for (final e in _drinkQty.entries)
          if (e.value > 0) {'menuItemId': e.key, 'quantity': e.value},
      ],
    );
    if (!mounted) return;
    if (order == null) {
      setState(() {
        _busy = false;
        _error = ref.read(ordersViewModelProvider).error ?? 'Could not send that order.';
      });
      if (isStockShortage(_error)) await showStockShortDialog(context, _error!);
      if (!mounted) return;
      await _reloadDishes();
      return;
    }
    await offerKot(
      context,
      ref,
      ReceiptDocs.kot(
        lodgeName: ref.read(authViewModelProvider).me?.lodge.name ?? '',
        where: order.target,
        orderNo: order.orderNumber,
        guest: order.guestName,
        note: order.note,
        items: names,
      ),
      message: 'Order #${order.orderNumber} is with the kitchen.',
    );
    if (!mounted) return;
    if (_billNow && _source != 'ROOM') {
      if (order.readyToBill || await vm.markReadyToBill(order.id)) {
        await ref.read(billingViewModelProvider.notifier).openFood(
          FoodTab(tab: order.billingTabKey, tableLabel: order.tableLabel, guestName: order.guestName, subtotal: order.subtotal),
        );
        if (!mounted) return;
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const IssueFoodBillScreen()));
        return;
      }
      if (!mounted) return;
      barSnack(context, 'Order placed, but the bill could not be opened. Bill it from Open orders.');
    }
    if (mounted) Navigator.pop(context, true);
  }

  InputDecoration _fieldBox(String hint) {
    OutlineInputBorder border(Color color) => OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: color));
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Color(0xFF9AA4B5), fontSize: 13),
      isDense: true,
      filled: true,
      fillColor: AppTheme.card,
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      enabledBorder: border(AppTheme.fieldBorder),
      focusedBorder: border(AppTheme.focus),
    );
  }

  Widget _labelled(String label, Widget field) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w600, fontSize: 12)),
      const SizedBox(height: 3),
      field,
    ],
  );

  Widget _text(TextEditingController controller, String hint, {int max = 60, TextInputType? type}) => TextField(
    controller: controller,
    maxLength: max,
    keyboardType: type,
    style: const TextStyle(color: AppTheme.heading, fontSize: 13),
    decoration: _fieldBox(hint),
  );

  Widget _pick<T>(T? value, List<DropdownMenuItem<T>> items, ValueChanged<T?> onChanged, {String hint = 'Choose…', Key? key}) => DropdownButtonFormField<T>(
    key: key,
    initialValue: value,
    isExpanded: true,
    isDense: true,
    style: const TextStyle(color: AppTheme.heading, fontSize: 13),
    decoration: _fieldBox(hint),
    hint: Text(hint, overflow: TextOverflow.ellipsis),
    items: items,
    onChanged: onChanged,
  );

  Widget _target(BarState bar) {
    if (_adding) {
      return NeuCard(child: Text('Adding to ${widget.existing!.label} · #${widget.existing!.orderNumber}', style: const TextStyle(fontWeight: FontWeight.w700)));
    }
    final lodge = ref.watch(authViewModelProvider).me?.lodge;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.initialSide != null) ...[
          _Seg<bool>(value: _restaurant, onChanged: _setSide, items: const [(true, 'Restaurant', Icons.restaurant_rounded), (false, 'Bar', Icons.local_bar_rounded)]),
          const SizedBox(height: AppTheme.s8),
        ],
        _fields([
          _labelled(
            'For',
            _pick<String>(
              _source,
              [
                const DropdownMenuItem(value: 'COUNTER', child: Text('Counter')),
                const DropdownMenuItem(value: 'PARCEL', child: Text('Parcel')),
                if (!_restaurant || (lodge?.foodTableService ?? false)) const DropdownMenuItem(value: 'TABLE', child: Text('Table')),
                if (!_restaurant || (lodge?.foodRoomService ?? false)) const DropdownMenuItem(value: 'ROOM', child: Text('Room')),
              ],
              (v) => setState(() => _source = v!),
              // Switching Restaurant/Bar resets the choice, so rebuild the field.
              key: ValueKey('for-$_restaurant'),
            ),
          ),
          if (_source == 'TABLE')
            _labelled(
              'Table',
              _pick<int>(
                _tableId,
                _restaurant
                    ? [for (final t in _restTables) DropdownMenuItem(value: t.id, child: Text(t.label))]
                    : [for (final t in bar.targets.tables) DropdownMenuItem(value: t.id, child: Text(t.label))],
                (v) => setState(() => _tableId = v),
                key: ValueKey('table-$_restaurant'),
              ),
            ),
          if (_source == 'ROOM' && _restaurant)
            _labelled(
              'Room',
              _pick<RoomListing>(
                _restRoom,
                [for (final r in _restRooms) DropdownMenuItem(value: r, child: Text('Room ${r.roomNumber}'))],
                (v) => setState(() => _restRoom = v),
                hint: _restRooms.isEmpty ? 'No occupied rooms' : 'Choose…',
              ),
            ),
          if (_source == 'ROOM' && !_restaurant)
            _labelled(
              'Room',
              _pick<BarGuest>(
                _guest,
                [for (final g in bar.targets.guests) DropdownMenuItem(value: g, child: Text('${g.roomNumber} · ${g.guestName}', overflow: TextOverflow.ellipsis))],
                (v) => setState(() => _guest = v),
                hint: bar.targets.guests.isEmpty ? 'No guests checked in' : 'Choose…',
              ),
            ),
          if (_source != 'ROOM')
            _labelled(_source == 'TABLE' ? 'Customer' : 'Guest name', _text(_name, _source == 'TABLE' ? 'Billed separately' : 'Optional')),
          // A restaurant table takes only the customer's name; its phone is not sent.
          if (_source != 'ROOM' && !(_source == 'TABLE' && _restaurant))
            _labelled('Mobile number', _text(_phone, 'Optional', max: 14, type: TextInputType.phone)),
          if (_restaurant) _labelled('Kitchen note', _text(_note, 'e.g. less spicy', max: 300)),
        ]),
      ],
    );
  }

  /// As many fields per row as fit; the last row stretches to fill it.
  Widget _fields(List<Widget> fields) => LayoutBuilder(
    builder: (context, c) {
      final cols = (c.maxWidth / 145).floor().clamp(1, 4);
      return Column(
        children: [
          for (var i = 0; i < fields.length; i += cols)
            Padding(
              padding: const EdgeInsets.only(bottom: AppTheme.s8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var j = i; j < i + cols && j < fields.length; j++) ...[
                    if (j > i) const SizedBox(width: AppTheme.s8),
                    Expanded(child: fields[j]),
                  ],
                ],
              ),
            ),
        ],
      );
    },
  );

  // -- Shared look: flat white cards on the page grey, hairline borders, navy for
  // selection, amber for counts (the web's chrome palette).

  InputDecoration _searchDecoration(String hint) => InputDecoration(
    prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.muted),
    hintText: hint,
    isDense: true,
    filled: true,
    fillColor: AppTheme.card,
    contentPadding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 12),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium), borderSide: const BorderSide(color: AppTheme.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium), borderSide: const BorderSide(color: AppTheme.border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.rMedium), borderSide: const BorderSide(color: AppTheme.sidebarBrand, width: 1.5)),
  );

  Widget _catChip(String label, bool selected, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: AppTheme.s8),
    child: Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppTheme.sidebarBrand : AppTheme.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? AppTheme.sidebarBrand : AppTheme.border),
          ),
          child: Text(
            label,
            style: TextStyle(color: selected ? Colors.white : AppTheme.text, fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      ),
    ),
  );

  /// One size button, as on web: "Half ₹80 40 left". Tap to add one;
  /// quantities are corrected in the order panel / review sheet.
  Widget _size(String label, num price, int qty, VoidCallback? onTap, {String? note, bool soldOut = false}) {
    // A sold-out size looks off but still answers a tap with the stock message.
    final off = onTap == null || soldOut;
    final ink = off ? AppTheme.muted : AppTheme.heading;
    return Badge(
      isLabelVisible: qty > 0,
      label: Text('$qty'),
      backgroundColor: AppTheme.cta,
      textColor: AppTheme.ctaInk,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          backgroundColor: off ? AppTheme.bg : AppTheme.card,
          side: BorderSide(color: off ? AppTheme.border : AppTheme.sidebarBrand),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: label, style: TextStyle(color: ink, fontWeight: FontWeight.w700)),
              TextSpan(text: '  ${formatPrice(price)}', style: TextStyle(color: off ? AppTheme.muted : AppTheme.sidebarBrand, fontWeight: FontWeight.w700)),
              if (note != null) TextSpan(text: '  $note', style: const TextStyle(color: AppTheme.muted, fontSize: 11)),
            ],
          ),
          style: const TextStyle(fontSize: 13),
        ),
      ),
    );
  }

  /// A menu line: mark, name (and a note under it), then the size buttons. With
  /// several sizes on a narrow screen the buttons drop under the name.
  Widget _itemRow(String name, List<Widget> sizes, {bool? veg, String? sub}) {
    final color = veg == false ? AppTheme.danger : AppTheme.vacant;
    final title = Row(
      children: [
        if (veg != null)
          Container(
            width: 13,
            height: 13,
            margin: const EdgeInsets.only(right: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(border: Border.all(color: color, width: 1.4), borderRadius: BorderRadius.circular(3)),
            child: Icon(Icons.circle, size: 6, color: color),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
              if (sub != null) Text(sub, style: const TextStyle(color: AppTheme.muted, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
    final buttons = Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.end, children: sizes);
    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 6),
      decoration: const BoxDecoration(
        color: AppTheme.card,
        border: Border(bottom: BorderSide(color: AppTheme.border), right: BorderSide(color: AppTheme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, c) => sizes.length > 1 && c.maxWidth < 600
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [title, const SizedBox(height: 8), buttons],
              )
            : Row(
                children: [
                  Expanded(child: title),
                  const SizedBox(width: 8),
                  if (sizes.length > 1) Flexible(flex: 3, child: Align(alignment: Alignment.centerRight, child: buttons)) else buttons,
                ],
              ),
      ),
    );
  }

  /// One column on a phone. Wider: single-size items in pairs first, then the
  /// items with several sizes; those, and a leftover single, take a whole row.
  Widget _rows(List<(int, Widget)> items) => LayoutBuilder(
    builder: (context, c) {
      if (c.maxWidth < 700) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final i in items) i.$2]);
      }
      final one = [for (final i in items) if (i.$1 < 2) i.$2];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i + 1 < one.length; i += 2)
            Row(children: [Expanded(child: one[i]), Expanded(child: one[i + 1])]),
          if (one.length.isOdd) one.last,
          for (final i in items) if (i.$1 > 1) i.$2,
        ],
      );
    },
  );

  Widget _sectionBand(String name) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 8),
    color: AppTheme.sidebarBrandWash,
    child: Text(name.toUpperCase(), style: const TextStyle(color: AppTheme.sidebarBrandInk, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: 0.6)),
  );

  /// Section chips for whichever menu is showing.
  Widget _chips(BarMenu menu) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: _food
          ? [
              _catChip('All', _section == null, () => setState(() => _section = null)),
              for (final s in _sections.where((s) => s.isActive))
                _catChip(s.name, _section == s.id, () => setState(() => _section = s.id)),
            ]
          : [
              _catChip('All', _category == null, () => setState(() => _category = null)),
              for (final c in menu.categories.where((c) => c.isActive))
                _catChip(c.name, _category == c.id, () => setState(() => _category = c.id)),
            ],
    ),
  );

  Widget _dietSwitch() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        _catChip('All', _veg == null, () => setState(() => _veg = null)),
        _catChip('Veg', _veg == true, () => setState(() => _veg = true)),
        _catChip('Non-veg', _veg == false, () => setState(() => _veg = false)),
      ],
    ),
  );

  String? _drinkNote(BarProduct p) {
    final note = [if ((p.brand ?? '').isNotEmpty) p.brand!, if (p.isLow) 'Low stock'].join(' · ');
    return note.isEmpty ? null : note;
  }

  Widget _drinks(BarMenu menu) {
    final q = _search.text.trim().toLowerCase();
    final products = menu.products.where((p) {
      if (!p.isActive || p.sizes.where((s) => s.isActive).isEmpty) return false;
      if (_category != null && p.categoryId != _category) return false;
      return q.isEmpty || p.name.toLowerCase().contains(q) || (p.brand ?? '').toLowerCase().contains(q);
    }).toList();
    if (products.isEmpty) return const Padding(padding: EdgeInsets.all(AppTheme.s16), child: Text('No drinks match.'));
    return _rows([
      for (final p in products)
        (
          p.sizes.where((s) => s.isActive).length,
          _itemRow(p.name, sub: _drinkNote(p), [
            for (final s in p.sizes.where((s) => s.isActive))
              _size(
                s.label,
                s.price,
                _drinkQty[s.id] ?? 0,
                s.isAvailable ? () => _setQty(_drinkQty, s.id, (_drinkQty[s.id] ?? 0) + 1, _mostDrink(p, s), '${p.name} ${s.label}') : null,
                note: !s.isAvailable ? 'out today' : (p.stockMl < s.ml ? 'Out of stock' : null),
                soldOut: p.stockMl < s.ml,
              ),
          ]),
        ),
    ]);
  }

  Widget _dishes() {
    final q = _search.text.trim().toLowerCase();
    final out = <Widget>[];
    for (final sec in _sections.where((s) => s.isActive && (_section == null || s.id == _section))) {
      final items = <(int, Widget)>[];
      for (final i in sec.items.where((i) => i.orderable && (q.isEmpty || i.name.toLowerCase().contains(q)) && (_veg == null || (i.foodType != 'NON_VEG') == _veg))) {
        final portions = i.hasPortions ? i.portions.where((p) => p.isAvailable).toList() : <MenuPortion?>[null];
        if (portions.isEmpty) continue;
        final sizes = <Widget>[];
        for (final p in portions) {
          final key = '${i.id}:${p?.id ?? 0}';
          final left = p == null ? i.stockQty : p.stockQty;
          sizes.add(
            _size(
              p?.label ?? 'Plate',
              i.priceFor(p),
              _foodQty[key] ?? 0,
              () => _setQty(_foodQty, key, (_foodQty[key] ?? 0) + 1, (left ?? 100).toInt(), i.name),
              note: left == null ? null : (left == 0 ? 'Sold out' : '$left left'),
              soldOut: left == 0,
            ),
          );
        }
        items.add((portions.length, _itemRow(i.name, sizes, veg: i.foodType == null ? null : i.foodType != 'NON_VEG')));
      }
      if (items.isNotEmpty) out..add(_sectionBand(sec.name))..add(_rows(items));
    }
    if (out.isEmpty) return const Padding(padding: EdgeInsets.all(AppTheme.s16), child: Text('No dishes found.'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out);
  }

  /// The error line, total and Place-order button — the bottom bar on a phone,
  /// the foot of the order panel on desktop.
  Widget _checkout(double total, {required bool wide, VoidCallback? onReview}) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_error != null)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: AppTheme.danger, fontWeight: FontWeight.w600))),
      Row(
        children: [
          Expanded(
            child: wide
                ? Row(
                    children: [
                      if (_lines > 0)
                        TextButton(
                          onPressed: () => _edit(() {
                            _drinkQty.clear();
                            _foodQty.clear();
                          }),
                          child: const Text('Clear'),
                        ),
                      const Text('Total', style: TextStyle(color: AppTheme.text, fontSize: 15)),
                    ],
                  )
                : InkWell(
                    onTap: onReview,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$_lines item${_lines == 1 ? '' : 's'} · ${formatPrice(total)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                                ),
                                const Text('Tap to review order', style: TextStyle(color: AppTheme.sidebarBrand, fontSize: 12, fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.keyboard_arrow_up_rounded, color: AppTheme.sidebarBrand),
                        ],
                      ),
                    ),
                  ),
          ),
          if (wide) Text(formatPrice(total), style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 22)),
          if (!wide)
            NeuButton(
              primary: true,
              onPressed: _busy ? null : _place,
              child: Text(_busy ? 'Saving…' : _adding ? 'Add items' : 'Place order'),
            ),
        ],
      ),
      if (wide) ...[
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: _placeButton()),
            if (_canBillNow) ...[
              const SizedBox(width: AppTheme.s8),
              Expanded(child: _billButton(_busy || _lines == 0 ? null : () => _place(bill: true))),
            ],
          ],
        ),
      ] else if (_canBillNow) ...[
        const SizedBox(height: AppTheme.s8),
        _billButton(_busy || _lines == 0 ? null : () => _place(bill: true)),
      ],
    ],
  );

  /// What has been added so far, one editable line each (desktop order panel).
  List<Widget> _orderLines(BarMenu menu) {
    Widget line(String key, String name, String sub, num price, int qty, ValueChanged<int> set) => Container(
      key: ValueKey(key),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13)),
          Row(
            children: [
              Expanded(child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.text, fontSize: 11.5))),
              _PillQty(value: qty, onChanged: set),
              SizedBox(
                width: 62,
                child: Text(formatPrice(price * qty), textAlign: TextAlign.right, style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              IconButton(
                tooltip: 'Remove $name',
                onPressed: () => set(0),
                icon: const Icon(Icons.close_rounded, size: 16, color: Color(0xFFB3261E)),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              ),
            ],
          ),
        ],
      ),
    );

    final idx = _sizeIndex(menu);
    final out = <Widget>[];
    _drinkQty.forEach((id, q) {
      final e = idx[id];
      if (q > 0 && e != null) {
        out.add(line('d$id', e.$1.name, '${e.$2.label} · ${formatPrice(e.$2.price)}', e.$2.price, q, (v) => _setQty(_drinkQty, id, v, _mostDrink(e.$1, e.$2), e.$1.name)));
      }
    });
    for (final sec in _sections) {
      for (final i in sec.items) {
        final portions = i.hasPortions ? i.portions : <MenuPortion?>[null];
        for (final p in portions) {
          final key = '${i.id}:${p?.id ?? 0}';
          final q = _foodQty[key] ?? 0;
          if (q > 0) {
            out.add(line('f$key', i.name, '${p == null ? '' : '${p.label} · '}${formatPrice(i.priceFor(p))} · Kitchen', i.priceFor(p), q, (v) => _setQty(_foodQty, key, v, ((p == null ? i.stockQty : p.stockQty) ?? 100).toInt(), i.name)));
          }
        }
      }
    }
    return out;
  }

  /// Phone: what has been added, editable, with the total and Place order —
  /// opened from the bottom bar.
  Future<void> _review(BarMenu menu) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppTheme.card,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          _sheetRefresh = () => setSheet(() {});
          final lines = _orderLines(menu);
          final total = _total(menu);
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppTheme.s16, 0, AppTheme.s16, AppTheme.s8),
                    child: Row(
                      children: [
                        const Icon(Icons.receipt_long_rounded, color: AppTheme.sidebarBrand, size: 20),
                        const SizedBox(width: AppTheme.s8),
                        const Expanded(
                          child: Text('Review order', style: TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 17)),
                        ),
                        Text('$_lines item${_lines == 1 ? '' : 's'}', style: const TextStyle(color: AppTheme.muted, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  Flexible(
                    child: lines.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: AppTheme.s32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.shopping_basket_outlined, color: AppTheme.muted, size: 36),
                                SizedBox(height: AppTheme.s8),
                                Text('Nothing added yet', style: TextStyle(color: AppTheme.muted, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          )
                        : ListView(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
                            children: lines,
                          ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(AppTheme.s16),
                    decoration: const BoxDecoration(color: AppTheme.bg, border: Border(top: BorderSide(color: AppTheme.border))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                      Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Total', style: TextStyle(color: AppTheme.muted, fontWeight: FontWeight.w700)),
                              Text(formatPrice(total), style: const TextStyle(color: AppTheme.sidebarBrand, fontWeight: FontWeight.w700, fontSize: 22)),
                            ],
                          ),
                        ),
                        NeuButton(
                          primary: true,
                          onPressed: (_busy || lines.isEmpty)
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  _place();
                                },
                          child: Text(_adding ? 'Add items' : 'Place order'),
                        ),
                      ],
                    ),
                      if (_canBillNow) ...[
                        const SizedBox(height: AppTheme.s8),
                        _billButton(
                          _busy || lines.isEmpty
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  _place(bill: true);
                                },
                        ),
                      ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    _sheetRefresh = null;
  }

  Widget _modeSwitch() => _Seg<bool>(
    value: _food,
    onChanged: (v) => setState(() => _food = v),
    items: const [(true, 'Food', Icons.restaurant_rounded), (false, 'Drinks', Icons.local_bar_rounded)],
  );

  /// Desktop: full width, no side margins — the menu fills the left, the
  /// order being built sits in a fixed panel against the right edge.
  Widget _wideBody(BarState bar, BarMenu menu, bool loading, double total) {
    final lines = _orderLines(menu);
    // Never so wide that the menu is squeezed out of a small window.
    final widest = (MediaQuery.sizeOf(context).width - 480).clamp(300.0, 640.0);
    final panel = _panel.clamp(300.0, widest);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                decoration: const BoxDecoration(color: AppTheme.card, border: Border(bottom: BorderSide(color: AppTheme.border))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('Orders'),
                    ),
                    const SizedBox(width: AppTheme.s8),
                    SizedBox(width: 200, child: _modeSwitch()),
                    const SizedBox(width: AppTheme.s16),
                    Expanded(
                      child: TextField(
                        controller: _search,
                        decoration: _searchDecoration('Search drinks or dishes'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    if (_food) ...[
                      const SizedBox(width: AppTheme.s8),
                      _catChip('All', _veg == null, () => setState(() => _veg = null)),
                      _catChip('Veg', _veg == true, () => setState(() => _veg = true)),
                      _catChip('Non-veg', _veg == false, () => setState(() => _veg = false)),
                    ],
                  ],
                    ),
                    const SizedBox(height: AppTheme.s8),
                    _chips(menu),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    if (loading && menu.products.isEmpty)
                      const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                    else
                      _food ? _dishes() : _drinks(menu),
                  ],
                ),
              ),
            ],
          ),
        ),
        MouseRegion(
          cursor: SystemMouseCursors.resizeColumn,
          child: Tooltip(
            message: 'Drag to resize. Double-click to reset.',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) => setState(() => _panel = (panel - d.delta.dx).clamp(300.0, widest)),
              onHorizontalDragEnd: (_) => _store.write(key: _widthKey, value: '$_panel'),
              onDoubleTap: () {
                setState(() => _panel = 450);
                _store.delete(key: _widthKey);
              },
              child: const SizedBox(width: 10, child: Center(child: VerticalDivider(width: 2, thickness: 2, color: AppTheme.border))),
            ),
          ),
        ),
        Container(
          width: panel,
          margin: const EdgeInsets.fromLTRB(0, AppTheme.s8, AppTheme.s8, AppTheme.s8),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16), boxShadow: AppTheme.cardShadow),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: 8),
                color: AppTheme.sidebarBrand,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _adding ? 'Order #${widget.existing!.orderNumber}' : 'New order',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20)),
                      child: Text(
                        '$_count item${_count == 1 ? '' : 's'}',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                  children: [
                    _target(bar),
                    const SizedBox(height: AppTheme.s8),
                    if (lines.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: AppTheme.s32),
                        child: Column(
                          children: [
                            Icon(Icons.shopping_basket_outlined, color: AppTheme.muted, size: 36),
                            SizedBox(height: AppTheme.s8),
                            Text('Nothing added yet', style: TextStyle(color: AppTheme.muted, fontWeight: FontWeight.w600)),
                            SizedBox(height: 2),
                            Text('Tap a size to add it', style: TextStyle(color: AppTheme.muted, fontSize: 12)),
                          ],
                        ),
                      )
                    else if (panel < 520)
                      ...lines
                    else
                      for (var i = 0; i < lines.length; i += 2)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: lines[i]),
                            const SizedBox(width: AppTheme.s16),
                            Expanded(child: i + 1 < lines.length ? lines[i + 1] : const SizedBox.shrink()),
                          ],
                        ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12, vertical: AppTheme.s8),
                decoration: const BoxDecoration(color: Color(0xFFEEF1F7), border: Border(top: BorderSide(color: AppTheme.sidebarBrand, width: 2))),
                child: _checkout(total, wide: true),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _narrowBody(BarState bar, BarMenu menu, bool loading) {
    const pad = EdgeInsets.symmetric(horizontal: AppTheme.s12);
    final where = const {'COUNTER': 'Counter', 'PARCEL': 'Parcel', 'TABLE': 'Table', 'ROOM': 'Room'}[_source] ?? _source;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: AppTheme.formMaxWidth(context)),
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _adding
                  ? Padding(padding: const EdgeInsets.all(AppTheme.s8), child: _target(bar))
                  : ExpansionTile(
                      dense: true,
                      maintainState: true,
                      shape: const Border(),
                      tilePadding: pad,
                      childrenPadding: const EdgeInsets.fromLTRB(AppTheme.s8, 0, AppTheme.s8, AppTheme.s8),
                      title: Text('Order for: $where', style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 14)),
                      children: [_target(bar)],
                    ),
            ),
            PinnedHeaderSliver(
              child: Container(
                color: AppTheme.bg,
                padding: const EdgeInsets.symmetric(vertical: AppTheme.s8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(padding: pad, child: _modeSwitch()),
                    const SizedBox(height: AppTheme.s8),
                    Padding(
                      padding: pad,
                      child: TextField(controller: _search, decoration: _searchDecoration('Search'), onChanged: (_) => setState(() {})),
                    ),
                    const SizedBox(height: AppTheme.s8),
                    if (_food) ...[
                      Padding(padding: pad, child: _dietSwitch()),
                      const SizedBox(height: 6),
                    ],
                    Padding(padding: pad, child: _chips(menu)),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: loading && menu.products.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                  : (_food ? _dishes() : _drinks(menu)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bar = ref.watch(barViewModelProvider);
    final setup = ref.watch(barSetupViewModelProvider);
    final total = _total(setup.menu);
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 900;
        final theme = Theme.of(context);
        return Theme(
          data: theme.copyWith(
            colorScheme: theme.colorScheme.copyWith(primary: AppTheme.sidebarBrand),
            textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: AppTheme.sidebarBrand)),
          ),
          child: Scaffold(
          backgroundColor: AppTheme.bg,
          // Desktop has Back in the menu toolbar, as on web, so no title row.
          appBar: wide ? null : AppBar(title: Text(_adding ? 'Add to order' : 'Take order')),
          body: wide ? SafeArea(child: _wideBody(bar, setup.menu, setup.isLoading, total)) : _narrowBody(bar, setup.menu, setup.isLoading),
          bottomNavigationBar: wide
              ? null
              : SafeArea(
                  child: Container(
                    padding: const EdgeInsets.all(AppTheme.s12),
                    decoration: const BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
                    child: _checkout(total, wide: false, onReview: () => _review(setup.menu)),
                  ),
                ),
        ),
        );
      },
    );
  }
}

/// Two-or-three way switch: a recessed track with the chosen option raised in
/// brand navy.
class _Seg<T> extends StatelessWidget {
  final List<(T, String, IconData)> items;
  final T value;
  final ValueChanged<T> onChanged;

  const _Seg({required this.items, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: const Color(0xFFEEF1F7), borderRadius: BorderRadius.circular(AppTheme.rMedium)),
    child: Row(
      children: [
        for (final (v, label, _) in items)
          Expanded(
            child: Semantics(
              button: true,
              selected: v == value,
              child: InkWell(
                onTap: () => onChanged(v),
                borderRadius: BorderRadius.circular(9),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == value ? AppTheme.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: v == value ? AppTheme.raised : null,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: v == value ? AppTheme.heading : AppTheme.text, fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The web's quantity control: − and + on a grey pill around a white box that
/// can be typed into.
class _PillQty extends StatefulWidget {
  final int value;
  final ValueChanged<int> onChanged;

  const _PillQty({required this.value, required this.onChanged});

  @override
  State<_PillQty> createState() => _PillQtyState();
}

class _PillQtyState extends State<_PillQty> {
  late final _c = TextEditingController(text: '${widget.value}');

  @override
  void didUpdateWidget(covariant _PillQty old) {
    super.didUpdateWidget(old);
    if (int.tryParse(_c.text) != widget.value) _c.text = '${widget.value}';
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _button(String label, IconData icon, int to) => IconButton(
    tooltip: label,
    onPressed: () => widget.onChanged(to.clamp(0, 100)),
    icon: Icon(icon, size: 15, color: AppTheme.sidebarBrand),
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 28, height: 28),
  );

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(color: const Color(0xFFEEF1F7), borderRadius: BorderRadius.circular(9)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button('Fewer', Icons.remove_rounded, widget.value - 1),
        Container(
          width: 34,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(7)),
          child: TextField(
            controller: _c,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: AppTheme.heading, fontWeight: FontWeight.w700, fontSize: 13),
            decoration: const InputDecoration(isCollapsed: true, border: InputBorder.none),
            // Blank or 0 while typing is not a removal; the x does that.
            onChanged: (v) {
              final n = int.tryParse(v);
              if (n != null && n > 0) widget.onChanged(n.clamp(1, 100));
            },
          ),
        ),
        _button('More', Icons.add_rounded, widget.value + 1),
      ],
    ),
  );
}
