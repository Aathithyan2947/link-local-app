import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:link_local/core/media/upload_image.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';

bool _isJpeg(Uint8List b) => b.length > 2 && b[0] == 0xFF && b[1] == 0xD8;

/// A photo-like image (noise compresses about as badly as a real photo does as PNG).
img.Image _photo(int width, int height) {
  final rnd = Random(7);
  final image = img.Image(width: width, height: height);
  for (final p in image) {
    p
      ..r = rnd.nextInt(256)
      ..g = rnd.nextInt(256)
      ..b = rnd.nextInt(256);
  }
  return image;
}

/// Answers every request with [status] and [body], keeping the request it got.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.status, this.body);
  final int status;
  final Map<String, dynamic> body;
  RequestOptions? request;
  String sent = '';

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    request = options;
    if (requestStream != null) {
      final chunks = await requestStream.toList();
      // Latin-1 keeps every byte, so the part headers can be read and the JPEG found.
      sent = latin1.decode([for (final c in chunks) ...c]);
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('a photo is uploaded as a JPEG named photo.jpg', () {
    test('a big PNG becomes a JPEG at most 1600 px on the longer side', () async {
      final png = Uint8List.fromList(img.encodePng(_photo(3000, 2000)));
      final ready = await prepareUploadImage(png, originalName: 'Screenshot.png');
      expect(ready.name, 'photo.jpg');
      expect(_isJpeg(ready.bytes), isTrue);
      final back = img.decodeJpg(ready.bytes)!;
      expect((back.width, back.height), (1600, 1067));
      expect(ready.bytes.length, lessThan(png.length));
    });

    test('a portrait photo is cut down by its height', () {
      final png = Uint8List.fromList(img.encodePng(img.Image(width: 1000, height: 2400)));
      final back = img.decodeJpg(toUploadJpeg(png)!)!;
      expect((back.width, back.height), (667, 1600));
    });

    test('a small JPEG goes through untouched, under the JPEG name', () async {
      final jpeg = Uint8List.fromList(img.encodeJpg(img.Image(width: 800, height: 600), quality: 90));
      final ready = await prepareUploadImage(jpeg, originalName: 'IMG_0042.heic');
      expect(ready.name, 'photo.jpg', reason: 'never the picked .heic name, which the server refused');
      expect(ready.bytes, jpeg, reason: 'not recompressed');
    });

    test("bytes it can't read go up as they are, under their own name", () async {
      final heic = Uint8List.fromList([0, 0, 0, 24, ...ascii.encode('ftypheic'), 0, 0, 0, 0, 1, 2, 3, 4]);
      final ready = await prepareUploadImage(heic, originalName: 'IMG_0007.HEIC');
      expect(ready.name, 'IMG_0007.HEIC');
      expect(ready.bytes, heic);
    });
  });

  group('the profile photo upload', () {
    test('sends photo.jpg declared as image/jpeg', () async {
      final adapter = _Adapter(200, {'success': true, 'data': {}});
      final repo = ProfileRepository(Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = adapter);
      final png = Uint8List.fromList(img.encodePng(img.Image(width: 2000, height: 2000)));
      final photo = await prepareUploadImage(png, originalName: 'IMG_0001.gif');
      await repo.uploadPhoto(photo.bytes, photo.name);

      expect(adapter.request!.path, '/profiles/me/photo');
      expect(adapter.sent, contains('name="photo"; filename="photo.jpg"'));
      expect(adapter.sent.toLowerCase(), contains('content-type: image/jpeg'));
      expect(adapter.sent, isNot(contains('image/gif')));
      expect(adapter.sent, contains(latin1.decode(photo.bytes.sublist(0, 4))), reason: 'the JPEG itself');
    });

    test("a refusal shows the server's reason, not a generic error", () async {
      final adapter = _Adapter(400, {'success': false, 'message': 'Unsupported file type: image/heic'});
      final repo = ProfileRepository(Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = adapter);
      Object? error;
      try {
        await repo.uploadPhoto(Uint8List.fromList([1, 2, 3]), 'IMG_0007.HEIC');
      } catch (e) {
        error = e;
      }
      expect(error, isA<ApiException>());
      expect(uploadErrorMessage(error!, 'Could not update photo'), 'Unsupported file type: image/heic');
    });

    test('with no reason from the server, the generic message stays', () {
      expect(uploadErrorMessage(Exception('socket'), 'Could not update photo'), 'Could not update photo');
      expect(uploadErrorMessage(ApiException(ApiException.somethingWrong, isGeneric: true), 'Upload failed'), 'Upload failed');
    });
  });
}
