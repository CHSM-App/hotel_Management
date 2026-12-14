import 'dart:ui' show Color;

/// Which online platform an online (OTA) booking came from. Aiosell sends the
/// channel in lowercase ("booking.com", "gommt"); these are the names a desk
/// would say, plus the one letter and the colour shown on the tape chart.
/// Mirrors frontend/src/pages/lodge/otaChannels.js, so a platform looks the
/// same on both apps.
class ChannelInfo {
  final String name;
  final String letter;
  final Color color;
  const ChannelInfo(this.name, this.letter, this.color);
}

const Map<String, ChannelInfo> _channels = {
  'booking.com': ChannelInfo('Booking.com', 'B', Color(0xFF1D5FA8)),
  'agoda': ChannelInfo('Agoda', 'A', Color(0xFF5B3FA0)),
  'airbnb': ChannelInfo('Airbnb', 'A', Color(0xFFC2185B)),
  'expedia': ChannelInfo('Expedia', 'E', Color(0xFFA36B00)),
  'goibibo': ChannelInfo('Goibibo', 'G', Color(0xFF0F8B8D)),
  'gommt': ChannelInfo('MakeMyTrip', 'M', Color(0xFFD6452F)),
  'makemytrip': ChannelInfo('MakeMyTrip', 'M', Color(0xFFD6452F)),
  'vrbo.com': ChannelInfo('Vrbo', 'V', Color(0xFF2C4A8A)),
  'hotels.com': ChannelInfo('Hotels.com', 'H', Color(0xFFB3261E)),
  'google.com': ChannelInfo('Google', 'G', Color(0xFF3C7A3C)),
  'easemytrip': ChannelInfo('EaseMyTrip', 'E', Color(0xFF0B7AA8)),
  'cleartrip': ChannelInfo('Cleartrip', 'C', Color(0xFFE0561B)),
  'ctrip': ChannelInfo('Trip.com', 'T', Color(0xFF1B5FD1)),
  'traveloka': ChannelInfo('Traveloka', 'T', Color(0xFF1F8BC9)),
  'hostelworld': ChannelInfo('Hostelworld', 'H', Color(0xFFE0701B)),
};

/// The platforms the desk can pick for a booking it types in itself. The keys
/// are the channel manager's, so one platform booking cannot be entered twice.
const kOtaPlatforms = <String>[
  'booking.com', 'gommt', 'goibibo', 'agoda', 'airbnb', 'expedia', 'cleartrip', 'easemytrip', 'ctrip', 'hostelworld',
];

/// A channel not listed still gets a chip: its first letter, in a neutral blue-grey.
ChannelInfo channelInfo(String? channel) {
  final key = (channel ?? '').toLowerCase();
  final known = _channels[key];
  if (known != null) return known;
  final name = (channel == null || channel.isEmpty) ? 'Online' : channel;
  return ChannelInfo(name, String.fromCharCode(name.runes.first).toUpperCase(), const Color(0xFF4A5A6A));
}

/// What the last part of an online rate plan code means for the guest.
String? mealPlanLabel(String? plan) => switch (plan) {
  'EP' => 'Room only',
  'CP' => 'Breakfast included',
  'MAP' => 'Breakfast and one more meal included',
  'AP' => 'All three meals included',
  null => null,
  final other => other,
};
