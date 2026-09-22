import 'dart:typed_data';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/rider_avatar_repository.dart';

class AvatarPickerField extends StatefulWidget {
  const AvatarPickerField({super.key, required this.repository});

  final RiderAvatarRepository repository;

  @override
  State<AvatarPickerField> createState() => _AvatarPickerFieldState();
}

class _AvatarPickerFieldState extends State<AvatarPickerField> {
  Uint8List? _preview;
  String? _error;
  bool _isPicking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_recoverLost());
  }

  Future<void> _recoverLost() async {
    try {
      final preview = await widget.repository.recoverLost();
      if (mounted && preview != null) setState(() => _preview = preview);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not restore your photo. You can continue without it.',
        );
      }
    }
  }

  Future<void> _pick(ImageSource source) async {
    if (_isPicking) return;
    setState(() {
      _isPicking = true;
      _error = null;
    });
    try {
      final preview = await widget.repository.pick(source);
      if (mounted && preview != null) setState(() => _preview = preview);
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error = 'Could not add that photo. You can continue without it.',
        );
      }
    } finally {
      if (mounted) setState(() => _isPicking = false);
    }
  }

  void _remove() {
    widget.repository.removeSelected();
    setState(() {
      _preview = null;
      _error = null;
    });
  }

  @override
  void dispose() {
    widget.repository.removeSelected();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Profile photo (optional)',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        if (_preview != null) ...[
          Container(
            width: 78,
            height: 78,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
              ),
            ),
            child: Center(
              child: ClipOval(
                child: Image.memory(
                  _preview!,
                  key: const Key('avatarPreview'),
                  width: 72,
                  height: 72,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox.square(
                        dimension: 72,
                        child: Icon(Icons.person),
                      ),
                ),
              ),
            ),
          ),
          TextButton.icon(
            key: const Key('avatarRemoveButton'),
            onPressed: _isPicking ? null : _remove,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove photo'),
          ),
        ],
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('avatarCameraButton'),
              onPressed: _isPicking ? null : () => _pick(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Camera'),
            ),
            OutlinedButton.icon(
              key: const Key('avatarGalleryButton'),
              onPressed: _isPicking ? null : () => _pick(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Gallery'),
            ),
          ],
        ),
        if (_error != null)
          Text(
            _error!,
            key: const Key('avatarPickerError'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
