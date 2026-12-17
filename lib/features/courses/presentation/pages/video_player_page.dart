import 'dart:async';

import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/services/content_completion_service.dart';
import 'package:nexora/core/services/video_error_reporter.dart';
import 'package:nexora/core/services/recent_videos_store.dart';
import 'package:nexora/core/services/video_resume_store.dart';
import 'package:nexora/core/services/watch_time_service.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_sizes.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/core/theme/screen.dart';
import 'package:nexora/core/widgets/custom_appbar_widget.dart';
import 'package:nexora/core/widgets/moving_watermark.dart';
import 'package:nexora/features/courses/domain/usecases/get_live_class_recording_usecase.dart';
import 'package:nexora/features/courses/presentation/related_content_registry.dart';
import 'package:nexora/features/courses/presentation/widgets/custom_youtube_player.dart';
import 'package:nexora/features/courses/presentation/widgets/module_card_widget.dart';
import 'package:nexora/features/courses/presentation/widgets/related_content_panel.dart';
import 'package:nexora/features/courses/data/models/course_model.dart';
import 'package:nexora/features/downloads/data/services/offline_library.dart';
import 'package:nexora/features/downloads/data/services/offline_media_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pod_player/pod_player.dart';

import 'package:nexora/features/profile/presentation/bloc/profile_cubit.dart';

/// Displays a course lecture. Two renderers sit behind one route, picked
/// once from the URL and never swapped afterwards:
///
///   * **YouTube** watch / youtu.be / shorts / embed / live URL →
///     [CustomYoutubePlayer], which embeds YouTube's own **IFrame player**
///     and layers custom ±10s skip / caption controls on top of it.
///   * **Everything else** (network MP4 / HLS, Google Drive share links) →
///     [PodVideoPlayer] over a [PodPlayerController].
///
/// The YouTube branch used to run through `pod_player` as well, via
/// `PlayVideoFrom.youtube` / `PodPlayerController.getYoutubeUrls`. Both
/// resolve YouTube's raw progressive stream URLs with `youtube_explode_dart`
/// and hand them to `video_player`, so the video played entirely outside
/// YouTube's player — no ads, no branding, no watch-page attribution. That
/// breaches the YouTube API Services Terms, so it is gone; YouTube lectures
/// now render in YouTube's player.
///
/// Consequences of that swap, all deliberate:
///
///   * **No quality picker on YouTube lectures.** `setPlaybackQuality` and
///     `suggestedQuality` are confirmed no-ops on the IFrame player — YouTube
///     picks quality from bandwidth and player size. The old picker only ever
///     appeared for YouTube (it was fed by `getYoutubeUrls`), so it is
///     removed rather than left as an inert control.
///   * **No watermark on YouTube lectures.** [MovingWatermark] would sit over
///     YouTube's surface, including pre-roll ads and the *Skip Ad* button,
///     which Developer Policy III.I.5 prohibits. Non-YouTube lectures keep it.
///   * **Device orientation is unlocked** while a YouTube lecture is open, so
///     rotating the handset triggers the player's landscape fullscreen. The
///     app is otherwise portrait-locked in `main.dart`; [dispose] puts it back.
///
/// When [coursePurchasedId] and [nodeId] are both supplied (i.e. the user
/// owns this course), the page tracks playback position on either renderer
/// and fires a completion POST through [ContentCompletionService] the first
/// time the watched ratio crosses 75%. Subsequent seeks/replays are no-ops
/// thanks to a local + service-level dedup.
class VideoPlayerPage extends StatefulWidget {
  final String title;
  final String url;
  final int coursePurchasedId;
  final String nodeId;
  final bool activateWatermark;

  /// Set only when playing a live-class recording: the class roomId. Its
  /// signed MP4 URL expires after a few hours, so when the player fails to
  /// load the URL it re-fetches a fresh one from the recording endpoint
  /// (once automatically, and again on every Retry) instead of failing on
  /// a dead link.
  final String? liveRoomId;

  /// The admin panel already knows this video is vertical, so the page opens
  /// in the reel layout instead of switching to it once the video loads.
  /// Only a hint: the loaded video's own shape always decides.
  final bool openAsReel;

  /// An in-app download to play instead of [url].
  final String? offlineId;

  const VideoPlayerPage({
    super.key,
    required this.title,
    required this.url,
    this.coursePurchasedId = 0,
    this.nodeId = '',
    this.activateWatermark = false,
    this.liveRoomId,
    this.openAsReel = false,
    this.offlineId,
  });

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage>
    with WidgetsBindingObserver {
  PodPlayerController? _controller;
  bool _isLoading = true;
  String? _error;
  bool _completionFired = false;

  /// True only once `initialise()` has returned successfully.
  ///
  /// `pod_player`'s [PodPlayerController.addListener] and
  /// [PodPlayerController.removeListener] both funnel through an
  /// un-awaited `_checkAndWaitTillInitialized().then(...)` with no error
  /// handler. When initialisation failed, that helper re-throws the
  /// stored error — so touching listeners on a dead controller escapes
  /// as an unhandled async error even though [_initPlayer] already
  /// caught the failure and showed the error state. Gate every listener
  /// call on this flag.
  bool _playerReady = false;
  bool get _trackingEnabled =>
      widget.coursePurchasedId > 0 && widget.nodeId.isNotEmpty;

  /// Real watch seconds for the course performance report. Unlike the
  /// completion listener it never detaches: minutes keep counting after
  /// the 75% mark, and on rewatches.
  late final WatchTimeTracker _watchTracker = WatchTimeTracker(
    sl<WatchTimeService>(),
    coursePurchasedId: widget.coursePurchasedId,
    nodeId: widget.nodeId,
  );

  /// Where the learner left this video last time, on this device.
  final VideoResumeStore _resume = sl<VideoResumeStore>();
  late final String _resumeKey = VideoResumeStore.keyFor(
    coursePurchasedId: widget.coursePurchasedId,
    nodeId: widget.nodeId,
    liveRoomId: widget.liveRoomId,
    url: widget.url,
  );

  /// The saved position is applied once, on the first successful open.
  /// Auto-recovery after a decoder error resumes from its own position.
  bool _resumeChecked = false;

  /// YouTube branch: start point for the IFrame player, and whether the
  /// lookup has finished (the player is built only after it has).
  Duration? _youtubeStartAt;
  bool _youtubeResumeReady = false;

  /// Last position the YouTube player reported, saved again on close.
  Duration _ytPosition = Duration.zero;
  Duration _ytDuration = Duration.zero;

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _resumeSnack;

  /// Course page → Recent tab. Saved while the video plays (at most every
  /// [_recentEvery]), when the app goes to the background, and on close, so
  /// a video still lands in Recent when the app is swiped away or killed
  /// mid-video instead of only after a normal back press.
  static const Duration _recentEvery = Duration(seconds: 15);
  DateTime? _recentSavedAt;

  void _saveRecent(Duration position, Duration duration, {bool force = false}) {
    if (!_trackingEnabled) return;
    // Opened from Downloads: there is no link for Recent to reopen.
    if (_isOffline && !widget.url.startsWith('http')) return;
    // The store ignores the first few seconds anyway. Leaving the throttle
    // unstamped here means the first real save lands as soon as playback
    // passes that point, not up to [_recentEvery] later.
    if (!force && position < RecentVideosStore.minPosition) return;
    final now = DateTime.now();
    if (!force &&
        _recentSavedAt != null &&
        now.difference(_recentSavedAt!) < _recentEvery) {
      return;
    }
    _recentSavedAt = now;
    unawaited(
      sl<RecentVideosStore>().recordWatched(
        coursePurchasedId: widget.coursePurchasedId,
        nodeId: widget.nodeId,
        title: widget.title,
        url: widget.url,
        activateWatermark: widget.activateWatermark,
        liveRoomId: widget.liveRoomId,
        position: position,
        duration: duration,
      ),
    );
  }

  /// Last position and length the active player reported, or null when
  /// nothing has played yet.
  (Duration, Duration)? _currentProgress() {
    if (_isYoutube) {
      return _ytDuration > Duration.zero || _ytPosition > Duration.zero
          ? (_ytPosition, _ytDuration)
          : null;
    }
    final pod = _controller;
    if (pod == null || !_playerReady) return _lastPodProgress;
    return (pod.currentVideoPosition, pod.totalVideoLength);
  }

  /// Last good position and length from pod_player. Kept so a video that
  /// failed mid-playback (or is being rebuilt by auto-recovery) still has a
  /// position to save when the learner backs out.
  (Duration, Duration)? _lastPodProgress;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      final p = _currentProgress();
      if (p != null) {
        _resume.save(_resumeKey, p.$1, p.$2);
        _saveRecent(p.$1, p.$2, force: true);
      }
      unawaited(_resume.flush());
    }
  }

  // ───────────────────────── Related content ──────────────────────────
  //
  // Material the educator attached under this video. Portrait shows it
  // under the player (like YouTube's watch page); landscape shows a
  // "Related" chip that slides the list in from the right. Opening an item
  // pauses the video and resumes it when the learner comes back — leaving
  // pod_player's full screen first and re-entering it afterwards, so the
  // opened screen is never stacked on a landscape-locked route.

  /// Null when this video has no related content (or was opened outside a
  /// course, e.g. from Downloads before the course was loaded).
  late final RelatedContentContext? _related = RelatedContentRegistry.of(
    widget.nodeId,
  );
  bool get _hasRelated => _related?.items.isNotEmpty ?? false;

  final YoutubePlaybackHandle _ytHandle = YoutubePlaybackHandle();

  /// A related item's screen is open on top of this page. The watermark
  /// and the landscape chip live in the root overlay, so they would float
  /// over that screen unless hidden.
  bool _childOpen = false;

  /// The landscape side panel is open (the chip hides behind it).
  bool _panelOpen = false;

  /// pod_player full screen is its own route; the chip has to be an
  /// overlay entry to sit above it (same reason as the watermark).
  OverlayEntry? _relatedChipEntry;

  bool get _isPlaying => _isYoutube
      ? _ytHandle.isPlaying
      : _playerReady && (_controller?.isVideoPlaying ?? false);

  void _pausePlayback() {
    if (_isYoutube) {
      _ytHandle.pause();
    } else if (_playerReady) {
      _controller?.pause();
    }
  }

  void _resumePlayback() {
    if (_isYoutube) {
      _ytHandle.play();
    } else if (_playerReady) {
      _controller?.play();
    }
  }

  void _refreshOverlays() {
    _watermarkEntry?.markNeedsBuild();
    _relatedChipEntry?.markNeedsBuild();
  }

  /// Opens [item] with the course list's own rules ([ModuleCard.openNode]),
  /// pausing first and resuming on return when something actually opened.
  Future<void> _openRelated(CourseContent item) async {
    final related = _related;
    if (related == null || _childOpen || !mounted) return;
    Future<void> open() => ModuleCard.openNode(
      context,
      module: item,
      courseId: related.courseId,
      coursePurchasedId: item.isAttachment ? 0 : related.coursePurchasedId,
      activateWatermark: related.activateWatermark,
      isFreeContent: related.isFreeContent,
    );

    // Locked / not released yet: the tap only shows a message (a root
    // overlay toast or dialog, visible even over full screen). Keep playing.
    if (item.isLocked || item.isScheduleLocked) {
      await open();
      return;
    }

    final wasPlaying = _isPlaying;
    final controller = _controller;
    final wasFullScreen =
        !_isYoutube && _isFullScreen && _playerReady && controller != null;
    _pausePlayback();
    setState(() => _childOpen = true);
    _refreshOverlays();
    try {
      if (wasFullScreen) {
        controller.disableFullScreen(context);
        // Let pod_player pop its full-screen route and rotate back before
        // the item's screen is pushed.
        await Future<void>.delayed(const Duration(milliseconds: 450));
      }
      if (mounted) await open();
    } finally {
      if (mounted) {
        await _afterRelatedClosed(
          wasPlaying: wasPlaying,
          wasFullScreen: wasFullScreen,
        );
      }
    }
  }

  Future<void> _afterRelatedClosed({
    required bool wasPlaying,
    required bool wasFullScreen,
  }) async {
    // A related YouTube / Drive video is a second lecture page, and its
    // dispose resets orientation and system UI to the app defaults. Put
    // back what this page runs with.
    if (_isYoutube) {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      if (mounted &&
          MediaQuery.orientationOf(context) == Orientation.landscape) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    } else if (_isReel) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    if (!mounted) return;
    setState(() => _childOpen = false);
    if (wasFullScreen && _playerReady && _controller != null) {
      // Back to where the learner was: onToggleFullScreen(true) restores
      // landscape + immersive mode and re-stacks the overlays.
      _controller!.enableFullScreen();
    }
    _refreshOverlays();
    if (wasPlaying) _resumePlayback();
  }

  Future<void> _openRelatedPanel() async {
    final related = _related;
    if (related == null || _panelOpen || _childOpen) return;
    setState(() => _panelOpen = true);
    _refreshOverlays();
    final picked = await showRelatedSidePanel(context, related);
    if (!mounted) return;
    setState(() => _panelOpen = false);
    _refreshOverlays();
    if (picked != null) await _openRelated(picked);
  }

  /// Puts the full-screen chip on top of the overlay stack (after pod_player
  /// pushed its full-screen route), or takes it away when leaving.
  void _syncRelatedChip(OverlayState overlay) {
    _relatedChipEntry?.remove();
    _relatedChipEntry = null;
    if (!_hasRelated || !_isFullScreen) return;
    _relatedChipEntry = OverlayEntry(
      builder: (context) {
        if (!_isFullScreen || _childOpen || _panelOpen) {
          return const SizedBox.shrink();
        }
        return Positioned(
          top: 12,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Center(
              child: RelatedContentChip(
                count: _related!.items.length,
                onTap: _openRelatedPanel,
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_relatedChipEntry!);
  }

  final GlobalKey _playerKey = GlobalKey();
  OverlayEntry? _watermarkEntry;
  bool _isFullScreen = false;
  String _userName = '';
  String _phoneNumber = '';
  double _lastAspectRatio = 16 / 9;

  /// Vertical video: the page drops its app bar and plays edge to edge in
  /// portrait, like a reel. Decided once per load in [_applyVideoShape],
  /// before the player is on screen, so its subtree never changes parent.
  bool _isReel = false;

  /// Which renderer this page is running. Decided once in [initState] — the
  /// URL never changes for the lifetime of the route.
  late final bool _isYoutube;

  /// Bare 11-character video id, or the original string when we could not
  /// extract one (the player then shows its "not a valid YouTube link" card
  /// with the offending value). YouTube branch only.
  String? _youtubeId;

  /// Last YouTube IFrame error code reported by the player, or null while
  /// playback is healthy. Every code we can get here is permanent.
  int? _youtubeErrorCode;

  /// Forces a fresh [CustomYoutubePlayer] (and therefore a fresh controller)
  /// when the user retries after an *unrecognised* error. Never bumped for a
  /// known-permanent code — remounting a WebView is expensive and retrying
  /// an embedding-disabled video cannot succeed.
  int _youtubeAttempt = 0;

  // TEMP — hardcoded URL for end-to-end testing the YouTube path
  // without waiting for the backend to ship a `Youtube` content node.
  // Set to `null` to fall through to `widget.url`. Remove this
  // override before the next production build.
  //
  // The nullable type is the whole point — flipping the value to
  // `null` disables the override — so silence the analyzer hint that
  // would otherwise want it narrowed to non-null.
  // ignore: unnecessary_nullable_for_final_variable_declarations
  static const String? _kDebugYoutubeOverride = null;

  /// Resolves to [_kDebugYoutubeOverride] when set, otherwise the URL
  /// the route handed us.
  String get _effectiveUrl => _kDebugYoutubeOverride ?? _url;

  /// The URL currently being played. Starts as the route's URL; replaced
  /// only for a live-class recording whose signed link was re-fetched.
  late String _url = widget.url;

  /// Live-class recordings only: the automatic one-time re-fetch after a
  /// load failure has been used.
  bool _autoRefetched = false;

  bool get _isLiveRecording => (widget.liveRoomId ?? '').isNotEmpty;

  bool get _isOffline => widget.offlineId != null;

  /// Decrypts the downloaded video for the player while this page is open.
  OfflineMediaServer? _mediaServer;

  /// A mid-playback error is reported once per controller, not on every
  /// listener tick while the player sits in its error state.
  bool _playbackErrorReported = false;

  // ── Automatic recovery ────────────────────────────────────────────────
  //
  // Some phones refuse a media resource for a moment — the hardware decoder
  // ("MediaCodecVideoRenderer error") or the audio output ("Cannot create
  // AudioTrack", ERROR_CODE_AUDIO_TRACK_INIT_FAILED) — typically because
  // another app or a player that is still being released holds it. Instead
  // of showing "Error while playing video", rebuild the player after a short
  // wait and resume where the student was. Twice at most, then show the error.
  static const int _kMaxAutoRecoveries = 2;
  int _autoRecoveries = 0;
  bool _recovering = false;
  Duration _lastGoodPosition = Duration.zero;
  Duration? _resumeAt;

  static final RegExp _transientMediaError = RegExp(
    r'AUDIO_TRACK_INIT_FAILED|AUDIO_TRACK_WRITE_FAILED|AudioTrack|'
    r'DECODER_INIT_FAILED|DECODING_FAILED|DECODER_QUERY_FAILED|'
    r'MediaCodecVideoRenderer|MediaCodecAudioRenderer|'
    r'IO_NETWORK_CONNECTION_FAILED|IO_NETWORK_CONNECTION_TIMEOUT|'
    r'IO_UNSPECIFIED|Source error',
  );

  static bool _isTransientMediaError(Object error) {
    final text = error is PlatformException
        ? '${error.code} ${error.message} ${error.details}'
        : error.toString();
    return _transientMediaError.hasMatch(text);
  }

  Future<void> _autoRecover(Duration resumeAt) async {
    if (_recovering || !mounted) return;
    _recovering = true;
    _autoRecoveries++;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    // Take the player widget off screen BEFORE disposing its controller:
    // disposing it while PodVideoPlayer is still mounted left that widget
    // reading a deleted controller ("StatefulElement.state" null check).
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) {
      _recovering = false; // dispose() already released the controller
      return;
    }
    _discardFailedController();
    // Give the phone time to release the old decoder / audio track.
    await Future<void>.delayed(Duration(milliseconds: 1500 * _autoRecoveries));
    _recovering = false;
    if (!mounted) return;
    _resumeAt = resumeAt;
    await _initPlayer();
  }

  void _reportVideoError(String stage, Object error, [StackTrace? stack]) {
    VideoErrorReporter.report(
      stage: stage,
      error: error,
      stack: stack,
      url: _effectiveUrl,
      title: widget.title,
      nodeId: widget.nodeId,
      coursePurchasedId: widget.coursePurchasedId,
    );
  }

  /// Asks the recording endpoint for a fresh signed URL. Returns false
  /// (with [_error] set to the server's message where it gave one) when
  /// there is nothing playable any more.
  Future<bool> _refreshRecordingUrl() async {
    final result = await sl<GetLiveClassRecordingUseCase>()(widget.liveRoomId!);
    return result.fold(
      (failure) {
        _error = failure.message.isNotEmpty
            ? failure.message
            : 'Failed to load video';
        return false;
      },
      (recording) {
        if (!recording.isPlayable) {
          _error =
              recording.message ??
              'The recording of this class is not available.';
          return false;
        }
        _url = recording.url!;
        return true;
      },
    );
  }

  /// Drops a controller whose initialisation failed so a new one can be
  /// built. Listeners were never attached (see [_playerReady]).
  void _discardFailedController() {
    final dead = _controller;
    _controller = null;
    _playerReady = false;
    _playbackErrorReported = false;
    dead?.dispose();
    _mediaServer?.stop();
    _mediaServer = null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    debugPrint('Video URL: $_effectiveUrl');
    // Honour the service's session cache — if the same node already
    // completed during this app run, skip the listener altogether.
    if (_trackingEnabled &&
        sl<ContentCompletionService>().isMarked(
          widget.coursePurchasedId,
          widget.nodeId,
        )) {
      _completionFired = true;
    }

    _isYoutube = !_isOffline && _isYoutubeUrl(_effectiveUrl);
    if (_isYoutube) {
      _initYoutube();
    } else {
      _setReel(widget.openAsReel);
      _initPlayer();
    }
  }

  // ──────────────────────── Reel (vertical video) ───────────────────

  /// Picks the layout from the loaded video. `aspectRatio` already accounts
  /// for the rotation flag phones put on portrait recordings, and is 1.0
  /// when the size is unknown, which keeps the normal layout.
  void _applyVideoShape(PodPlayerController controller) {
    final ratio = controller.videoPlayerValue?.aspectRatio;
    if (ratio == null || ratio <= 0) return;
    _lastAspectRatio = ratio;
    _setReel(ratio < 1);
  }

  void _setReel(bool value) {
    if (_isReel == value) return;
    _isReel = value;
    // `dispose` puts edge-to-edge back when the page closes.
    SystemChrome.setEnabledSystemUIMode(
      value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  // ───────────────────────── YouTube branch ─────────────────────────

  void _initYoutube() {
    _youtubeId = _youtubeVideoId(_effectiveUrl);
    _isLoading = false;
    _resumeChecked = true;
    _resume.resumePointFor(_resumeKey).then((at) {
      if (!mounted) return;
      setState(() {
        _youtubeStartAt = at;
        _youtubeResumeReady = true;
      });
      if (at != null) _showResumedBanner(at);
    });

    // The app is portrait-locked globally in `main.dart`. Lift that for as
    // long as this page is up so a physical rotation reaches the player's
    // landscape fullscreen — the package's own fullscreen button drives
    // orientation itself and works either way, but rotation would not.
    // `dispose` restores the portrait lock.
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  /// Fired on every player tick. Mirrors [_onPlaybackTick] for the YouTube
  /// renderer: position vs. duration, completion POST the first time the
  /// ratio clears 75%.
  void _onYoutubeProgress(Duration position, Duration duration) {
    _ytPosition = position;
    _ytDuration = duration;
    _resume.save(_resumeKey, position, duration);
    _saveRecent(position, duration);
    if (!_trackingEnabled) return;
    _watchTracker.onPosition(position, duration);
    if (_completionFired) return;
    final total = duration.inMilliseconds;
    if (total <= 0) return;
    if (position.inMilliseconds / total < 0.75) return;
    _completionFired = true;
    sl<ContentCompletionService>().markCompleted(
      coursePurchasedId: widget.coursePurchasedId,
      jsonContentId: widget.nodeId,
    );
  }

  void _onYoutubeError(int code) {
    _reportVideoError('youtube', 'YouTube IFrame error code $code');
    if (!mounted) return;
    setState(() => _youtubeErrorCode = code);
  }

  /// Human-readable text for a YouTube IFrame API error code.
  static String _youtubeErrorMessage(int code) {
    switch (code) {
      case 1:
      case 2:
        return 'This lecture has an invalid video link.';
      case 5:
        return 'This video cannot be played on this device.';
      case 100:
        return 'This video is unavailable. It may have been removed or\n'
            'made private.';
      case 101:
      case 150:
        // By far the most common one in production: many uploaders disable
        // embedding, and no retry will ever change that.
        return 'The owner of this video has disabled playback outside\n'
            'YouTube.';
      default:
        return 'Failed to load video';
    }
  }

  /// Whether retrying could plausibly help. Every documented code is
  /// permanent, so only an unrecognised one gets a Retry button.
  static bool _youtubeErrorIsPermanent(int code) =>
      const {1, 2, 5, 100, 101, 150}.contains(code);

  static final RegExp _youtubeIdPattern = RegExp(r'^[_\-a-zA-Z0-9]{11}$');

  /// Video-id segment names used by the URL shapes an admin might paste.
  static const Set<String> _youtubeIdSegments = {
    'shorts',
    'embed',
    'live',
    'v',
    'e',
  };

  /// Extracts the bare 11-character id from any YouTube URL shape.
  ///
  /// [YoutubePlayer.convertUrlToId] is stricter than the links a CMS
  /// actually emits: its regexes require `https` (so an `http://` link
  /// silently fails), and they cover neither `/live/<id>` nor
  /// `youtube-nocookie.com/watch?v=`. Parsing the URI ourselves and handing
  /// the player a bare id — which it accepts verbatim — sidesteps all of
  /// that. Returns null when no id is present, e.g. a channel link.
  static String? _youtubeVideoId(String url) {
    final trimmed = url.trim();
    if (_youtubeIdPattern.hasMatch(trimmed) && !trimmed.contains('http')) {
      return trimmed;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    String? candidate;
    if (uri.host.toLowerCase().endsWith('youtu.be')) {
      candidate = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    } else {
      candidate = uri.queryParameters['v'];
      if (candidate == null || candidate.isEmpty) {
        final segments = uri.pathSegments;
        for (var i = 0; i < segments.length - 1; i++) {
          if (_youtubeIdSegments.contains(segments[i])) {
            candidate = segments[i + 1];
            break;
          }
        }
      }
    }

    if (candidate == null) return null;
    return _youtubeIdPattern.hasMatch(candidate) ? candidate : null;
  }

  // ───────────────────────── pod_player branch ──────────────────────

  Future<void> _initPlayer() async {
    var url = _effectiveUrl;
    if (_isOffline) {
      try {
        final server = await sl<OfflineLibrary>().openVideo(widget.offlineId!);
        if (!mounted) return server.stop();
        _mediaServer = server;
        url = server.url;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _error = e is OfflineException ? e.message : _offlineOpenError;
          _isLoading = false;
        });
        return;
      }
    }

    final playFrom = _isGoogleDriveUrl(url)
        ? PlayVideoFrom.network(_getGoogleDriveDirectUrl(url))
        : PlayVideoFrom.network(url);

    final controller = PodPlayerController(
      podPlayerConfig: const PodPlayerConfig(autoPlay: true),
      playVideoFrom: playFrom,
    );
    _controller = controller;

    try {
      await controller.initialise();
      _playerReady = true;
      // Not after a back press during loading: `dispose` has already
      // restored the system bars.
      if (mounted) _applyVideoShape(controller);
      var resumeAt = _resumeAt;
      _resumeAt = null;
      Duration? resumedFrom;
      if (resumeAt == null && !_resumeChecked) {
        _resumeChecked = true;
        resumedFrom = await _resume.resumePointFor(_resumeKey);
        resumeAt = resumedFrom;
      }
      if (resumeAt != null && resumeAt > Duration.zero) {
        await controller.videoSeekTo(resumeAt);
      }
      if (resumedFrom != null && mounted) _showResumedBanner(resumedFrom);
      if (_trackingEnabled) {
        _controller?.addListener(_onPlaybackTick);
        _controller?.addListener(_onWatchTick);
      }
      _controller?.addListener(_onControllerUpdate);
      // pod_player attaches listeners asynchronously; an error raised right
      // at the start of playback (before the listener is in place) would
      // otherwise never be reported. Check the current value once.
      Future<void>.delayed(const Duration(seconds: 1), _onControllerUpdate);

      if (widget.activateWatermark) {
        final profileState = sl<ProfileCubit>().state;
        profileState.maybeWhen(
          loaded: (profile) {
            _userName = profile.name ?? '';
            _phoneNumber = profile.phoneNumber ?? '';
          },
          updated: (profile) {
            _userName = profile.name ?? '';
            _phoneNumber = profile.phoneNumber ?? '';
          },
          updating: (profile) {
            _userName = profile.name ?? '';
            _phoneNumber = profile.phoneNumber ?? '';
          },
          orElse: () {},
        );
        // Without internet the profile never loads, and the watermark must
        // not come out blank.
        final library = sl<OfflineLibrary>();
        if (_userName.isEmpty && _phoneNumber.isEmpty) {
          final (name, phone) = library.viewer;
          _userName = name;
          _phoneNumber = phone;
        } else {
          library.rememberViewer(_userName, _phoneNumber);
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showWatermarkOverlay();
        });
      }

      if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e, st) {
      _reportVideoError(
        _isLiveRecording && !_autoRefetched
            ? 'init_recording_first_try'
            : (_autoRecoveries > 0 ? 'init_recovery_$_autoRecoveries' : 'init'),
        e,
        st,
      );
      // Offline, the source is this app: iOS closes the local server's
      // socket in the background, and a rebuild opens a new one.
      if ((_isOffline || _isTransientMediaError(e)) &&
          _autoRecoveries < _kMaxAutoRecoveries &&
          mounted) {
        await _autoRecover(_resumeAt ?? _lastGoodPosition);
        return;
      }
      // Live-class recording: the most likely cause is an expired signed
      // link (403 from the storage host). Fetch a fresh one and try once.
      if (_isLiveRecording && !_autoRefetched && mounted) {
        _autoRefetched = true;
        _discardFailedController();
        if (await _refreshRecordingUrl()) {
          if (mounted) await _initPlayer();
          return;
        }
        if (mounted) setState(() => _isLoading = false);
        return;
      }
      if (mounted) {
        setState(() {
          _error = _isOffline
              ? _offlineOpenError
              : _isNoInternetError(e)
              ? 'No internet connection.\nCheck your connection and tap Retry.'
              : 'Failed to load video';
          _isLoading = false;
        });
      }
    }
  }

  static const String _offlineOpenError =
      'This download could not be opened.\nRemove it and download it again.';

  static final RegExp _noInternetError = RegExp(
    r'UnknownHostException|Unable to resolve host|EAI_NODATA|'
    r'IO_NETWORK_CONNECTION_FAILED|IO_NETWORK_CONNECTION_TIMEOUT',
  );

  static bool _isNoInternetError(Object error) {
    final text = error is PlatformException
        ? '${error.code} ${error.message} ${error.details}'
        : error.toString();
    return _noInternetError.hasMatch(text);
  }

  /// Retry button for the pod_player branch. A live-class recording always
  /// gets a fresh signed URL first — the old one may have expired.
  Future<void> _retryPlayer() async {
    _autoRecoveries = 0;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    _discardFailedController();
    if (_isLiveRecording) {
      _autoRefetched = true;
      if (!await _refreshRecordingUrl()) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }
    }
    if (mounted) await _initPlayer();
  }

  /// `youtu.be`, `youtube.com`, `m.youtube.com`, `music.youtube.com`,
  /// and `youtube-nocookie.com` all route to the embedded YouTube player.
  /// Anything else is treated as a direct media URL.
  static bool _isYoutubeUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.endsWith('youtube.com') ||
        host.endsWith('youtu.be') ||
        host.endsWith('youtube-nocookie.com');
  }

  /// `drive.google.com` and `drive.usercontent.google.com` both carry
  /// Drive-hosted files. Docs/Slides/Sheets links are a different host
  /// (`docs.google.com`) and are never video, so they aren't matched.
  static bool _isGoogleDriveUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'drive.google.com' || host == 'drive.usercontent.google.com';
  }

  /// Extracts the Drive file id from any of the link shapes an admin is
  /// likely to paste, or `null` when the URL carries no id (e.g. a
  /// folder link, which has no single file to play).
  ///
  ///   `/file/d/<ID>/view`   `/file/d/<ID>/preview`
  ///   `/uc?id=<ID>`         `/open?id=<ID>`
  ///   `/download?id=<ID>`   (drive.usercontent host)
  static String? _driveFileId(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    // Path form: /file/d/<ID>/... — the id is the segment after "d".
    final segments = uri.pathSegments;
    final dIndex = segments.indexOf('d');
    if (dIndex != -1 && dIndex + 1 < segments.length) {
      final id = segments[dIndex + 1];
      if (id.isNotEmpty) return id;
    }

    // Query form: ?id=<ID>. Read the parsed query rather than regexing
    // the raw string — the old `id=([^&]+)` pattern also matched the
    // tail of unrelated params (e.g. `resourcekey`, `userid`).
    final queryId = uri.queryParameters['id'];
    if (queryId != null && queryId.isNotEmpty) return queryId;

    return null;
  }

  /// Rewrites a Drive share link into a URL that serves media bytes.
  ///
  /// Uses `drive.usercontent.google.com/download` with `confirm=t`: the
  /// old `drive.google.com/uc?export=download` endpoint answers with an
  /// HTML virus-scan interstitial for files above roughly 100 MB — i.e.
  /// most lecture recordings — which the player can't decode, so the
  /// lecture failed to open and the 75% completion never fired. The
  /// `confirm=t` parameter skips that interstitial.
  ///
  /// Returns the input unchanged when no file id can be extracted, so a
  /// folder or already-direct link still gets a play attempt.
  static String _getGoogleDriveDirectUrl(String url) {
    final id = _driveFileId(url);
    if (id == null) return url;
    return 'https://drive.usercontent.google.com/download'
        '?id=$id&export=download&confirm=t';
  }

  void _onControllerUpdate() {
    if (!mounted) return;
    // Error after a successful start — the "Error while playing video" card
    // pod_player draws itself. Usually the decoder giving up on the file.
    final value = _controller?.videoPlayerValue;
    if (value != null &&
        !value.hasError &&
        value.isInitialized &&
        value.position > Duration.zero) {
      _lastGoodPosition = value.position;
      _lastPodProgress = (value.position, value.duration);
      _resume.save(_resumeKey, value.position, value.duration);
      _saveRecent(value.position, value.duration);
    }
    if (value != null && value.hasError && !_playbackErrorReported) {
      _playbackErrorReported = true;
      final description = value.errorDescription ?? 'unknown';
      _reportVideoError(
        _autoRecoveries > 0 ? 'playback_recovery_$_autoRecoveries' : 'playback',
        '$description '
        '(at ${_lastGoodPosition.inSeconds}s of ${value.duration.inSeconds}s)',
      );
      if ((_isOffline || _isTransientMediaError(description)) &&
          _autoRecoveries < _kMaxAutoRecoveries) {
        // Not inline: we are inside the old controller's notifyListeners(),
        // and disposing a ChangeNotifier during its own notification throws.
        final resumeAt = _lastGoodPosition;
        Future<void>(() => _autoRecover(resumeAt));
      }
    }

    final newRatio = _controller?.videoPlayerValue?.aspectRatio;
    if (newRatio != null && newRatio > 0 && newRatio != _lastAspectRatio) {
      if (mounted) {
        setState(() {
          _lastAspectRatio = newRatio;
        });
      }
    }
  }

  /// Listener fired on every frame the underlying video controller
  /// publishes. Compares position vs. duration and triggers the
  /// completion POST the first time the ratio clears 75%. Detaches
  /// itself once fired so the remaining playback runs zero work.
  void _onPlaybackTick() {
    if (_completionFired) return;
    final controller = _controller;
    if (controller == null) return;
    final dur = controller.totalVideoLength.inMilliseconds;
    if (dur <= 0) return;
    final pos = controller.currentVideoPosition.inMilliseconds;
    if (pos / dur < 0.75) return;
    _completionFired = true;
    controller.removeListener(_onPlaybackTick);
    sl<ContentCompletionService>().markCompleted(
      coursePurchasedId: widget.coursePurchasedId,
      jsonContentId: widget.nodeId,
    );
  }

  /// "Resumed from 2:15 · Start over", for a few seconds after the jump.
  void _showResumedBanner(Duration at) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    _resumeSnack = messenger.showSnackBar(
      SnackBar(
        content: Text('Resumed from ${_clock(at)}'),
        duration: const Duration(seconds: 6),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(label: 'Start over', onPressed: _startOver),
      ),
    );
  }

  void _startOver() {
    _resume.forget(_resumeKey);
    if (!mounted) return;
    if (_isYoutube) {
      // A fresh IFrame player from 0:00; cheaper than wiring a seek out of it.
      setState(() {
        _youtubeStartAt = null;
        _youtubeAttempt++;
      });
    } else if (_playerReady) {
      _controller?.videoSeekTo(Duration.zero);
    }
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  /// pod_player branch: feeds every position update to [_watchTracker].
  void _onWatchTick() {
    final controller = _controller;
    if (controller == null) return;
    _watchTracker.onPosition(
      controller.currentVideoPosition,
      controller.totalVideoLength,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watchTracker.close();
    _resumeSnack?.close();
    // Falls back to the last good position when the player errored out, so
    // a video that broke mid-way still lands in Recent.
    final last = _currentProgress();
    if (last != null) {
      _resume.save(_resumeKey, last.$1, last.$2);
      // Course page → Recent tab: kept while unfinished, dropped once
      // watched to the end. Purchased-course videos only.
      _saveRecent(last.$1, last.$2, force: true);
    }
    unawaited(_resume.flush());
    _watermarkEntry?.remove();
    _watermarkEntry = null;
    _relatedChipEntry?.remove();
    _relatedChipEntry = null;

    final controller = _controller;
    if (controller != null) {
      // Listeners are only safe to detach if they were ever attached —
      // see [_playerReady]. `dispose()` itself is synchronous and does not
      // go through the initialisation gate, so it is always safe to call.
      if (_playerReady) {
        if (_trackingEnabled) {
          controller.removeListener(_onPlaybackTick);
          controller.removeListener(_onWatchTick);
        }
        controller.removeListener(_onControllerUpdate);
      }
      controller.dispose();
    }
    _mediaServer?.stop();
    // Reset System UI overlays + orientation when leaving. Both players
    // change them: pod_player's fullscreen toggle, and the YouTube branch's
    // orientation unlock plus YoutubePlayerBuilder's immersive-sticky mode.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    super.dispose();
  }

  void _showWatermarkOverlay() {
    if (_watermarkEntry != null) return;
    _watermarkEntry = OverlayEntry(
      builder: (context) {
        // Root overlay: it would otherwise float over the related item's
        // screen pushed on top of this page.
        if (_childOpen) return const SizedBox.shrink();
        if (_isFullScreen) {
          return Positioned.fill(
            child: IgnorePointer(
              child: MovingWatermark(name: _userName, phone: _phoneNumber),
            ),
          );
        }

        // The player can be absent or not yet laid out — while loading, and
        // for a frame after an automatic recovery re-creates it. Reading
        // `size` before layout throws "Null check operator used on a null
        // value", which used to replace the watermark with an error box.
        final renderObject = _playerKey.currentContext?.findRenderObject();
        if (renderObject is! RenderBox ||
            !renderObject.attached ||
            !renderObject.hasSize) {
          return const SizedBox.shrink();
        }
        final renderBox = renderObject;

        // localToGlobal walks up to the screen root; while the page is
        // mid-rebuild (or the player is being re-created) that chain can be
        // broken and it throws. An exception here also aborted the whole
        // frame and left the player subtree half-built — so never throw:
        // skip the watermark for this frame, the next frame redraws it.
        final Offset position;
        final Size size;
        try {
          position = renderBox.localToGlobal(Offset.zero);
          size = renderBox.size;
        } catch (_) {
          return const SizedBox.shrink();
        }

        return Positioned(
          left: position.dx,
          top: position.dy,
          width: size.width,
          height: size.height,
          child: IgnorePointer(
            child: MovingWatermark(name: _userName, phone: _phoneNumber),
          ),
        );
      },
    );
    Overlay.of(context).insert(_watermarkEntry!);
  }

  // ───────────────────────────── build ──────────────────────────────

  @override
  Widget build(BuildContext context) {
    Screen().adaptDeviceScreenSize(context);
    if (_isYoutube) return _buildYoutubeScaffold(context);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _watermarkEntry?.markNeedsBuild();
    });

    if (_isReel) return _buildReelScaffold();

    return Scaffold(
      backgroundColor: AppColors.videoPlayerBgColor,
      appBar: CustomAppBar(
        title: widget.title,
        centerTitle: true,
        titleColor: AppColors.white,
        backgroundColor: AppColors.videoPlayerBgColor,
      ),
      body: _hasRelated
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(aspectRatio: 16 / 9, child: _buildBody()),
                SizedBox(height: Screen.getVerticalSize(10)),
                Expanded(
                  child: RelatedContentSection(
                    related: _related!,
                    onOpen: _openRelated,
                  ),
                ),
              ],
            )
          : _buildBody(),
    );
  }

  /// Vertical video over the whole screen, never cropped: a phone taller
  /// than the video shows black above and below it. The back button stays
  /// on screen while loading and on errors too.
  Widget _buildReelScaffold() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildBody(),
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              bottom: false,
              child: Row(
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.chevron_left_rounded,
                      color: Colors.white,
                      size: 30,
                      shadows: _reelShadows,
                    ),
                  ),
                  Expanded(
                    child: IgnorePointer(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyTextSemiBold.copyWith(
                          color: Colors.white,
                          shadows: _reelShadows,
                        ),
                      ),
                    ),
                  ),
                  if (_hasRelated)
                    RelatedContentChip(
                      count: _related!.items.length,
                      onTap: _openRelatedPanel,
                    ),
                  // Clear of the player's own settings button, which sits
                  // here when the video reaches the top of the screen.
                  const SizedBox(width: 56),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Keeps the white title readable over a bright video.
  static const List<Shadow> _reelShadows = [
    Shadow(color: Colors.black87, blurRadius: 6),
  ];

  Widget _buildYoutubeScaffold(BuildContext context) {
    // In landscape YoutubePlayerBuilder renders the player over the whole
    // screen and discards the page body; an app bar above it would push the
    // full-height player down and clip it off the bottom.
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    final code = _youtubeErrorCode;
    return Scaffold(
      backgroundColor: AppColors.videoPlayerBgColor,
      appBar: isLandscape
          ? null
          : CustomAppBar(
              title: widget.title,
              centerTitle: true,
              titleColor: AppColors.white,
              backgroundColor: AppColors.videoPlayerBgColor,
            ),
      body: code != null
          ? _buildErrorView(
              message: _youtubeErrorMessage(code),
              onRetry: _youtubeErrorIsPermanent(code)
                  ? null
                  : () => setState(() {
                      _youtubeErrorCode = null;
                      _youtubeAttempt++;
                    }),
            )
          : _buildYoutubePlayerBody(isLandscape),
    );
  }

  /// Places the player in the page.
  ///
  /// Landscape gets it raw: `YoutubePlayerBuilder` claims the whole screen
  /// there and must not be boxed into anything.
  ///
  /// Portrait centres the player card and its control row as one block —
  /// left to itself the widget is content-sized (`MainAxisSize.min`) and the
  /// Scaffold pins it to the top of the body, leaving a tall band of dead
  /// space underneath. `crossAxisAlignment: stretch` keeps the width
  /// constraint tight, which is what the player card and the control Row's
  /// `Expanded` sized against before; a bare `Center` would loosen it.
  Widget _buildYoutubePlayerBody(bool isLandscape) {
    if (!_youtubeResumeReady) {
      return const Center(child: CircularProgressIndicator());
    }
    final player = CustomYoutubePlayer(
      key: ValueKey(_youtubeAttempt),
      videoUrl: _youtubeId ?? _effectiveUrl,
      autoPlay: true,
      onError: _onYoutubeError,
      onProgress: _onYoutubeProgress,
      startAt: _youtubeStartAt,
      handle: _ytHandle,
    );

    if (isLandscape) {
      if (!_hasRelated) return player;
      return Stack(
        fit: StackFit.expand,
        children: [
          player,
          Positioned(
            top: 12,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Center(
                child: RelatedContentChip(
                  count: _related!.items.length,
                  onTap: _openRelatedPanel,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (_hasRelated) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          player,
          SizedBox(height: Screen.getVerticalSize(12)),
          Expanded(
            child: RelatedContentSection(
              related: _related!,
              onOpen: _openRelated,
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [player],
    );
  }

  Widget _buildErrorView({required String message, VoidCallback? onRetry}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSizes.paddingL),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 64, color: AppColors.error),
            SizedBox(height: Screen.getVerticalSize(12)),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppTypography.bodyTextLargeMedium.copyWith(
                color: AppColors.alwaysWhite,
              ),
            ),
            if (onRetry != null) ...[
              SizedBox(height: Screen.getVerticalSize(16)),
              TextButton(
                onPressed: onRetry,
                child: Text(
                  'Retry',
                  style: AppTypography.bodyTextSemiBold.copyWith(
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.alwaysWhite),
      );
    }

    if (_error != null) {
      return _buildErrorView(message: _error!, onRetry: _retryPlayer);
    }

    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth == 0 || constraints.maxHeight == 0) {
          return const SizedBox.shrink();
        }

        final screenAspectRatio = constraints.maxWidth / constraints.maxHeight;

        final Widget stack = Stack(
          key: _playerKey,
          fit: StackFit.loose,
          children: [
            PodVideoPlayer(
              controller: controller,
              backgroundColor: _isReel
                  ? Colors.black
                  : AppColors.videoPlayerBgColor,
              matchFrameAspectRatioToVideo: true,
              // Without this pod_player stretches the picture to 16:9.
              matchVideoAspectRatioToFrame: _isReel,
              showFullScreenButton: !_isReel,
              alwaysShowProgressBar: false,
              podProgressBarConfig: PodProgressBarConfig(
                playingBarColor: AppColors.primary,
                circleHandlerColor: AppColors.primary,
                bufferedBarColor: AppColors.primary.withValues(alpha: 0.3),
                backgroundColor: AppColors.grey200,
              ),
              onToggleFullScreen: (isFullScreen) async {
                // Resolved before the awaits: pod_player pushes/pops its own
                // fullscreen route while they run, so reading it afterwards
                // is a use-across-async-gap. It is the root navigator's
                // overlay either way.
                final overlay = Overlay.of(context);

                if (isFullScreen) {
                  await SystemChrome.setPreferredOrientations([
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ]);
                  await SystemChrome.setEnabledSystemUIMode(
                    SystemUiMode.immersiveSticky,
                  );
                } else {
                  await SystemChrome.setPreferredOrientations([
                    DeviceOrientation.portraitUp,
                    DeviceOrientation.portraitDown,
                  ]);
                  await SystemChrome.setEnabledSystemUIMode(
                    SystemUiMode.manual,
                    overlays: SystemUiOverlay.values,
                  );
                }

                setState(() {
                  _isFullScreen = isFullScreen;
                });

                // Allow time for the new route to be pushed or popped by pod_player
                Future.delayed(const Duration(milliseconds: 300), () {
                  if (!mounted) return;
                  if (_watermarkEntry != null) {
                    _watermarkEntry!.remove();
                    overlay.insert(_watermarkEntry!);
                    _watermarkEntry!.markNeedsBuild();
                  }
                  _syncRelatedChip(overlay);
                });
              },
            ),
          ],
        );

        // A single Flex whose direction changes, not Row ↔ Column: those
        // are different widget types, so switching re-parented the
        // GlobalKey'd player subtree, which crashed ("StatefulElement.state")
        // when it happened in a frame that was already failing.
        return Flex(
          direction: screenAspectRatio > _lastAspectRatio
              ? Axis.horizontal
              : Axis.vertical,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [stack],
        );
      },
    );
  }
}
