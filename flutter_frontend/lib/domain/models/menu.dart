import 'json.dart';

/// One size of a dish, where a dish is sold in sizes.
class MenuPortion {
  final int id;
  final String label;
  final num price;
  final bool isAvailable;

  /// Pieces left, or null when this dish isn't stock-tracked.
  final int? stockQty;
  final int? lowStockQty;

  const MenuPortion({
    required this.id,
    this.label = '',
    this.price = 0,
    this.isAvailable = true,
    this.stockQty,
    this.lowStockQty,
  });

  factory MenuPortion.fromJson(Map<String, dynamic> json) => MenuPortion(
    id: asInt(json['id']),
    label: asStringOrNull(json['label']) ?? '',
    price: asNumOrNull(json['price']) ?? 0,
    isAvailable: asBool(json['isAvailable']),
    stockQty: asIntOrNull(json['stockQty']),
    lowStockQty: asIntOrNull(json['lowStockQty']),
  );
}

/// A dish.
class MenuItem {
  final int id;
  final int categoryId;
  final String name;
  final String? description;
  final num price;

  /// VEG, NON_VEG or EGG — drawn as the mark rather than spelled out.
  final String? foodType;

  /// The kitchen's out-of-stock switch. An unavailable dish is shown and not
  /// orderable rather than hidden, so the desk can tell a guest it is off
  /// today instead of that it does not exist.
  final bool isAvailable;

  final bool isActive;
  final int sortOrder;

  /// The dish photo's filename, served under /menu-images — see
  /// menu.service.js's mapItem. Null for a dish with none.
  final String? image;
  final List<MenuPortion> portions;

  /// Sold by the piece and counted (cold drinks, ice creams). The count is on
  /// each size, or on the dish itself when it has none.
  final bool trackStock;
  final int? stockQty;
  final int? lowStockQty;

  const MenuItem({
    required this.id,
    this.categoryId = 0,
    this.name = '',
    this.description,
    this.price = 0,
    this.foodType,
    this.isAvailable = true,
    this.isActive = true,
    this.sortOrder = 0,
    this.image,
    this.portions = const [],
    this.trackStock = false,
    this.stockQty,
    this.lowStockQty,
  });

  factory MenuItem.fromJson(Map<String, dynamic> json) => MenuItem(
    id: asInt(json['id']),
    categoryId: asInt(json['categoryId']),
    name: asStringOrNull(json['name']) ?? '',
    description: asStringOrNull(json['description']),
    price: asNumOrNull(json['price']) ?? 0,
    foodType: asStringOrNull(json['foodType']),
    isAvailable: asBool(json['isAvailable']),
    isActive: asBool(json['isActive']),
    sortOrder: asInt(json['sortOrder']),
    image: asStringOrNull(json['image']),
    trackStock: asBool(json['trackStock']),
    stockQty: asIntOrNull(json['stockQty']),
    lowStockQty: asIntOrNull(json['lowStockQty']),
    portions: (json['portions'] as List? ?? const [])
        .map((e) => MenuPortion.fromJson(e as Map<String, dynamic>))
        .toList(),
  );

  /// A dish sold in sizes has no single price of its own — the portion carries
  /// it, and the server refuses a line that names one without the other.
  bool get hasPortions => portions.isNotEmpty;

  /// What to order at, given a chosen size.
  num priceFor(MenuPortion? portion) => portion?.price ?? price;

  /// What a card says about a counted dish; empty when it isn't counted.
  String get stockSummary {
    if (!trackStock) return '';
    if (!hasPortions) {
      return (stockQty ?? 0) == 0 ? 'Sold out' : '$stockQty left';
    }
    if (portions.every((p) => (p.stockQty ?? 0) == 0)) return 'Sold out';
    return portions.map((p) => '${p.label}: ${p.stockQty ?? 0}').join(' · ');
  }

  /// Whether this can be put on a ticket at all.
  bool get orderable => isActive && isAvailable;
}

/// One line of a counted dish's stock history.
class MenuStockMovement {
  final int id;
  final String portionLabel;
  final int change;
  final int balanceAfter;
  final String reason;
  final String? note;
  final String? createdAt;
  final int? orderNumber;
  final String? userName;

  const MenuStockMovement({
    required this.id,
    this.portionLabel = '',
    this.change = 0,
    this.balanceAfter = 0,
    this.reason = '',
    this.note,
    this.createdAt,
    this.orderNumber,
    this.userName,
  });

  factory MenuStockMovement.fromJson(Map<String, dynamic> json) => MenuStockMovement(
    id: asInt(json['id']),
    portionLabel: asStringOrNull(json['portionLabel']) ?? '',
    change: asInt(json['change']),
    balanceAfter: asInt(json['balanceAfter']),
    reason: asStringOrNull(json['reason']) ?? '',
    note: asStringOrNull(json['note']),
    createdAt: asStringOrNull(json['createdAt']),
    orderNumber: asIntOrNull(json['orderNumber']),
    userName: asStringOrNull(json['userName']),
  );
}

/// A section of the menu.
class MenuSection {
  final int id;
  final String name;
  final bool isActive;
  final int sortOrder;
  final List<MenuItem> items;

  const MenuSection({
    required this.id,
    this.name = '',
    this.isActive = true,
    this.sortOrder = 0,
    this.items = const [],
  });

  factory MenuSection.fromJson(Map<String, dynamic> json) => MenuSection(
    id: asInt(json['id']),
    name: asStringOrNull(json['name']) ?? '',
    isActive: asBool(json['isActive']),
    sortOrder: asInt(json['sortOrder']),
    items: (json['items'] as List? ?? const [])
        .map((e) => MenuItem.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

/// A table guests sit at.
///
/// [seats] and [qrToken] only matter to the setup screen (tables_panel.dart,
/// qr_codes_panel.dart) — the order-taking screens that first defined this
/// model never read either, so both default away rather than becoming
/// required and forcing a call site nobody asked to change.
class DiningTable {
  final int id;
  final String label;
  final bool isActive;
  final int? seats;

  /// The opaque id printed into this table's QR code — see qr.js's
  /// tableOrderUrl equivalent, [foodQrUrls] below.
  final String? qrToken;

  const DiningTable({
    required this.id,
    this.label = '',
    this.isActive = true,
    this.seats,
    this.qrToken,
  });

  factory DiningTable.fromJson(Map<String, dynamic> json) => DiningTable(
    id: asInt(json['id']),
    label: asStringOrNull(json['label']) ?? '',
    isActive: asBool(json['isActive']),
    seats: asIntOrNull(json['seats']),
    qrToken: asStringOrNull(json['qrToken']),
  );
}

/// GET/PATCH /menu/settings — the switches under Food setup > Settings.
///
/// [hasRooms] rides along read-only: it decides whether [foodRoomService] can
/// be turned on at all, but is set by Vengurla Tech at onboarding, never by
/// this screen — see foodSettingsSchema's own comment on the server.
class FoodSettings {
  final bool hasRooms;
  final bool servesFood;
  final bool foodRoomService;
  final bool foodTableService;

  const FoodSettings({
    this.hasRooms = false,
    this.servesFood = false,
    this.foodRoomService = false,
    this.foodTableService = false,
  });

  factory FoodSettings.fromJson(Map<String, dynamic> json) => FoodSettings(
    hasRooms: asBool(json['hasRooms']),
    servesFood: asBool(json['servesFood']),
    foodRoomService: asBool(json['foodRoomService']),
    foodTableService: asBool(json['foodTableService']),
  );

  FoodSettings copyWith({
    bool? servesFood,
    bool? foodRoomService,
    bool? foodTableService,
  }) => FoodSettings(
    hasRooms: hasRooms,
    servesFood: servesFood ?? this.servesFood,
    foodRoomService: foodRoomService ?? this.foodRoomService,
    foodTableService: foodTableService ?? this.foodTableService,
  );

  Map<String, dynamic> toJson() => {
    'servesFood': servesFood,
    'foodRoomService': foodRoomService,
    'foodTableService': foodTableService,
  };
}

/// One row's failure from POST /menu/import — named so the sheet can be
/// fixed and re-uploaded without redoing the rows that already landed.
class MenuImportRowError {
  final int row;
  final String? name;
  final String message;

  const MenuImportRowError({required this.row, this.name, required this.message});

  factory MenuImportRowError.fromJson(Map<String, dynamic> json) => MenuImportRowError(
    row: asInt(json['row']),
    name: asStringOrNull(json['name']),
    message: asStringOrNull(json['message']) ?? 'Could not import that row.',
  );
}

/// The outcome of importing a menu spreadsheet — mirrors menu.controller.js's
/// importMenuHandler response.
class MenuImportResult {
  final int created;
  final int updated;
  final int failed;
  final List<MenuImportRowError> errors;

  const MenuImportResult({
    this.created = 0,
    this.updated = 0,
    this.failed = 0,
    this.errors = const [],
  });

  factory MenuImportResult.fromJson(Map<String, dynamic> json) => MenuImportResult(
    created: asInt(json['created']),
    updated: asInt(json['updated']),
    failed: asInt(json['failed']),
    errors: (json['errors'] as List? ?? const [])
        .map((e) => MenuImportRowError.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

/// A line the desk is building on a counter order, before it is sent.
class OrderLineDraft {
  final MenuItem item;
  final MenuPortion? portion;
  int quantity;

  OrderLineDraft({required this.item, this.portion, this.quantity = 1});

  num get unitPrice => item.priceFor(portion);

  num get lineTotal => unitPrice * quantity;

  String get label =>
      portion == null ? item.name : '${item.name} · ${portion!.label}';

  /// The shape orderItemsSchema takes. portionId is left out entirely rather
  /// than sent null for a dish that has no sizes.
  Map<String, dynamic> toJson() => {
    'itemId': item.id,
    if (portion != null) 'portionId': portion!.id,
    'quantity': quantity,
  };
}
