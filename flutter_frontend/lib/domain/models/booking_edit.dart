/// One change made to a booking after it was created.
class BookingEdit {
  final String kind;
  final DateTime? at;
  final String? userName;
  final String? device;

  /// Ready to print: "Phone: 90… → 91…".
  final List<String> changes;

  const BookingEdit({
    required this.kind,
    this.at,
    this.userName,
    this.device,
    this.changes = const [],
  });

  static String _show(Object? v) => v == null || '$v'.isEmpty ? '—' : '$v';

  factory BookingEdit.fromJson(Map<String, dynamic> json) => BookingEdit(
    kind: json['kind']?.toString() ?? 'EDIT',
    at: DateTime.tryParse(json['at']?.toString() ?? '')?.toLocal(),
    userName: json['userName']?.toString(),
    device: json['device']?.toString(),
    changes: [
      for (final c in (json['changes'] as List? ?? []))
        c['from'] == null
            ? '${c['field']}: ${_show(c['to'])}'
            : '${c['field']}: ${_show(c['from'])} → ${_show(c['to'])}',
    ],
  );
}
