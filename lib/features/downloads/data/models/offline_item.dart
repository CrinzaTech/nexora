enum OfflineStatus {
  /// Waiting for its turn.
  queued,
  downloading,

  /// Stopped by a dropped connection; carries on by itself when it returns.
  waiting,

  /// Stopped for another reason; the learner can retry.
  failed,
  done,
}

/// One course file kept inside the app. Only the encrypted bytes are on disk,
/// under a random name; this is the record that gives them meaning.
class OfflineItem {
  /// Random. Also the file name.
  final String id;

  /// Which learner downloaded it — see `OfflineLibrary.ownerOf`.
  final String owner;
  final int courseId;
  final String courseName;
  final String nodeId;
  final String title;
  final bool isVideo;

  /// The original extension without the dot: iOS picks a decoder by it.
  final String extension;

  /// Base64. Unique per file.
  final String nonce;
  final bool activateWatermark;
  final bool isReel;

  /// Changes when the learner renews, so progress goes to the live purchase.
  int coursePurchasedId;

  /// UTC epoch ms, or null for lifetime access.
  int? expiresAt;
  int totalBytes;
  int receivedBytes;

  /// Server version of the file a partial download belongs to.
  String? etag;
  OfflineStatus status;

  /// Why [status] is failed. In memory only.
  String? error;

  OfflineItem({
    required this.id,
    required this.owner,
    required this.courseId,
    required this.courseName,
    required this.nodeId,
    required this.title,
    required this.isVideo,
    required this.extension,
    required this.nonce,
    required this.coursePurchasedId,
    this.activateWatermark = false,
    this.isReel = false,
    this.expiresAt,
    this.totalBytes = 0,
    this.receivedBytes = 0,
    this.etag,
    this.status = OfflineStatus.queued,
  });

  bool get isDone => status == OfflineStatus.done;

  bool get isActive =>
      status == OfflineStatus.queued ||
      status == OfflineStatus.downloading ||
      status == OfflineStatus.waiting;

  bool get isExpired {
    final at = expiresAt;
    return at != null && DateTime.now().millisecondsSinceEpoch >= at;
  }

  /// 0..1, or null until the size is known.
  double? get progress =>
      totalBytes <= 0 ? null : (receivedBytes / totalBytes).clamp(0.0, 1.0);

  Map<String, dynamic> toJson() => {
    'id': id,
    'owner': owner,
    'courseId': courseId,
    'courseName': courseName,
    'nodeId': nodeId,
    'title': title,
    'isVideo': isVideo,
    'ext': extension,
    'nonce': nonce,
    'watermark': activateWatermark,
    'reel': isReel,
    'purchaseId': coursePurchasedId,
    'expiresAt': expiresAt,
    'total': totalBytes,
    'etag': etag,
    'done': isDone,
  };

  static OfflineItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final owner = raw['owner'];
    final nodeId = raw['nodeId'];
    final nonce = raw['nonce'];
    if (id is! String || owner is! String || nodeId is! String || nonce is! String) {
      return null;
    }
    return OfflineItem(
      id: id,
      owner: owner,
      courseId: (raw['courseId'] as num?)?.toInt() ?? 0,
      courseName: raw['courseName'] as String? ?? '',
      nodeId: nodeId,
      title: raw['title'] as String? ?? '',
      isVideo: raw['isVideo'] == true,
      extension: raw['ext'] as String? ?? '',
      nonce: nonce,
      coursePurchasedId: (raw['purchaseId'] as num?)?.toInt() ?? 0,
      activateWatermark: raw['watermark'] == true,
      isReel: raw['reel'] == true,
      expiresAt: (raw['expiresAt'] as num?)?.toInt(),
      totalBytes: (raw['total'] as num?)?.toInt() ?? 0,
      etag: raw['etag'] as String?,
      // Anything unfinished carries on at the next launch.
      status: raw['done'] == true ? OfflineStatus.done : OfflineStatus.waiting,
    );
  }
}
