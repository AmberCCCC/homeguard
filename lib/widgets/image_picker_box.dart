import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/photo_shrink.dart';
import '../theme/app_theme.dart';

/// A tap-to-capture box used by the AI Safety Inspector, Appliance
/// Passport nameplate capture, and the Floor Plan photo picker. Offers
/// both "Take Photo" and "Choose from Gallery" per Use Case flows that
/// say the homeowner "captures a photograph".
class ImagePickerBox extends StatelessWidget {
  final Uint8List? bytes;
  final String placeholderTitle;
  final String placeholderSubtitle;
  final ValueChanged<Uint8List> onPicked;
  final double height;

  const ImagePickerBox({
    super.key,
    required this.bytes,
    required this.onPicked,
    this.placeholderTitle = 'Choose a photo',
    this.placeholderSubtitle = 'Use your camera or select an existing image.',
    this.height = 230,
  });

  Future<void> _pick(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Take photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      // Kept small deliberately: the picked image is base64-encoded and
      // stored directly on its Firestore document (Section 2.3.2 note in
      // lib/models/models.dart), which caps out at 1 MiB per document.
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1024,
        imageQuality: 60,
      );
      if (file == null) return;
      final data = await shrinkPhoto(await file.readAsBytes());
      onPicked(data);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not access camera/gallery.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _pick(context),
      child: Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.offWhite,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: AppColors.line2,
            style: BorderStyle.solid,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: bytes != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(bytes!, fit: BoxFit.cover),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: FilledButton.icon(
                      onPressed: () => _pick(context),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retake'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            // Scrollable so the placeholder never overflows a short box.
            : Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.add_a_photo_rounded,
                        size: 34,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        placeholderTitle,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          placeholderSubtitle,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: () => _pick(context),
                        child: const Text('Choose Image'),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
