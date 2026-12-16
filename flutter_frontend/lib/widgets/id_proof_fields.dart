import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../domain/models/draft.dart';
import '../screens/rooms/room_form_pieces.dart';
import '../screens/theme.dart';
import 'neu.dart';
import 'id_stitch.dart';
import 'photo_source_sheet.dart';
import 'windows_camera.dart';

/// Lets the desk take an ID proof photo with the camera or pull one from the
/// gallery — the same either-or the web form gets from its file input's own
/// camera affordance, offered explicitly here since a phone has both and no
/// single tap picks between them.
Future<XFile?> pickIdProofPhoto(BuildContext context) async {
  final source = await showPhotoSourceSheet(
    context,
    title: 'Upload ID proof',
    subtitle: Platform.isWindows
        ? 'Use the webcam or pick a file'
        : 'Take a photo or pick one from your gallery',
  );
  if (source == null || !context.mounted) return null;

  Future<XFile?> pickOne() => pickFromSource(context, source, title: 'Capture ID');

  final front = await pickOne();
  if (front == null || !context.mounted) return front;
  return _withBackSide(context, front, pickOne);
}

Future<bool> _ask(
  BuildContext context,
  String title,
  String question, {
  required String no,
  required String yes,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(question),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(no),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// One document slot holds both sides: a back photo is joined to the front.
Future<XFile> _withBackSide(
  BuildContext context,
  XFile front,
  Future<XFile?> Function() pickOne,
) async {
  final addBack = await _ask(
    context,
    'Front captured',
    'Capture the back side of the same card too?',
    no: 'No back side',
    yes: 'Capture back side',
  );
  if (!addBack || !context.mounted) return front;
  final back = await pickOne();
  if (back == null) return front;
  return await stitchIdSides([front, back]) ?? front;
}

/// The cards taken so far, each removable (which edits [cards]); tapping one
/// opens it full size. True means "scan another".
Future<bool> reviewScanCards(BuildContext context, List<XFile> cards) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final s = cards.length == 1 ? '' : 's';
          return AlertDialog(
            title: Text('${cards.length} card$s captured'),
            content: Wrap(
              spacing: AppTheme.s12,
              runSpacing: AppTheme.s12,
              children: [
                for (final card in cards)
                  PhotoThumb(
                    key: ObjectKey(card),
                    imageProvider: FileImage(File(card.path)),
                    title: 'ID card',
                    onRemove: () => setState(() => cards.remove(card)),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(cards.isEmpty ? 'Cancel' : 'Read ID$s'),
              ),
              if (cards.length < kMaxScanPhotos)
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Scan another card'),
                ),
            ],
          );
        },
      ),
    ) ??
    false;

/// Many ID photos in one go, for the AI scan — gallery multi-select (or the
/// native file dialog on Windows, or several webcam shots there).
/// Capped at [kMaxScanPhotos]: 10 cards, front and back.
const kMaxScanPhotos = 20;

Future<List<XFile>> pickIdScanPhotos(BuildContext context) async {
  final source = await showPhotoSourceSheet(
    context,
    title: 'Scan ID cards',
    subtitle: Platform.isWindows
        ? 'Use the webcam, or pick many files'
        : 'Take a photo, or pick many from your gallery',
  );
  if (source == null || !context.mounted) return [];
  if (source == ImageSource.camera) {
    Future<XFile?> shoot() async {
      if (!Platform.isWindows) {
        return ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 85,
          maxWidth: 1600,
        );
      }
      final shots = await captureWithWindowsCamera(
        context,
        title: 'Scan ID cards',
      );
      return shots.isEmpty ? null : shots.first;
    }

    final cards = <XFile>[];
    while (true) {
      final front = await shoot();
      if (!context.mounted) return [];
      // Backing out of the camera still reviews the cards already taken.
      if (front != null) {
        cards.add(await _withBackSide(context, front, shoot));
        if (!context.mounted) return [];
      }
      if (cards.isEmpty) break;
      final more = await reviewScanCards(context, cards);
      if (!context.mounted) return [];
      if (!more) break;
    }
    return cards;
  }
  if (Platform.isWindows) {
    final r = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
    );
    return [
      for (final f in r?.files ?? const <PlatformFile>[])
        if (f.path != null) XFile(f.path!),
    ];
  }
  return ImagePicker().pickMultiImage(imageQuality: 85, maxWidth: 1600);
}

/// One glyph per [kIdProofTypes] entry — purely decorative, so a type with
/// no obvious icon (anything added later, or "Other") just falls back to a
/// generic card glyph rather than the map needing an entry for it.
IconData _idProofIcon(String key) {
  switch (key) {
    case 'AADHAAR':
      return Icons.fingerprint;
    case 'PAN':
      return Icons.badge_outlined;
    case 'PASSPORT':
      return Icons.menu_book_outlined;
    case 'DRIVING_LICENSE':
      return Icons.directions_car_filled_outlined;
    case 'VOTER_ID':
      return Icons.how_to_vote_outlined;
    default:
      return Icons.credit_card_outlined;
  }
}

/// Width at which [leading] fields plus the type, number and photo fit on one
/// line: about 142px a flexible column (130 and its gap) and the 180px photo.
double idProofOneLineWidth(int leading) => 142.0 * (leading + 2) + 180;

/// The ID proof type/number/photo trio, used both for the primary guest on
/// the booking form and for every additional guest row — here and at
/// check-in alike.
class IdProofFields extends StatelessWidget {
  final String? type;
  final TextEditingController number;
  final ValueChanged<String?> onType;

  /// Only the additional guests need this: their number lives on a draft
  /// object rather than being read off a controller at submit time.
  final ValueChanged<String>? onNumber;

  /// True on a walk-in, where the guest is at the desk and the ID is taken now.
  final bool required;

  /// Shown under the dropdown once a submit was tried and no type was
  /// chosen — the web form marks the type itself required (not the number:
  /// either the number or a document is enough), so this is the one field
  /// in the pair that carries a message.
  final String? errorText;

  /// Shown under the ID number box itself, once a submit was tried and a
  /// walk-in was left without one — the same place every other required
  /// field's message lands, rather than a snackbar the desk has to connect
  /// back to the box themselves.
  final String? numberErrorText;

  /// A photo of the document, taken or picked this session. Either this or
  /// [number] is enough — the same "one is enough, both is better" rule the
  /// web form's own pair of fields carries.
  final XFile? file;
  final ValueChanged<XFile?>? onFile;

  /// Set when a document is already stored for this guest (picked from the
  /// suggestions, or on the stay being edited): shows a View link instead of
  /// asking for the photo again. A newly picked [file] still takes precedence.
  final VoidCallback? onViewStored;

  /// Fields (name, mobile) that share the row with the ID trio when there is
  /// room for all of them; below that they sit on a row of their own above it.
  final List<Widget> leading;

  const IdProofFields({
    this.leading = const [],
    super.key,
    required this.type,
    required this.number,
    required this.onType,
    this.onNumber,
    this.required = false,
    this.errorText,
    this.numberErrorText,
    this.file,
    this.onFile,
    this.onViewStored,
  });

  /// One label style for all three columns, so their boxes start on one line
  /// (the type label used a smaller size than NeuField's, which pushed the
  /// ID number box a couple of pixels lower).
  Widget _label(BuildContext context, String text, {bool star = false}) =>
      Text.rich(
        TextSpan(
          text: text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: AppTheme.heading,
            fontWeight: FontWeight.w700,
            fontSize: RoomyForm.on(context) ? 13.5 : null,
          ),
          children: star
              ? const [
                  TextSpan(
                    text: ' *',
                    style: TextStyle(
                      color: AppTheme.danger,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ]
              : null,
        ),
      );

  static const _docWidth = 180.0;

  /// View and Replace for a stored document: one box, split in two, the same
  /// height as the fields beside it.
  Widget _storedActions(BuildContext context) {
    final edge = AppTheme.accent.withValues(alpha: 0.55);
    Widget half(IconData icon, String label, VoidCallback onTap) => Expanded(
      child: InkWell(
        onTap: onTap,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: AppTheme.accent),
            const SizedBox(width: AppTheme.s4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.accent,
                  fontWeight: FontWeight.w700,
                  fontSize: RoomyForm.fs(context, 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Material(
      color: AppTheme.accent.withValues(alpha: 0.08),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rSmall),
        side: BorderSide(color: edge),
      ),
      child: SizedBox(
        height: RoomyForm.height(context, 40),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            half(Icons.visibility_outlined, 'View', onViewStored!),
            VerticalDivider(width: 1, thickness: 1, color: edge),
            half(Icons.sync_rounded, 'Replace', () async {
              final picked = await pickIdProofPhoto(context);
              if (picked != null) onFile!(picked);
            }),
          ],
        ),
      ),
    );
  }

  Widget _typePart(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(context, 'ID proof', star: required),
      SizedBox(height: RoomyForm.on(context) ? 6 : AppTheme.s4),
      SizedBox(
        height: RoomyForm.height(context, 40),
        child: NeuPressed(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.s12),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String?>(
              value: type,
              isExpanded: true,
              isDense: true,
              borderRadius: BorderRadius.circular(AppTheme.rMedium),
              dropdownColor: AppTheme.card,
              elevation: 3,
              itemHeight: 48,
              icon: const Icon(
                Icons.keyboard_arrow_down_rounded,
                color: AppTheme.muted,
              ),
              hint: Row(
                children: [
                  const Icon(
                    Icons.badge_outlined,
                    size: 18,
                    color: AppTheme.muted,
                  ),
                  const SizedBox(width: AppTheme.s8),
                  Flexible(
                    child: Text(
                      required ? 'Choose one' : 'Not recorded',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.muted,
                        fontSize: RoomyForm.fs(context, 14),
                      ),
                    ),
                  ),
                ],
              ),
              selectedItemBuilder: (context) => [
                if (!required)
                  const Row(
                    children: [
                      Icon(
                        Icons.badge_outlined,
                        size: 18,
                        color: AppTheme.muted,
                      ),
                      SizedBox(width: AppTheme.s8),
                      Flexible(
                        child: Text(
                          'Not recorded',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: AppTheme.muted, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                for (final e in kIdProofTypes.entries)
                  Row(
                    children: [
                      Icon(
                        _idProofIcon(e.key),
                        size: 18,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: AppTheme.s8),
                      Flexible(
                        child: Text(
                          e.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppTheme.heading,
                            fontSize: RoomyForm.fs(context, 14),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
              items: [
                // "Not recorded" is not on offer where an ID is required —
                // a walk-in has to carry one.
                if (!required)
                  const DropdownMenuItem<String?>(
                    child: Text(
                      'Not recorded',
                      style: TextStyle(color: AppTheme.muted),
                    ),
                  ),
                for (final e in kIdProofTypes.entries)
                  DropdownMenuItem<String?>(
                    value: e.key,
                    child: _IdProofMenuRow(
                      icon: _idProofIcon(e.key),
                      label: e.value,
                      selected: e.key == type,
                    ),
                  ),
              ],
              onChanged: onType,
            ),
          ),
        ),
      ),
      if (errorText != null) ...[
        const SizedBox(height: AppTheme.s4),
        Text(
          errorText!,
          style: const TextStyle(color: AppTheme.danger, fontSize: 12),
        ),
      ],
    ],
  );

  Widget _numberPart(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NeuField(
        controller: number,
        label: 'ID number',
        required: required,
        errorText: numberErrorText,
        maxLength: 40,
        onChanged: onNumber,
        dense: true,
      ),
      if (!required && numberErrorText == null) ...[
        const SizedBox(height: AppTheme.s4),
        Text('Not required', style: Theme.of(context).textTheme.bodySmall),
      ],
    ],
  );

  Widget _docPart(BuildContext context, {bool wide = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (file == null && onViewStored != null)
        Row(
          children: [
            Flexible(child: _label(context, 'Photo')),
            const SizedBox(width: AppTheme.s8),
            const Icon(
              Icons.check_circle_rounded,
              size: 14,
              color: AppTheme.accent,
            ),
            const SizedBox(width: AppTheme.s4),
            Text('On file', style: Theme.of(context).textTheme.bodySmall),
          ],
        )
      else
        _label(context, 'Photo (optional)'),
      SizedBox(height: RoomyForm.on(context) ? 6 : AppTheme.s4),
      if (file != null)
        PhotoThumb(
          imageProvider: FileImage(File(file!.path)),
          title: 'ID proof',
          onRemove: () => onFile!(null),
        )
      else if (onViewStored != null)
        _storedActions(context)
      else if (wide)
        // A button the height of the fields beside it, not a 72px tile.
        GestureDetector(
          onTap: () async {
            final picked = await pickIdProofPhoto(context);
            if (picked != null) onFile!(picked);
          },
          child: Container(
            height: RoomyForm.height(context, 40),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppTheme.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppTheme.rSmall),
              border: Border.all(
                color: AppTheme.accent.withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.add_a_photo_outlined,
                  color: AppTheme.accent,
                  size: 18,
                ),
                const SizedBox(width: AppTheme.s8),
                Text(
                  'Add photo',
                  style: TextStyle(
                    color: AppTheme.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: RoomyForm.fs(context, 13),
                  ),
                ),
              ],
            ),
          ),
        )
      else
        AddPhotoTile(
          onTap: () async {
            final picked = await pickIdProofPhoto(context);
            if (picked != null) onFile!(picked);
          },
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        const gap = SizedBox(width: AppTheme.s12);
        // Everything on one line: [leading…] type, number, photo.
        if (leading.isNotEmpty && w >= idProofOneLineWidth(leading.length)) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in leading) ...[Expanded(child: l), gap],
              Expanded(child: _typePart(context)),
              gap,
              Expanded(child: _numberPart(context)),
              if (onFile != null) ...[
                gap,
                SizedBox(
                  width: _docWidth,
                  child: _docPart(context, wide: true),
                ),
              ],
            ],
          );
        }
        // With the width for it, the three sit on one row — type, number and
        // the document photo — so a guest's ID takes one line of the form
        // instead of a stack of them. All three always show: the number and
        // photo no longer wait for a type to be picked.
        // Under a row of three fields (name, mobile, address) the trio takes
        // three equal columns, so every box sits under the one above it
        // instead of drifting by the fixed photo width.
        final aligned = leading.length == 3;
        final Widget trio = w >= 560
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _typePart(context)),
                  gap,
                  Expanded(child: _numberPart(context)),
                  if (onFile != null) ...[
                    gap,
                    if (aligned)
                      Expanded(child: _docPart(context, wide: true))
                    else
                      SizedBox(
                        width: _docWidth,
                        child: _docPart(context, wide: true),
                      ),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _typePart(context),
                  const SizedBox(height: AppTheme.s4),
                  _numberPart(context),
                  if (onFile != null) ...[
                    const SizedBox(height: AppTheme.s4),
                    _docPart(context),
                  ],
                ],
              );
        if (leading.isEmpty) return trio;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (w >= 520)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < leading.length; i++) ...[
                    if (i > 0) gap,
                    Expanded(child: leading[i]),
                  ],
                ],
              )
            else
              for (final l in leading) ...[
                l,
                const SizedBox(height: AppTheme.s4),
              ],
            const SizedBox(height: AppTheme.s4),
            trio,
          ],
        );
      },
    );
  }
}

/// A menu row for the ID proof dropdown: an icon badge in a tinted circle,
/// the label, and a trailing check on whichever type is already picked — so
/// the open menu reads at a glance instead of as a plain text list.
class _IdProofMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;

  const _IdProofMenuRow({
    required this.icon,
    required this.label,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accent
                : AppTheme.accent.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            size: 16,
            color: selected ? Colors.white : AppTheme.accent,
          ),
        ),
        const SizedBox(width: AppTheme.s12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppTheme.heading : AppTheme.text,
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
        if (selected)
          const Icon(Icons.check_rounded, size: 18, color: AppTheme.accent),
      ],
    );
  }
}
