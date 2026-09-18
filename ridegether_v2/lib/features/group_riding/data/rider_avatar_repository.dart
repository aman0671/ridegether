import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../rides/data/ride_api.dart';

abstract interface class RiderAvatarPicker {
  Future<XFile?> pickImage(ImageSource source);

  Future<XFile?> retrieveLostImage();
}

class ImagePickerRiderAvatarPicker implements RiderAvatarPicker {
  ImagePickerRiderAvatarPicker([ImagePicker? picker])
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<XFile?> pickImage(ImageSource source) =>
      _picker.pickImage(source: source);

  @override
  Future<XFile?> retrieveLostImage() async {
    try {
      final result = await _picker.retrieveLostData();
      if (result.exception != null) throw result.exception!;
      return result.file ?? result.files?.last;
    } on UnimplementedError {
      return null;
    }
  }
}

abstract interface class RiderAvatarImageProcessor {
  Future<Uint8List> encodeJpeg(
    XFile file, {
    required int maxDimension,
    required int quality,
  });
}

class PackageRiderAvatarImageProcessor implements RiderAvatarImageProcessor {
  const PackageRiderAvatarImageProcessor();

  @override
  Future<Uint8List> encodeJpeg(
    XFile file, {
    required int maxDimension,
    required int quality,
  }) async {
    final decoded = image.decodeImage(await file.readAsBytes());
    if (decoded == null) {
      throw const RiderAvatarException('The selected photo could not be read.');
    }
    final oriented = image.bakeOrientation(decoded);
    final resized =
        oriented.width > maxDimension || oriented.height > maxDimension
        ? oriented.width >= oriented.height
              ? image.copyResize(oriented, width: maxDimension)
              : image.copyResize(oriented, height: maxDimension)
        : oriented;
    resized.exif.clear();
    resized.iccProfile = null;
    resized.textData = null;
    return image.encodeJpg(resized, quality: quality);
  }
}

abstract interface class RiderAvatarStorage {
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  });

  Future<Uint8List> download({required String bucket, required String path});
}

class SupabaseRiderAvatarStorage implements RiderAvatarStorage {
  SupabaseRiderAvatarStorage(this._client);

  final SupabaseClient _client;

  @override
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {
    await _client.storage
        .from(bucket)
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: upsert),
        );
  }

  @override
  Future<Uint8List> download({required String bucket, required String path}) =>
      _client.storage.from(bucket).download(path);
}

class RiderAvatarException implements Exception {
  const RiderAvatarException(this.message);

  final String message;

  @override
  String toString() => message;
}

class RiderAvatarRepository {
  factory RiderAvatarRepository({
    required RiderAvatarPicker picker,
    required RiderAvatarStorage storage,
    required RiderAvatarImageProcessor processor,
    required RideApi rideApi,
    required String? Function() authenticatedUserId,
  }) => RiderAvatarRepository._(
    picker,
    storage,
    processor,
    rideApi,
    authenticatedUserId,
  );

  RiderAvatarRepository._(
    this._picker,
    this._storage,
    this._processor,
    this._rideApi,
    this._authenticatedUserId,
  );

  static const _bucket = 'ride-avatars';
  static const _maxDimension = 512;
  static const _jpegQuality = 82;
  static const _maxBytes = 2 * 1024 * 1024;

  final RiderAvatarPicker _picker;
  final RiderAvatarStorage _storage;
  final RiderAvatarImageProcessor _processor;
  final RideApi _rideApi;
  final String? Function() _authenticatedUserId;
  final Map<String, Uint8List> _cache = {};

  XFile? _selected;
  int _selectionOperationGeneration = 0;
  int _selectionVersion = 0;
  int _sessionGeneration = 0;
  Future<void> _uploadQueue = Future<void>.value();

  bool get hasSelected => _selected != null;

  Future<Uint8List?> pick(ImageSource source) async {
    final operation = ++_selectionOperationGeneration;
    try {
      final selected = await _picker.pickImage(source);
      if (!_isCurrentSelectionOperation(operation) || selected == null) {
        return null;
      }
      final preview = await selected.readAsBytes();
      if (!_isCurrentSelectionOperation(operation)) return null;
      _selected = selected;
      _selectionVersion++;
      return preview;
    } catch (error, stackTrace) {
      if (!_isCurrentSelectionOperation(operation)) return null;
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<Uint8List?> recoverLost() async {
    final operation = ++_selectionOperationGeneration;
    try {
      final recovered = await _picker.retrieveLostImage();
      if (!_isCurrentSelectionOperation(operation) || recovered == null) {
        return null;
      }
      final preview = await recovered.readAsBytes();
      if (!_isCurrentSelectionOperation(operation)) return null;
      _selected = recovered;
      _selectionVersion++;
      return preview;
    } catch (error, stackTrace) {
      if (!_isCurrentSelectionOperation(operation)) return null;
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  bool _isCurrentSelectionOperation(int operation) =>
      operation == _selectionOperationGeneration;

  void clearSelected() {
    _selectionOperationGeneration++;
    _selectionVersion++;
    _selected = null;
  }

  void removeSelected() => clearSelected();

  void beginSession({bool clearPendingSelection = false}) {
    _sessionGeneration++;
    _cache.clear();
    if (clearPendingSelection) clearSelected();
  }

  void clearSessionCache() {
    _sessionGeneration++;
    _cache.clear();
  }

  Future<void> uploadSelected(String rideId) async {
    final selected = _selected;
    if (selected == null) return;
    final selectionVersion = _selectionVersion;
    final sessionGeneration = _sessionGeneration;
    final operation = _uploadQueue.then<void>(
      (_) => _upload(rideId, selected, selectionVersion, sessionGeneration),
    );
    _uploadQueue = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return operation;
  }

  Future<void> _upload(
    String rideId,
    XFile selected,
    int selectionVersion,
    int sessionGeneration,
  ) async {
    try {
      final userId = _authenticatedUserId();
      if (userId == null || userId.isEmpty) {
        throw const RiderAvatarException('Sign in before uploading a photo.');
      }
      final bytes = await _processor.encodeJpeg(
        selected,
        maxDimension: _maxDimension,
        quality: _jpegQuality,
      );
      if (bytes.length > _maxBytes) {
        throw const RiderAvatarException('The selected photo is too large.');
      }
      final path = '$userId/avatar.jpg';
      await _storage.upload(
        bucket: _bucket,
        path: path,
        bytes: bytes,
        contentType: 'image/jpeg',
        upsert: true,
      );
      if (_sessionGeneration == sessionGeneration) {
        _cache[path] = bytes;
      }
      await _rideApi.setAvatar(rideId, path);
    } finally {
      if (_selectionVersion == selectionVersion &&
          identical(_selected, selected)) {
        clearSelected();
      }
    }
  }

  Future<Uint8List?> load(String avatarPath) async {
    final cached = _cache[avatarPath];
    if (cached != null) return cached;
    final sessionGeneration = _sessionGeneration;
    try {
      final bytes = await _storage.download(bucket: _bucket, path: avatarPath);
      if (_sessionGeneration == sessionGeneration) {
        _cache[avatarPath] = bytes;
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
