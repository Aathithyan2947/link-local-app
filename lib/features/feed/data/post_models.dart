import '../../../core/time/server_time.dart';

int _asInt(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

/// How many lines of a post a list card shows before "…": a long post used to fill the
/// screen. Tapping the card opens the post with the full text.
const kPostPreviewLines = 4;

/// Post types from the Figma (BUG-108) → labels, in the order Create Post offers them.
const postTypeLabels = <String, String>{
  'general': 'General',
  'query': 'Query',
  'help': 'Help',
  'recommendation': 'Recommendation',
  'buyer': 'Buyer',
  'seller': 'Seller',
};

/// The four types posts had before BUG-108, should an older server still send one.
const _legacyPostTypeLabels = <String, String>{
  'buy_sell': 'Buy / Sell',
  'ask_help': 'Ask for help',
  'offer_help': 'Offer help',
  'share_update': 'Update',
};

/// The label for a post type, the older four included.
String postTypeLabel(String type) => postTypeLabels[type] ?? _legacyPostTypeLabels[type] ?? 'General';

class PostMedia {
  const PostMedia({required this.mediaType, required this.url});
  final String mediaType;
  final String url;

  bool get isVideo => mediaType == 'video';

  /// A still to show for a video: Cloudinary serves a frame of an uploaded video when the
  /// extension is swapped for .jpg, and uploads to LinkLocal's S3 store a poster frame under the
  /// same name with .jpg. Null for any other URL.
  String? get videoPoster {
    if (!isVideo) return null;
    final cloudinary = url.contains('/video/upload/');
    final s3 = url.contains('.amazonaws.com/public/') && RegExp(r'\.(mp4|mov)$', caseSensitive: false).hasMatch(url);
    if (!cloudinary && !s3) return null;
    final dot = url.lastIndexOf('.');
    return dot > url.lastIndexOf('/') ? '${url.substring(0, dot)}.jpg' : '$url.jpg';
  }
  factory PostMedia.fromJson(Map<String, dynamic> j) =>
      PostMedia(mediaType: j['mediaType'] as String? ?? 'photo', url: j['url'] as String? ?? '');
}

class PostComment {
  const PostComment({
    required this.id,
    required this.comment,
    required this.authorName,
    this.authorPhoto,
    this.createdAt,
    this.replies = const [],
    this.likes = 0,
    this.liked = false,
    this.parentId,
    this.replyCount = 0,
  });
  final int id;
  final String comment;
  final String authorName;
  final String? authorPhoto;
  final DateTime? createdAt;
  final List<PostComment> replies;
  final int likes;
  final bool liked;
  /// The top-level comment this replies to; null for a top-level comment.
  final int? parentId;
  /// How many replies the thread has (sent with the comments panel's pages).
  final int replyCount;

  PostComment copyWith({bool? liked, int? likes, int? replyCount}) => PostComment(
        id: id,
        comment: comment,
        authorName: authorName,
        authorPhoto: authorPhoto,
        createdAt: createdAt,
        replies: replies,
        likes: likes ?? this.likes,
        liked: liked ?? this.liked,
        parentId: parentId,
        replyCount: replyCount ?? this.replyCount,
      );

  factory PostComment.fromJson(Map<String, dynamic> j) {
    final profile = (j['user'] as Map<String, dynamic>?)?['profile'] as Map<String, dynamic>?;
    return PostComment(
      id: _asInt(j['id']),
      comment: j['comment'] as String? ?? '',
      authorName: profile?['name'] as String? ?? 'Neighbour',
      authorPhoto: profile?['photoUrl'] as String?,
      createdAt: parseServerTime(j['createdAt']),
      replies: ((j['replies'] as List?) ?? [])
          .map((e) => PostComment.fromJson(e as Map<String, dynamic>))
          .toList(),
      likes: _asInt(j['likes']),
      liked: j['viewerLiked'] as bool? ?? false,
      parentId: j['parentCommentId'] != null ? _asInt(j['parentCommentId']) : null,
      replyCount: _asInt(j['replyCount']),
    );
  }
}

/// One page of a post's top-level comments, for the comments panel.
class CommentPage {
  const CommentPage({
    required this.items,
    required this.hasMore,
    required this.totalComments,
    required this.canInteract,
  });
  final List<PostComment> items;
  final bool hasMore;
  /// Every comment and reply on the post — the panel's "Comments · N".
  final int totalComments;
  final bool canInteract;

  factory CommentPage.fromJson(Map<String, dynamic> j) {
    final meta = j['meta'] as Map<String, dynamic>?;
    return CommentPage(
      items: ((j['items'] as List?) ?? []).map((e) => PostComment.fromJson(e as Map<String, dynamic>)).toList(),
      hasMore: _asInt(meta?['page']) < _asInt(meta?['totalPages']),
      totalComments: _asInt(j['totalComments']),
      canInteract: j['canInteract'] as bool? ?? true,
    );
  }
}

class PostItem {
  const PostItem({
    required this.id,
    required this.postType,
    this.title,
    this.text,
    required this.authorId,
    this.authorProfileId,
    required this.authorName,
    this.authorPhoto,
    this.media = const [],
    required this.likes,
    required this.comments,
    required this.shares,
    this.liked = false,
    this.createdAt,
    this.commentList = const [],
    this.groupId,
    this.groupTitle,
    this.canInteract = true,
  });

  final int id;
  final String postType;
  /// The optional headline above the text (BUG-108).
  final String? title;
  final String? text;
  final int authorId;
  final int? authorProfileId;
  final String authorName;
  final String? authorPhoto;
  final List<PostMedia> media;
  final int likes;
  final int comments;
  final int shares;
  final bool liked;
  final DateTime? createdAt;
  final List<PostComment> commentList; // populated on detail only
  /// Set when the post belongs to a group (detail only).
  final int? groupId;
  final String? groupTitle;
  /// False for a group post viewed by a non-member: they may read but not like or reply.
  final bool canInteract;

  String get typeLabel => postTypeLabel(postType);

  PostItem copyWith({bool? liked, int? likes}) => PostItem(
        id: id,
        postType: postType,
        title: title,
        text: text,
        authorId: authorId,
        authorProfileId: authorProfileId,
        authorName: authorName,
        authorPhoto: authorPhoto,
        media: media,
        likes: likes ?? this.likes,
        comments: comments,
        shares: shares,
        liked: liked ?? this.liked,
        createdAt: createdAt,
        commentList: commentList,
        groupId: groupId,
        groupTitle: groupTitle,
        canInteract: canInteract,
      );

  factory PostItem.fromJson(Map<String, dynamic> j) {
    final user = j['user'] as Map<String, dynamic>?;
    final profile = user?['profile'] as Map<String, dynamic>?;
    final count = j['_count'] as Map<String, dynamic>?;
    final group = j['group'] as Map<String, dynamic>?;
    return PostItem(
      id: _asInt(j['id']),
      postType: j['postType'] as String? ?? 'general',
      title: (j['title'] as String?)?.trim().isEmpty ?? true ? null : (j['title'] as String).trim(),
      text: j['textContent'] as String?,
      authorId: _asInt(user?['id']),
      authorProfileId: profile?['id'] != null ? _asInt(profile!['id']) : null,
      authorName: profile?['name'] as String? ?? 'Neighbour',
      authorPhoto: profile?['photoUrl'] as String?,
      media: ((j['media'] as List?) ?? [])
          .map((e) => PostMedia.fromJson(e as Map<String, dynamic>))
          .toList(),
      likes: _asInt(count?['likes']),
      comments: _asInt(count?['comments']),
      shares: _asInt(count?['shares']),
      liked: j['viewerLiked'] as bool? ?? false,
      createdAt: parseServerTime(j['createdAt']),
      commentList: ((j['comments'] as List?) ?? [])
          .map((e) => PostComment.fromJson(e as Map<String, dynamic>))
          .toList(),
      groupId: group != null ? _asInt(group['id']) : null,
      groupTitle: group?['title'] as String?,
      canInteract: j['canInteract'] as bool? ?? true,
    );
  }
}

/// Short relative time, e.g. `2hr ago`, `5m ago`, `Just now`.
String relativeTime(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}hr ago';
  if (d.inDays < 7) return '${d.inDays}d ago';
  return '${(d.inDays / 7).floor()}w ago';
}
