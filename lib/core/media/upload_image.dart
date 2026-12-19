import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../network/api_exception.dart';

/// A photo ready to upload: its bytes and the file name it goes up under.
typedef UploadImage = ({Uint8List bytes, String name});

/// The longer side photos are cut down to before uploading — what the server keeps anyway.
const kUploadImageMaxSide = 1600;

/// Turns picked or cropped image bytes into what the server expects: a JPEG named `photo.jpg`,
/// at most [kUploadImageMaxSide] px on the longer side, whatever the source format or file
/// name. The upload's declared type is worked out from its name, so a JPEG that kept a
/// picked `.heic` or `.gif` name used to be refused, and a full-size PNG crop could be over
/// the size limit. Bytes that can't be decoded here (a real HEIC, a PDF) go up unchanged
/// under [originalName], so the server answers with its own message.
Future<UploadImage> prepareUploadImage(Uint8List bytes, {required String originalName}) async {
  final jpeg = await compute(toUploadJpeg, bytes);
  return jpeg == null ? (bytes: bytes, name: originalName) : (bytes: jpeg, name: 'photo.jpg');
}

/// The work behind [prepareUploadImage] (run off the UI thread there): null when [bytes] isn't
/// an image this package can read. A JPEG that's already small enough goes through untouched,
/// so it isn't recompressed.
@visibleForTesting
Uint8List? toUploadJpeg(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final longer = decoded.width > decoded.height ? decoded.width : decoded.height;
  final isJpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
  if (isJpeg && longer <= kUploadImageMaxSide) return bytes;
  final upright = img.bakeOrientation(decoded);
  final sized = longer <= kUploadImageMaxSide
      ? upright
      : upright.width >= upright.height
          ? img.copyResize(upright, width: kUploadImageMaxSide, interpolation: img.Interpolation.average)
          : img.copyResize(upright, height: kUploadImageMaxSide, interpolation: img.Interpolation.average);
  return Uint8List.fromList(img.encodeJpg(sized, quality: 85));
}

/// What to tell the member when an upload fails: the server's reason ("Unsupported file type",
/// "File too large", …) when it gave one, else [fallback].
String uploadErrorMessage(Object error, String fallback) {
  final message = ApiException.from(error).message.trim();
  return message.isEmpty || message == 'Something went wrong' ? fallback : message;
}
