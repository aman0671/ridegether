import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import 'package:ridegether_v2/features/group_riding/data/rider_avatar_repository.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class FakeAvatarPicker implements RiderAvatarPicker {
  FakeAvatarPicker(this.file, {this.recoveredFile, this.recoveryError});

  final XFile? file;
  final XFile? recoveredFile;
  final Object? recoveryError;
  final sources = <ImageSource>[];
  int recoveryCalls = 0;

  @override
  Future<XFile?> pickImage(ImageSource source) async {
    sources.add(source);
    return file;
  }

  @override
  Future<XFile?> retrieveLostImage() async {
    recoveryCalls++;
    if (recoveryError case final error?) throw error;
    return recoveredFile;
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

class DeferredAvatarPicker implements RiderAvatarPicker {
  final pickCompleters = <Completer<XFile?>>[];
  final lostCompleters = <Completer<XFile?>>[];

  @override
  Future<XFile?> pickImage(ImageSource source) {
    final completer = Completer<XFile?>();
    pickCompleters.add(completer);
    return completer.future;
  }

  @override
  Future<XFile?> retrieveLostImage() {
    final completer = Completer<XFile?>();
    lostCompleters.add(completer);
    return completer.future;
  }
}

class SequenceAvatarPicker implements RiderAvatarPicker {
  SequenceAvatarPicker(this.files);

  final List<XFile?> files;

  @override
  Future<XFile?> pickImage(ImageSource source) async => files.removeAt(0);

  @override
  Future<XFile?> retrieveLostImage() async => null;
}

class EchoAvatarProcessor implements RiderAvatarImageProcessor {
  const EchoAvatarProcessor();
  @override
  Future<Uint8List> encodeJpeg(
    XFile file, {
    required int maxDimension,
    required int quality,
  }) async => file.readAsBytes();
}

class DeferredAvatarStorage implements RiderAvatarStorage {
  final uploads = <({String path, Uint8List bytes, Completer<void> result})>[];
  final downloaded = Uint8List.fromList([9]);
  int downloadCalls = 0;

  @override
  Future<Uint8List> download({required String bucket, required String path}) {
    downloadCalls++;
    return Future.value(downloaded);
  }

  @override
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) {
    final result = Completer<void>();
    uploads.add((path: path, bytes: bytes, result: result));
    return result.future;
  }
}

class DeferredDownloadStorage implements RiderAvatarStorage {
  DeferredDownloadStorage(this.bytes);

  Uint8List bytes;
  final firstDownload = Completer<Uint8List>();
  bool deferFirst = true;
  int downloadCalls = 0;

  @override
  Future<Uint8List> download({required String bucket, required String path}) {
    downloadCalls++;
    if (deferFirst) {
      deferFirst = false;
      return firstDownload.future;
    }
    return Future.value(bytes);
  }

  @override
  Future<void> upload({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  }) async {}
}

class FakeAvatarStorage implements RiderAvatarStorage {
  Uint8List downloaded = Uint8List.fromList([7, 8, 9]);
  Object? downloadError;
  Object? uploadError;
  int downloadCalls = 0;
  int uploadCalls = 0;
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
    uploadCalls++;
    if (uploadError case final error?) throw error;
    events.add('upload');
    uploadedBucket = bucket;
    uploadedPath = path;
    uploadedBytes = bytes;
    this.contentType = contentType;
    this.upsert = upsert;
  }
}

class RecordingRideApiClient implements RideApiClient {
  RecordingRideApiClient(this.events, {this.error});

  final List<String> events;
  Object? error;
  Map<String, dynamic>? lastBody;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    if (error case final error?) throw error;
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

  test('recoverLost restores an Android picker result as pending', () async {
    final picker = FakeAvatarPicker(
      null,
      recoveredFile: XFile.fromData(Uint8List.fromList([9, 8, 7])),
    );
    final storage = FakeAvatarStorage();
    final subject = repository(
      picker: picker,
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List.fromList([4, 5, 6])),
    );

    expect(await subject.recoverLost(), [9, 8, 7]);
    await subject.uploadSelected('ride-1');

    expect(picker.recoveryCalls, 1);
    expect(storage.uploadCalls, 1);
  });

  test('recoverLost errors do not retain a pending photo', () async {
    final picker = FakeAvatarPicker(
      null,
      recoveryError: Exception('recovery failed'),
    );
    final storage = FakeAvatarStorage();
    final subject = repository(
      picker: picker,
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(1)),
    );

    await expectLater(subject.recoverLost(), throwsException);
    await subject.uploadSelected('ride-1');

    expect(storage.uploadCalls, 0);
  });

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

  test('uploadSelected clears pending state when storage fails', () async {
    final picker = FakeAvatarPicker(XFile.fromData(Uint8List(1)));
    final storage = FakeAvatarStorage()
      ..uploadError = Exception('upload failed');
    final subject = repository(
      picker: picker,
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(1)),
    );
    await subject.pick(ImageSource.gallery);

    await expectLater(subject.uploadSelected('ride-1'), throwsException);
    storage.uploadError = null;
    await subject.uploadSelected('ride-2');

    expect(storage.uploadCalls, 1);
  });

  test('uploadSelected clears pending state when setAvatar fails', () async {
    final picker = FakeAvatarPicker(XFile.fromData(Uint8List(1)));
    final storage = FakeAvatarStorage();
    final apiClient = RecordingRideApiClient(
      storage.events,
      error: Exception('set avatar failed'),
    );
    final subject = repository(
      picker: picker,
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(1)),
      rideApi: RideApi(apiClient),
    );
    await subject.pick(ImageSource.gallery);

    await expectLater(subject.uploadSelected('ride-1'), throwsException);
    apiClient.error = null;
    await subject.uploadSelected('ride-2');

    expect(storage.uploadCalls, 1);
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

  test(
    'processor bakes orientation before resize and strips metadata',
    () async {
      final source = image.Image(width: 900, height: 400);
      source.exif.imageIfd
        ..orientation = 6
        ..imageDescription = 'secret-location';
      source.exif.gpsIfd[0x0001] = image.IfdValueAscii('N');
      final oriented = image.bakeOrientation(source);
      expect(oriented.width, 400);
      expect(oriented.height, 900);
      final encodedSource = image.encodeJpg(source, quality: 100);

      final output = await const PackageRiderAvatarImageProcessor().encodeJpeg(
        XFile.fromData(encodedSource, mimeType: 'image/jpeg'),
        maxDimension: 512,
        quality: 82,
      );
      final decoded = image.decodeJpg(output)!;

      expect(decoded.width, lessThanOrEqualTo(512));
      expect(decoded.height, lessThanOrEqualTo(512));
      expect(decoded.exif.isEmpty, isTrue);
      expect(decoded.iccProfile, isNull);
      expect(String.fromCharCodes(output), isNot(contains('secret-location')));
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

  test('clearSessionCache forces the next load to fetch fresh bytes', () async {
    final storage = FakeAvatarStorage();
    final subject = repository(
      picker: FakeAvatarPicker(null),
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List(1)),
    );
    expect(await subject.load('user-2/avatar.jpg'), [7, 8, 9]);
    storage.downloaded = Uint8List.fromList([10, 11]);

    subject.clearSessionCache();

    expect(await subject.load('user-2/avatar.jpg'), [10, 11]);
    expect(storage.downloadCalls, 2);
  });

  test('storage overwrite refreshes cache before setAvatar fails', () async {
    final storage = FakeAvatarStorage();
    final apiClient = RecordingRideApiClient(
      storage.events,
      error: Exception('set avatar failed'),
    );
    final subject = repository(
      picker: FakeAvatarPicker(XFile.fromData(Uint8List(1))),
      storage: storage,
      processor: FakeAvatarProcessor(Uint8List.fromList([4, 5, 6])),
      rideApi: RideApi(apiClient),
    );
    expect(await subject.load('user-1/avatar.jpg'), [7, 8, 9]);
    await subject.pick(ImageSource.gallery);

    await expectLater(subject.uploadSelected('ride-1'), throwsException);

    expect(await subject.load('user-1/avatar.jpg'), [4, 5, 6]);
    expect(storage.downloadCalls, 1);
  });

  test(
    'a late lost-data result cannot replace an explicitly picked photo',
    () async {
      final picker = DeferredAvatarPicker();
      final subject = repository(
        picker: picker,
        storage: FakeAvatarStorage(),
        processor: FakeAvatarProcessor(Uint8List(1)),
      );

      final recovered = subject.recoverLost();
      final picked = subject.pick(ImageSource.gallery);
      picker.lostCompleters.single.complete(
        XFile.fromData(Uint8List.fromList([1])),
      );
      picker.pickCompleters.single.complete(
        XFile.fromData(Uint8List.fromList([2])),
      );

      expect(await recovered, isNull);
      expect(await picked, [2]);
      expect(subject.hasSelected, isTrue);
    },
  );

  test(
    'clearing a pending pick prevents its late result from being selected',
    () async {
      final picker = DeferredAvatarPicker();
      final subject = repository(
        picker: picker,
        storage: FakeAvatarStorage(),
        processor: FakeAvatarProcessor(Uint8List(1)),
      );

      final pending = subject.pick(ImageSource.gallery);
      subject.removeSelected();
      picker.pickCompleters.single.complete(
        XFile.fromData(Uint8List.fromList([3])),
      );

      expect(await pending, isNull);
      expect(subject.hasSelected, isFalse);
    },
  );

  test('a completed old upload cannot clear a newer selected photo', () async {
    final picker = SequenceAvatarPicker([
      XFile.fromData(Uint8List.fromList([1])),
      XFile.fromData(Uint8List.fromList([2])),
    ]);
    final storage = DeferredAvatarStorage();
    final subject = RiderAvatarRepository(
      picker: picker,
      storage: storage,
      processor: const EchoAvatarProcessor(),
      rideApi: RideApi(RecordingRideApiClient([])),
      authenticatedUserId: () => 'user-1',
    );

    await subject.pick(ImageSource.gallery);
    final uploadA = subject.uploadSelected('ride-a');
    await Future<void>.delayed(Duration.zero);
    await subject.pick(ImageSource.gallery);
    storage.uploads.single.result.complete();
    await uploadA;

    expect(subject.hasSelected, isTrue);
  });

  test('uploads are serialized and a failed old upload cannot block the newer photo', () async {
    final picker = SequenceAvatarPicker([
      XFile.fromData(Uint8List.fromList([1])),
      XFile.fromData(Uint8List.fromList([2])),
    ]);
    final storage = DeferredAvatarStorage();
    final subject = RiderAvatarRepository(
      picker: picker,
      storage: storage,
      processor: const EchoAvatarProcessor(),
      rideApi: RideApi(RecordingRideApiClient([])),
      authenticatedUserId: () => 'user-1',
    );

    await subject.pick(ImageSource.gallery);
    final uploadA = subject.uploadSelected('ride-a');
    await Future<void>.delayed(Duration.zero);
    await subject.pick(ImageSource.gallery);
    final uploadB = subject.uploadSelected('ride-b');
    await Future<void>.delayed(Duration.zero);
    expect(storage.uploads, hasLength(1));

    storage.uploads.first.result.completeError(Exception('old failed'));
    await expectLater(uploadA, throwsException);
    await Future<void>.delayed(Duration.zero);
    expect(storage.uploads, hasLength(2));
    storage.uploads[1].result.complete();
    await uploadB;

    expect(await subject.load('user-1/avatar.jpg'), [2]);
  });

  test(
    'late downloads from an old session are never cached in the new session',
    () async {
      final storage = DeferredDownloadStorage(Uint8List.fromList([2]));
      final subject = repository(
        picker: FakeAvatarPicker(null),
        storage: storage,
        processor: FakeAvatarProcessor(Uint8List(1)),
      );

      final oldLoad = subject.load('user-2/avatar.jpg');
      subject.beginSession();
      storage.firstDownload.complete(Uint8List.fromList([1]));
      expect(await oldLoad, [1]);

      expect(await subject.load('user-2/avatar.jpg'), [2]);
      expect(storage.downloadCalls, 2);
    },
  );

  test(
    'late uploads from an old session do not populate the new cache',
    () async {
      final picker = SequenceAvatarPicker([
        XFile.fromData(Uint8List.fromList([1])),
      ]);
      final storage = DeferredAvatarStorage();
      final subject = RiderAvatarRepository(
        picker: picker,
        storage: storage,
        processor: const EchoAvatarProcessor(),
        rideApi: RideApi(RecordingRideApiClient([])),
        authenticatedUserId: () => 'user-1',
      );

      await subject.pick(ImageSource.gallery);
      final upload = subject.uploadSelected('ride-a');
      await Future<void>.delayed(Duration.zero);
      subject.clearSessionCache();
      storage.uploads.single.result.complete();
      await upload;

      expect(await subject.load('user-1/avatar.jpg'), [9]);
      expect(storage.downloadCalls, 1);
    },
  );
}
