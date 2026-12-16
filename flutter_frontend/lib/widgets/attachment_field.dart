import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../screens/food/menu_panel.dart' show showDishPhoto;
import '../screens/theme.dart';
import 'photo_source_sheet.dart';

/// The one receipt/bill control: a tile that asks camera or device, takes an
/// image or a PDF, and shows what is attached.
class AttachmentField extends StatelessWidget {
  final XFile? file;

  /// Something is already stored against the record (when editing).
  final bool hasExisting;

  /// "Add the receipt", "Add the bill"…
  final String title;
  final ValueChanged<XFile> onPicked;

  const AttachmentField({
    super.key,
    required this.file,
    required this.title,
    required this.onPicked,
    this.hasExisting = false,
  });

  Future<void> _pick(BuildContext context) async {
    final picked = await pickPhoto(context, title: title, subtitle: 'An image or a PDF, up to 5 MB', allowPdf: true);
    if (picked != null) onPicked(picked);
  }

  @override
  Widget build(BuildContext context) {
    final picked = file;
    final isPdf = picked != null && picked.path.toLowerCase().endsWith('.pdf');
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(AppTheme.rMedium),
      child: Container(
        padding: const EdgeInsets.all(AppTheme.s12),
        decoration: BoxDecoration(
          color: AppTheme.accent.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(AppTheme.rMedium),
          border: Border.all(color: AppTheme.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            if (picked != null && !isPdf)
              GestureDetector(
                onTap: () => showDishPhoto(context, title, FileImage(File(picked.path))),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.rSmall),
                  child: Image.file(File(picked.path), width: 44, height: 44, fit: BoxFit.cover),
                ),
              )
            else
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(AppTheme.rSmall)),
                child: Icon(
                  isPdf
                      ? Icons.picture_as_pdf_rounded
                      : hasExisting
                          ? Icons.receipt_long_rounded
                          : Icons.add_a_photo_outlined,
                  color: AppTheme.accent,
                  size: 20,
                ),
              ),
            const SizedBox(width: AppTheme.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    picked != null ? 'File attached' : (hasExisting ? 'File on record' : title),
                    style: const TextStyle(color: AppTheme.heading, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    picked?.name ?? (hasExisting ? 'Tap to replace it' : 'Camera or device, image or PDF'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppTheme.muted, size: 20),
          ],
        ),
      ),
    );
  }
}
