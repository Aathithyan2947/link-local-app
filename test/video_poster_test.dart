import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/feed/data/post_models.dart';

void main() {
  const s3 = 'https://linklocal-media-942526400139.s3.ap-south-1.amazonaws.com/public/posts/2026/12/abc123';

  test('an S3 video shows the poster frame stored next to it', () {
    expect(const PostMedia(mediaType: 'video', url: '$s3.mp4').videoPoster, '$s3.jpg');
    expect(const PostMedia(mediaType: 'video', url: '$s3.MOV').videoPoster, '$s3.jpg');
  });

  test('a Cloudinary video still uses its derived frame', () {
    expect(const PostMedia(mediaType: 'video', url: 'https://res.cloudinary.com/demo/video/upload/v1/a.mp4').videoPoster,
        'https://res.cloudinary.com/demo/video/upload/v1/a.jpg');
  });

  test('photos and other hosts have no poster', () {
    expect(const PostMedia(mediaType: 'photo', url: '$s3.jpg').videoPoster, isNull);
    expect(const PostMedia(mediaType: 'video', url: 'https://example.com/a.mp4').videoPoster, isNull);
  });
}
