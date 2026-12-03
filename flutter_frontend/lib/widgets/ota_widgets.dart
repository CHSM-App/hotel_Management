import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/models/ota_channel.dart';

export '../domain/models/ota_channel.dart';

/// The platform's name as a pill, for places with room to say it. Draws
/// nothing for a booking made at the desk, so it only ever means "online".
class OtaPill extends StatelessWidget {
  final bool isOta;
  final String? channel;
  const OtaPill({super.key, required this.isOta, required this.channel});

  @override
  Widget build(BuildContext context) {
    if (!isOta) return const SizedBox.shrink();
    final info = channelInfo(channel);
    return Tooltip(
      message: 'Booked online through ${info.name}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: Color.alphaBlend(info.color.withValues(alpha: 0.10), Colors.white),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: info.color),
        ),
        child: Text(
          info.name,
          style: TextStyle(color: info.color, fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// The one-letter chip on a stay's first night in the tape chart.
class OtaChip extends StatelessWidget {
  final String? channel;
  final double size;
  const OtaChip({super.key, required this.channel, this.size = 15});

  @override
  Widget build(BuildContext context) {
    final info = channelInfo(channel);
    return Container(
      width: size + 2,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: info.color,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: Text(
        info.letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.7,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}

/// The platform's own booking number, which staff quote when they call the OTA
/// or the guest. Tapping copies it, for pasting into the OTA's extranet.
class OtaRef extends StatefulWidget {
  final String? channel;
  final String? externalBookingId;
  final String? cmBookingId;
  final bool withItinerary;
  const OtaRef({
    super.key,
    required this.channel,
    required this.externalBookingId,
    this.cmBookingId,
    this.withItinerary = false,
  });

  @override
  State<OtaRef> createState() => _OtaRefState();
}

class _OtaRefState extends State<OtaRef> {
  bool _copied = false;

  Future<void> _copy() async {
    final id = widget.externalBookingId;
    if (id == null) return;
    await Clipboard.setData(ClipboardData(text: id));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.externalBookingId;
    if (id == null || id.isEmpty) return const SizedBox.shrink();
    final info = channelInfo(widget.channel);
    final itinerary = widget.withItinerary &&
        widget.cmBookingId != null &&
        widget.cmBookingId!.isNotEmpty &&
        widget.cmBookingId != id;
    const muted = Color(0xFF566676);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text('${info.name} ref', style: const TextStyle(fontSize: 12, color: muted)),
        InkWell(
          onTap: _copy,
          borderRadius: BorderRadius.circular(4),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF9FB3C8)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(id, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: muted)),
          ),
        ),
        if (_copied)
          const Text('Copied', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF17683A))),
        if (itinerary) Text('Itinerary ${widget.cmBookingId}', style: const TextStyle(fontSize: 12, color: Color(0xFF7A8A99))),
      ],
    );
  }
}
