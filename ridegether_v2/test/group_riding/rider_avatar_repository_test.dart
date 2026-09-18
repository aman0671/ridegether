import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:ridegether_v2/features/group_riding/data/rider_avatar_repository.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class FakeAvatarPicker implements RiderAvatarPicker {
  FakeAvatarPicker(this.file);

  final XFile? file;
  final sources = <ImageSource>[];

  @override
  Future<XFile?> pickImage(ImageSource source) async {
    sources.add(source);
    return file;
  }
}

class FakeAvatarProcessor implements RiderAvatarImageProcessor {
  FakeAvatarProcessor(this.output);

  final Uint8List output;
  XFile? file;
  int? maxDimension;
  int? quality;

  @override
  Future<Uint8List> encodeJpeg(
    XFile file, {
    required int maxDimension,
    required int quality,
  }) async {
    this.file = file;
    this.maxDimension = maxDimension;
    this.quality = quality;
    return output;
  }
}

class FakeAvatarStorage implements RiderAvatarStorage {
  Uint8List downloaded = Uint8List.fromList([7, 8, 9]);
  Object? downloadError;
  int downloadCalls = 0;
  String? uploadedBucket;
  String? uploadedPath;
  Uint8List? uploadedBytes;
  String? contentType;
  bool? upsert;
  final events = <String>[];

  @override
  Future<Uint8List> download({
    required String bucket,
    required String path,
  }) async {
    downloadCalls++;
    if (downloadError case final error?) throw error;
    return downloaded;
  }

  @override
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {
    events.add('upload');
    uploadedBucket = bucket;
    uploadedPath = path;
    uploadedBytes = bytes;
    this.contentType = contentType;
    this.upsert = upsert;
  }
}

class RecordingRideApiClient implements RideApiClient {
  RecordingRideApiClient(this.events);

  final List<String> events;
  Map<String, dynamic>? lastBody;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    events.add('setAvatar');
    lastBody = body;
    return {};
  }
}

RiderAvatarRepository repository({
  required RiderAvatarPicker picker,
  required RiderAvatarStorage storage,
  required RiderAvatarImageProcessor processor,
  RideApi? rideApi,
}) => RiderAvatarRepository(
  picker: picker,
  storage: storage,
  processor: processor,
  rideApi: rideApi ?? RideApi(RecordingRideApiClient([])),
  authenticatedUserId: () => 'user-1',
);

void main() {
  test(
    'pick forwards camera and gallery and keeps preview bytes in memory',
    () async {
      final file = XFile.fromData(Uint8List.fromList([1, 2, 3]));
      final picker = FakeAvatarPicker(file);
      final subject = repository(
        picker: picker,
        storage: FakeAvatarStorage(),
        processor: FakeAvatarProcessor(Uint8List(1)),
      );

      expect(await subject.pick(ImageSource.camera), [1, 2, 3]);
      expect(await subject.pick(ImageSource.gallery), [1, 2, 3]);
      expect(picker.sources, [ImageSource.camera, ImageSource.gallery]);
    },
  );

  test(
    'uploadSelected encodes, uploads privately, then associates avatar',
    () async {
      final file = XFile.fromData(Uint8List.fromList([1, 2, 3]));
      final picker = FakeAvatarPicker(file);
      final processor = FakeAvatarProcessor(Uint8List.fromList([4, 5, 6]));
      final storage = FakeAvatarStorage();
      final apiClient = RecordingRideApiClient(storage.events);
      final subject = repository(
        picker: picker,
        storage: storage,
        processor: processor,
        rideApi: RideApi(apiClient),
      );
      await subject.pick(ImageSource.gallery);

      await subject.uploadSelected('ride-1');

      expect(processor.file, same(file));
      expect(processor.maxDimension, 512);
      expect(processor.quality, 82);
      expect(storage.uploadedBucket, 'ride-avatars');
      expect(storage.uploadedPath, 'user-1/avatar.jpg');
      expect(storage.uploadedBytes, [4, 5, 6]);
      expect(storage.contentType, 'image/jpeg');
      expect(storage.upsert, isTrue);
      expect(storage.events, ['upload', 'setAvatar']);
      expect(apiClient.lastBody, {
        'action': 'set_avatar',
        'rideId': 'ride-1',
        'avatarPath': 'user-1/avatar.jpg',
      });
    },
  );

  test('uploadSelected rejects encoded images over two MiB', () async {
    final picker = FakeAvatarPicker(XFile.fromData(Uint8List(1)));
    final storage = FakeAvatarStorage();
    final subject = repository(
      picker: picker,
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(2 * 1024 * 1024 + 1)),
    );
    await subject.pick(ImageSource.camera);

    await expectLater(
      subject.uploadSelected('ride-1'),
      throwsA(isA<RiderAvatarException>()),
    );
    expect(storage.uploadedPath, isNull);
  });

  test(
    'package image processor emits a JPEG with a maximum 512-pixel side',
    () async {
      final source = image.Image(width: 1000, height: 400);
      final input = XFile.fromData(
        Uint8List.fromList(image.encodePng(source)),
        mimeType: 'image/png',
      );

      final output = await const PackageRiderAvatarImageProcessor().encodeJpeg(
        input,
        maxDimension: 512,
        quality: 82,
      );
      final decoded = image.decodeJpg(output);

      expect(decoded, isNotNull);
      expect(decoded!.width, 512);
      expect(decoded.height, 205);
    },
  );

  test('load caches successful downloads for the active session', () async {
    final storage = FakeAvatarStorage();
    final subject = repository(
      picker: FakeAvatarPicker(null),
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(1)),
    );

    expect(await subject.load('user-2/avatar.jpg'), [7, 8, 9]);
    storage.downloaded = Uint8List.fromList([10]);
    expect(await subject.load('user-2/avatar.jpg'), [7, 8, 9]);
    expect(storage.downloadCalls, 1);
  });

  test('load returns null when an authorized download fails', () async {
    final storage = FakeAvatarStorage()..downloadError = Exception('denied');
    final subject = repository(
      picker: FakeAvatarPicker(null),
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(1)),
    );

    expect(await subject.load('user-2/avatar.jpg'), isNull);
  });
}
