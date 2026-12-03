import 'json.dart';

/// The owner's side of online bookings (Aiosell): what GET /channel returns.
/// Mirrors the web's ChannelManagerPanel.jsx.
class ChannelRoomMap {
  final String roomCode;
  final int? categoryId;
  final String rateplanCodes;

  const ChannelRoomMap({required this.roomCode, this.categoryId, this.rateplanCodes = ''});

  factory ChannelRoomMap.fromJson(Map<String, dynamic> json) => ChannelRoomMap(
    roomCode: asStringOrNull(json['roomCode']) ?? '',
    categoryId: asIntOrNull(json['categoryId']),
    rateplanCodes: asStringOrNull(json['rateplanCodes']) ?? '',
  );

  Map<String, dynamic> toJson() => {
    'roomCode': roomCode.trim(),
    'categoryId': categoryId,
    'rateplanCodes': rateplanCodes,
  };

  ChannelRoomMap copyWith({String? roomCode, int? categoryId, bool clearCategory = false, String? rateplanCodes}) =>
      ChannelRoomMap(
        roomCode: roomCode ?? this.roomCode,
        categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
        rateplanCodes: rateplanCodes ?? this.rateplanCodes,
      );
}

class ChannelConnection {
  final String hotelCode;
  final bool isEnabled;
  final String? lastSyncAt;
  final String? lastError;
  final String? lastErrorAt;
  final int errorCount;

  const ChannelConnection({
    required this.hotelCode,
    required this.isEnabled,
    this.lastSyncAt,
    this.lastError,
    this.lastErrorAt,
    this.errorCount = 0,
  });

  factory ChannelConnection.fromJson(Map<String, dynamic> json) => ChannelConnection(
    hotelCode: asStringOrNull(json['hotelCode']) ?? '',
    isEnabled: asBool(json['isEnabled']),
    lastSyncAt: asStringOrNull(json['lastSyncAt']),
    lastError: asStringOrNull(json['lastError']),
    lastErrorAt: asStringOrNull(json['lastErrorAt']),
    errorCount: asInt(json['errorCount']),
  );
}

class ChannelCategory {
  final int id;
  final String name;
  const ChannelCategory(this.id, this.name);
  factory ChannelCategory.fromJson(Map<String, dynamic> json) =>
      ChannelCategory(asInt(json['id']), asStringOrNull(json['name']) ?? '');
}

/// An online booking that could not be placed, waiting for the desk.
class ChannelAttention {
  final int id;
  final String? channel;
  final String? bookingId;
  final String? action;
  final String? message;
  final String? receivedAt;

  const ChannelAttention({required this.id, this.channel, this.bookingId, this.action, this.message, this.receivedAt});

  factory ChannelAttention.fromJson(Map<String, dynamic> json) => ChannelAttention(
    id: asInt(json['id']),
    channel: asStringOrNull(json['channel']),
    bookingId: asStringOrNull(json['bookingId']),
    action: asStringOrNull(json['action']),
    message: asStringOrNull(json['message']),
    receivedAt: asStringOrNull(json['receivedAt']),
  );
}

class ChannelState {
  final bool configured;
  final ChannelConnection? connection;
  final List<ChannelRoomMap> maps;
  final List<ChannelCategory> categories;
  final List<ChannelAttention> attention;

  const ChannelState({
    required this.configured,
    this.connection,
    this.maps = const [],
    this.categories = const [],
    this.attention = const [],
  });

  factory ChannelState.fromJson(Map<String, dynamic> json) => ChannelState(
    configured: asBool(json['configured']),
    connection: json['connection'] is Map
        ? ChannelConnection.fromJson(Map<String, dynamic>.from(json['connection'] as Map))
        : null,
    maps: [
      for (final m in (json['maps'] as List? ?? const [])) ChannelRoomMap.fromJson(Map<String, dynamic>.from(m as Map)),
    ],
    categories: [
      for (final c in (json['categories'] as List? ?? const []))
        ChannelCategory.fromJson(Map<String, dynamic>.from(c as Map)),
    ],
    attention: [
      for (final a in (json['attention'] as List? ?? const []))
        ChannelAttention.fromJson(Map<String, dynamic>.from(a as Map)),
    ],
  );
}

/// What GET /channel/attention-count returns: the red number on the menu.
class ChannelAttentionCount {
  final int count;
  final bool pushFailing;
  const ChannelAttentionCount({this.count = 0, this.pushFailing = false});

  factory ChannelAttentionCount.fromJson(Map<String, dynamic> json) =>
      ChannelAttentionCount(count: asInt(json['count']), pushFailing: asBool(json['pushFailing']));

  int get badge => count + (pushFailing ? 1 : 0);
}
