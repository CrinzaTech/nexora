/// `GET /api/v1/course/{courseId}/performance` — one learner's progress
/// in one course, measured only against the time they were enrolled.
///
/// Live classes and exams that ended before the learner's first purchase
/// (`before_enrollment`), or while their access had lapsed
/// (`not_enrolled`), are listed but never counted against them: they are
/// excluded from every percentage and shown on their own chart.
///
/// Plain classes (no codegen) so the feature copies cleanly between the
/// learner apps.
library;

DateTime? _date(Object? v) =>
    v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

double? _double(Object? v) => v is num ? v.toDouble() : double.tryParse('$v');

Map<String, dynamic> _map(Object? v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};

List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) => v is List
    ? v.whereType<Map<String, dynamic>>().map(f).toList(growable: false)
    : <T>[];

class CoursePerformance {
  final int courseId;
  final String courseTitle;
  final DateTime? enrolledAt;
  final DateTime? accessExpiresAt;
  final bool isAccessActive;
  final double overallProgressPercent;
  final VideoSummary videos;
  final ContentCount documents;
  final ContentCount images;
  final ContentCount assignments;
  final ContentCount others;
  final ExamSummary exams;
  final LiveSummary liveClasses;
  final NotCounted notCounted;
  final List<DailyWatch> dailyWatch;
  final DateTime? watchTimeTrackedSince;
  final bool liveAttendanceVerified;
  final List<VideoItem> videoItems;
  final List<ExamItem> examItems;
  final List<LiveItem> liveItems;

  const CoursePerformance({
    required this.courseId,
    required this.courseTitle,
    required this.enrolledAt,
    required this.accessExpiresAt,
    required this.isAccessActive,
    required this.overallProgressPercent,
    required this.videos,
    required this.documents,
    required this.images,
    required this.assignments,
    required this.others,
    required this.exams,
    required this.liveClasses,
    required this.notCounted,
    required this.dailyWatch,
    required this.watchTimeTrackedSince,
    required this.liveAttendanceVerified,
    required this.videoItems,
    required this.examItems,
    required this.liveItems,
  });

  factory CoursePerformance.fromJson(Map<String, dynamic> j) =>
      CoursePerformance(
        courseId: _int(j['courseId']),
        courseTitle: j['courseTitle']?.toString() ?? '',
        enrolledAt: _date(j['enrolledAt']),
        accessExpiresAt: _date(j['accessExpiresAt']),
        isAccessActive: j['isAccessActive'] == true,
        overallProgressPercent: _double(j['overallProgressPercent']) ?? 0,
        videos: VideoSummary.fromJson(_map(j['videos'])),
        documents: ContentCount.fromJson(_map(j['documents'])),
        images: ContentCount.fromJson(_map(j['images'])),
        assignments: ContentCount.fromJson(_map(j['assignments'])),
        others: ContentCount.fromJson(_map(j['others'])),
        exams: ExamSummary.fromJson(_map(j['exams'])),
        liveClasses: LiveSummary.fromJson(_map(j['liveClasses'])),
        notCounted: NotCounted.fromJson(_map(j['notCounted'])),
        dailyWatch: _list(j['dailyWatch'], DailyWatch.fromJson),
        watchTimeTrackedSince: _date(j['watchTimeTrackedSince']),
        liveAttendanceVerified: j['liveAttendanceVerified'] != false,
        videoItems: _list(j['videoItems'], VideoItem.fromJson),
        examItems: _list(j['examItems'], ExamItem.fromJson),
        liveItems: _list(j['liveItems'], LiveItem.fromJson),
      );

  /// Items the learner finished, across every type.
  int get doneCount =>
      videos.completed +
      documents.done +
      images.done +
      assignments.done +
      others.done +
      exams.attempted +
      liveClasses.attended;

  /// Live classes and exams that ended while enrolled and were not done.
  int get missedCount => exams.missed + liveClasses.missed;

  /// Everything counted toward the overall percentage.
  int get countable =>
      videos.total +
      documents.total +
      images.total +
      assignments.total +
      others.total +
      exams.eligible +
      liveClasses.eligible;
}

class ContentCount {
  final int total;
  final int done;

  const ContentCount({required this.total, required this.done});

  factory ContentCount.fromJson(Map<String, dynamic> j) =>
      ContentCount(total: _int(j['total']), done: _int(j['done']));
}

class VideoSummary {
  final int total;
  final int completed;
  final int started;
  final int watchedSeconds;
  final int totalDurationSeconds;
  final int recordingWatchedSeconds;

  const VideoSummary({
    required this.total,
    required this.completed,
    required this.started,
    required this.watchedSeconds,
    required this.totalDurationSeconds,
    required this.recordingWatchedSeconds,
  });

  factory VideoSummary.fromJson(Map<String, dynamic> j) => VideoSummary(
    total: _int(j['total']),
    completed: _int(j['completed']),
    started: _int(j['started']),
    watchedSeconds: _int(j['watchedSeconds']),
    totalDurationSeconds: _int(j['totalDurationSeconds']),
    recordingWatchedSeconds: _int(j['recordingWatchedSeconds']),
  );
}

class ExamSummary {
  final int eligible;
  final int attempted;
  final int inProgress;
  final int open;
  final int missed;
  final int upcoming;
  final int passed;
  final int practice;
  final double? averagePercent;
  final double? bestPercent;

  const ExamSummary({
    required this.eligible,
    required this.attempted,
    required this.inProgress,
    required this.open,
    required this.missed,
    required this.upcoming,
    required this.passed,
    required this.practice,
    required this.averagePercent,
    required this.bestPercent,
  });

  factory ExamSummary.fromJson(Map<String, dynamic> j) => ExamSummary(
    eligible: _int(j['eligible']),
    attempted: _int(j['attempted']),
    inProgress: _int(j['inProgress']),
    open: _int(j['open']),
    missed: _int(j['missed']),
    upcoming: _int(j['upcoming']),
    passed: _int(j['passed']),
    practice: _int(j['practice']),
    averagePercent: _double(j['averagePercent']),
    bestPercent: _double(j['bestPercent']),
  );
}

class LiveSummary {
  final int eligible;
  final int attended;
  final int missed;
  final int upcoming;
  final int liveNow;

  const LiveSummary({
    required this.eligible,
    required this.attended,
    required this.missed,
    required this.upcoming,
    required this.liveNow,
  });

  factory LiveSummary.fromJson(Map<String, dynamic> j) => LiveSummary(
    eligible: _int(j['eligible']),
    attended: _int(j['attended']),
    missed: _int(j['missed']),
    upcoming: _int(j['upcoming']),
    liveNow: _int(j['liveNow']),
  );
}

class NotCounted {
  final int liveBeforeEnrollment;
  final int examsBeforeEnrollment;
  final int liveWhileNotEnrolled;
  final int examsWhileNotEnrolled;

  const NotCounted({
    required this.liveBeforeEnrollment,
    required this.examsBeforeEnrollment,
    required this.liveWhileNotEnrolled,
    required this.examsWhileNotEnrolled,
  });

  factory NotCounted.fromJson(Map<String, dynamic> j) => NotCounted(
    liveBeforeEnrollment: _int(j['liveBeforeEnrollment']),
    examsBeforeEnrollment: _int(j['examsBeforeEnrollment']),
    liveWhileNotEnrolled: _int(j['liveWhileNotEnrolled']),
    examsWhileNotEnrolled: _int(j['examsWhileNotEnrolled']),
  );

  int get total =>
      liveBeforeEnrollment +
      examsBeforeEnrollment +
      liveWhileNotEnrolled +
      examsWhileNotEnrolled;
}

class DailyWatch {
  /// IST calendar day.
  final DateTime date;
  final double minutes;

  /// Exact seconds (newer API); 0 from an older server, then [minutes] is used.
  final int seconds;

  /// Minutes for charting, exact when the server sent seconds.
  double get exactMinutes => seconds > 0 ? seconds / 60.0 : minutes;

  const DailyWatch({required this.date, required this.minutes, this.seconds = 0});

  factory DailyWatch.fromJson(Map<String, dynamic> j) => DailyWatch(
    date: DateTime.tryParse(j['date']?.toString() ?? '') ?? DateTime(1970),
    minutes: _double(j['minutes']) ?? 0,
    seconds: (_double(j['seconds']) ?? 0).round(),
  );
}

class VideoItem {
  final String nodeId;
  final String title;
  final String? folderPath;
  final int? durationSeconds;
  final int watchedSeconds;
  final bool completed;
  final DateTime? lastWatchedAt;

  const VideoItem({
    required this.nodeId,
    required this.title,
    required this.folderPath,
    required this.durationSeconds,
    required this.watchedSeconds,
    required this.completed,
    required this.lastWatchedAt,
  });

  factory VideoItem.fromJson(Map<String, dynamic> j) => VideoItem(
    nodeId: j['nodeId']?.toString() ?? '',
    title: j['title']?.toString() ?? 'Video',
    folderPath: j['folderPath']?.toString(),
    durationSeconds: j['durationSeconds'] == null
        ? null
        : _int(j['durationSeconds']),
    watchedSeconds: _int(j['watchedSeconds']),
    completed: j['completed'] == true,
    lastWatchedAt: _date(j['lastWatchedAt']),
  );
}

class ExamItem {
  final String nodeId;
  final int examId;
  final String title;
  final String? folderPath;
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// attempted | in_progress | open | missed | upcoming |
  /// before_enrollment | not_enrolled | practice
  final String status;
  final int attempts;
  final double? bestPercent;
  final double? lastPercent;
  final bool? isPassed;
  final DateTime? lastAttemptAt;

  const ExamItem({
    required this.nodeId,
    required this.examId,
    required this.title,
    required this.folderPath,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    required this.attempts,
    required this.bestPercent,
    required this.lastPercent,
    required this.isPassed,
    required this.lastAttemptAt,
  });

  factory ExamItem.fromJson(Map<String, dynamic> j) => ExamItem(
    nodeId: j['nodeId']?.toString() ?? '',
    examId: _int(j['examId']),
    title: j['title']?.toString() ?? 'Exam',
    folderPath: j['folderPath']?.toString(),
    startsAt: _date(j['startsAt']),
    endsAt: _date(j['endsAt']),
    status: j['status']?.toString() ?? '',
    attempts: _int(j['attempts']),
    bestPercent: _double(j['bestPercent']),
    lastPercent: _double(j['lastPercent']),
    isPassed: j['isPassed'] is bool ? j['isPassed'] as bool : null,
    lastAttemptAt: _date(j['lastAttemptAt']),
  );
}

class LiveItem {
  final String nodeId;
  final String roomId;
  final String title;
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// attended | missed | live | upcoming | before_enrollment | not_enrolled
  final String status;
  final DateTime? joinedAt;
  final bool hasRecording;
  final int recordingWatchedSeconds;

  const LiveItem({
    required this.nodeId,
    required this.roomId,
    required this.title,
    required this.startsAt,
    required this.endsAt,
    required this.status,
    required this.joinedAt,
    required this.hasRecording,
    required this.recordingWatchedSeconds,
  });

  factory LiveItem.fromJson(Map<String, dynamic> j) => LiveItem(
    nodeId: j['nodeId']?.toString() ?? '',
    roomId: j['roomId']?.toString() ?? '',
    title: j['title']?.toString() ?? 'Live class',
    startsAt: _date(j['startsAt']),
    endsAt: _date(j['endsAt']),
    status: j['status']?.toString() ?? '',
    joinedAt: _date(j['joinedAt']),
    hasRecording: j['hasRecording'] == true,
    recordingWatchedSeconds: _int(j['recordingWatchedSeconds']),
  );
}
