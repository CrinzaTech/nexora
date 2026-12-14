import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'package:nexora/core/constants/storage_keys.dart';
import 'package:nexora/core/network/api_endpoints.dart';
import 'package:nexora/core/session/session_service.dart';
import 'package:nexora/core/storage/secure_storage.dart';
import 'package:nexora/features/courses/data/models/course_model.dart';
import 'package:nexora/features/courses/domain/usecases/get_course_detail_usecase.dart';
import 'package:nexora/features/downloads/data/models/offline_item.dart';
import 'package:nexora/features/downloads/data/services/offline_cipher.dart';
import 'package:nexora/features/downloads/data/services/offline_download_worker.dart';
import 'package:nexora/features/downloads/data/services/offline_media_server.dart';

/// Something the learner can be told as is.
class OfflineException implements Exception {
  final String message;
  const OfflineException(this.message);

  @override
  String toString() => message;
}

/// Course videos and PDFs kept inside the app for use without internet.
///
/// What protects them:
///   * Files are AES-256 encrypted, under random names, in storage only this
///     app can read. The key lives in the platform keystore / keychain. No
///     decrypted copy is ever written to disk.
///   * Each file belongs to the learner who downloaded it. Signing out
///     deletes everything; another learner never sees it.
///   * A file opens until the course access ends. Whenever the app is online
///     [sync] asks the server what is still allowed and deletes the rest:
///     the educator switched downloads off, access ended or was removed, or
///     the file was taken out of the course.
///
/// Downloads run one at a time, survive an app restart and continue from
/// where they stopped.
class OfflineLibrary extends ChangeNotifier with WidgetsBindingObserver {
  final Dio _dio;
  final SessionService _session;
  final GetCourseDetailUseCase _getCourseDetail;

  OfflineLibrary(this._dio, this._session, this._getCourseDetail);

  static const MethodChannel _channel = MethodChannel('crinza/offline_storage');
  static const String _indexName = 'index.json';

  /// The server accepts at most 20 courses per request.
  static const int _maxCoursesPerCheck = 20;
  static const int _maxNetworkRetries = 3;

  /// Tolerated backwards clock correction before dates are distrusted.
  static const int _clockToleranceMs = 10 * 60 * 1000;

  final List<OfflineItem> _items = [];

  /// Not stored: signed links expire, so a restart fetches fresh ones.
  final Map<String, String> _urls = {};
  final Map<String, int> _networkRetries = {};
  final Set<String> _relinked = {};
  final Map<int, String> _courseNames = {};

  Directory? _dir;
  Future<void>? _loading;
  Future<void> _writes = Future<void>.value();
  Uint8List? _key;

  /// Latest time this phone has shown. A clock set back to before it is how
  /// someone would stretch an expired download.
  int _lastSeen = 0;
  DateTime? _lastSync;

  OfflineItem? _active;
  OfflineDownload? _activeDownload;

  String _viewerName = '';
  String _viewerPhone = '';

  // ── Reading ──────────────────────────────────────────────────────────

  /// The signed-in learner's downloads, oldest first.
  List<OfflineItem> get items {
    final owner = _owner;
    if (owner == null) return const [];
    return _items.where((e) => e.owner == owner).toList(growable: false);
  }

  OfflineItem? itemFor(int courseId, String nodeId) {
    final owner = _owner;
    for (final e in _items) {
      if (e.owner == owner && e.courseId == courseId && e.nodeId == nodeId) return e;
    }
    return null;
  }

  OfflineItem? itemById(String id) {
    final owner = _owner;
    for (final e in _items) {
      if (e.id == id && e.owner == owner) return e;
    }
    return null;
  }

  /// Why a finished download can't be opened now, or null when it can.
  String? blockedReason(OfflineItem item) {
    if (item.expiresAt == null) return null;
    if (DateTime.now().millisecondsSinceEpoch < _lastSeen - _clockToleranceMs) {
      return "Your phone's date and time look wrong. Correct them, or connect to the internet.";
    }
    return item.isExpired ? 'Your access to this course has ended.' : null;
  }

  /// Name and phone for the video watermark, remembered because the profile
  /// can't be loaded without internet.
  (String, String) get viewer => (_viewerName, _viewerPhone);

  void rememberViewer(String name, String phone) {
    if (name.isEmpty && phone.isEmpty) return;
    if (name == _viewerName && phone == _viewerPhone) return;
    _viewerName = name;
    _viewerPhone = phone;
    unawaited(_load().then((_) => _save()));
  }

  /// Called when a course page loads: remembers its name for the Downloads
  /// screen and re-checks access while we are known to be online.
  void noteCourse(int courseId, String title) {
    _courseNames[courseId] = title;
    unawaited(sync(minAge: const Duration(minutes: 1)));
  }

  // ── Lifecycle ────────────────────────────────────────────────────────

  Future<void> init() async {
    await _load();
    WidgetsBinding.instance.addObserver(this);
    Connectivity().onConnectivityChanged.listen((r) {
      if (r.any((c) => c != ConnectivityResult.none)) unawaited(_backOnline());
    });
    final now = await Connectivity().checkConnectivity();
    if (now.any((c) => c != ConnectivityResult.none)) await _backOnline();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_backOnline());
  }

  Future<void> _backOnline() async {
    await sync(minAge: const Duration(minutes: 1));
    for (final item in items) {
      if (item.status == OfflineStatus.waiting) {
        item.status = OfflineStatus.queued;
        _networkRetries.remove(item.id);
      }
    }
    _pump();
  }

  Future<void> _load() => _loading ??= _readIndex();

  Future<void> _readIndex() async {
    try {
      final dir = await _directory();
      final index = File('${dir.path}/$_indexName');
      if (await index.exists()) {
        final raw = jsonDecode(await index.readAsString());
        if (raw is Map) {
          _lastSeen = (raw['lastSeen'] as num?)?.toInt() ?? 0;
          _viewerName = raw['name'] as String? ?? '';
          _viewerPhone = raw['phone'] as String? ?? '';
          for (final e in raw['items'] as List<dynamic>? ?? const []) {
            final item = OfflineItem.fromJson(e);
            if (item == null) continue;
            final file = _fileOf(item);
            item.receivedBytes = await file.exists() ? await file.length() : 0;
            // A finished file that is gone or cut short can't be opened.
            if (item.isDone &&
                (item.receivedBytes == 0 || item.receivedBytes < item.totalBytes)) {
              item.status = OfflineStatus.waiting;
            }
            _items.add(item);
          }
        }
      }
      final known = {for (final e in _items) e.id, _indexName};
      await for (final entity in dir.list()) {
        final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (!known.contains(name)) await entity.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('OfflineLibrary: load failed — $e');
    }
    _touchClock();
    notifyListeners();
  }

  /// Excluded from cloud backups on both platforms: the files are large, and
  /// useless on another phone without this one's key.
  Future<Directory> _directory() async {
    final ready = _dir;
    if (ready != null) return ready;
    final support = await getApplicationSupportDirectory();
    // Android's no_backup folder sits beside files/ (Context.getNoBackupFilesDir).
    final root = Platform.isAndroid
        ? '${support.parent.path}/no_backup'
        : support.path;
    final dir = await Directory('$root/offline').create(recursive: true);
    if (Platform.isIOS) {
      try {
        await _channel.invokeMethod<void>('excludeFromBackup', {'path': dir.path});
      } catch (e) {
        debugPrint('OfflineLibrary: backup exclusion failed — $e');
      }
    }
    return _dir = dir;
  }

  /// Only valid once [_load] has resolved the directory.
  File _fileOf(OfflineItem item) => File('${_dir!.path}/${item.id}');

  Future<void> _save() {
    return _writes = _writes.then((_) async {
      try {
        final dir = await _directory();
        final temp = File('${dir.path}/$_indexName.tmp');
        await temp.writeAsString(
          jsonEncode({
            'lastSeen': _lastSeen,
            'name': _viewerName,
            'phone': _viewerPhone,
            'items': [for (final e in _items) e.toJson()],
          }),
          flush: true,
        );
        // Rename is atomic: a kill mid-write can't lose the whole list.
        await temp.rename('${dir.path}/$_indexName');
      } catch (e) {
        debugPrint('OfflineLibrary: save failed — $e');
      }
    });
  }

  void _touchClock() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now > _lastSeen) _lastSeen = now;
  }

  // ── Owner and key ────────────────────────────────────────────────────

  String? _ownerToken;
  String? _ownerValue;

  /// "org:learner" from the access token, or null when signed out.
  String? get _owner {
    final token = _session.token;
    if (token == null || token.isEmpty) return null;
    if (token != _ownerToken) {
      _ownerToken = token;
      _ownerValue = ownerOf(token);
    }
    return _ownerValue;
  }

  @visibleForTesting
  static String? ownerOf(String token) {
    try {
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))),
      );
      final id = payload['id'];
      return id == null ? null : '${payload['orgId']}:$id';
    } catch (_) {
      return null;
    }
  }

  static const OfflineException _noKey = OfflineException(
    "This phone's secure storage isn't available, so offline files can't be used.",
  );

  Future<Uint8List> _loadKey({bool create = false}) async {
    final cached = _key;
    if (cached != null) return cached;
    String? stored;
    try {
      stored = await secureStorage.read(key: StorageKeys.offlineFileKey);
    } catch (_) {
      // Unreadable is not the same as absent: never replace a key that may
      // come back, or every existing download is lost.
      throw _noKey;
    }
    if (stored != null && stored.isNotEmpty) {
      return _key = base64Decode(stored);
    }
    if (!create) throw _noKey;
    final fresh = base64Encode(OfflineCipher.randomBytes(OfflineCipher.keyLength));
    await secureStorage.write(key: StorageKeys.offlineFileKey, value: fresh);
    // The write swallows its errors on phones with a broken keystore, so read
    // it back before trusting hundreds of megabytes to it.
    String? check;
    try {
      check = await secureStorage.read(key: StorageKeys.offlineFileKey);
    } catch (_) {}
    if (check != fresh) throw _noKey;
    // No key existed, so nothing already here can be opened.
    for (final item in List.of(_items)) {
      await _delete(item);
    }
    return _key = base64Decode(fresh);
  }

  // ── Access check ─────────────────────────────────────────────────────

  Future<bool>? _syncing;

  /// Asks the server what may be kept and deletes the rest. Returns false,
  /// changing nothing, when it can't be reached.
  Future<bool> sync({Duration minAge = Duration.zero}) {
    final last = _lastSync;
    if (last != null && DateTime.now().difference(last).abs() < minAge) {
      return Future.value(true);
    }
    return _syncing ??= _sync().whenComplete(() => _syncing = null);
  }

  Future<bool> _sync() async {
    await _load();
    final owner = _owner;
    if (owner == null) return false;

    final hadItems = _items.isNotEmpty;
    for (final item in _items.where((e) => e.owner != owner).toList()) {
      await _delete(item);
    }
    final courseIds = {for (final e in _items) e.courseId}.toList();
    for (var i = 0; i < courseIds.length; i += _maxCoursesPerCheck) {
      final batch = courseIds.skip(i).take(_maxCoursesPerCheck).toList();
      final access = await _fetchAccess(batch);
      if (access == null || _owner != owner) return false;
      for (final item in _items.toList()) {
        final course = access[item.courseId];
        if (course == null) continue; // not answered for: leave alone
        if (!course.nodeIds.contains(item.nodeId)) {
          await _delete(item);
        } else {
          item.coursePurchasedId = course.purchasedId;
          item.expiresAt = course.expiresAt;
        }
      }
    }
    _lastSync = DateTime.now();
    // The server has just confirmed access, so today's clock is the new base.
    _lastSeen = _lastSync!.millisecondsSinceEpoch;
    if (hadItems) await _save();
    notifyListeners();
    _pump(); // the running download may have been one of those deleted
    return true;
  }

  Future<Map<int, _CourseAccess>?> _fetchAccess(List<int> courseIds) async {
    try {
      final response = await _dio.get<dynamic>(
        ApiEndpoints.courseOfflineAccess,
        queryParameters: {'courseIds': courseIds.join(',')},
      );
      final data = (response.data as Map)['data'] as List;
      return {
        for (final e in data.cast<Map<dynamic, dynamic>>())
          (e['courseId'] as num).toInt(): _CourseAccess(
            purchasedId: (e['coursePurchasedId'] as num).toInt(),
            expiresAt: e['accessExpiresAt'] == null
                ? null
                : DateTime.parse(e['accessExpiresAt'] as String).millisecondsSinceEpoch,
            nodeIds: {for (final n in e['nodeIds'] as List) n.toString()},
          ),
      };
    } catch (e) {
      debugPrint('OfflineLibrary: access check failed — $e');
      return null;
    }
  }

  // ── Downloading ──────────────────────────────────────────────────────

  final Set<String> _adding = {};

  /// Queues [module]. Throws [OfflineException] when it can't be.
  Future<void> download(
    CourseContent module, {
    required int courseId,
    required bool activateWatermark,
  }) async {
    final guard = '$courseId|${module.nodeId}';
    if (!_adding.add(guard)) return;
    try {
      await _load();
      final owner = _owner;
      final url = module.primaryUrl;
      if (owner == null || url == null || url.isEmpty) {
        throw const OfflineException("This file can't be downloaded right now.");
      }
      final existing = itemFor(courseId, module.nodeId);
      if (existing != null) return retry(existing);

      await _loadKey(create: true);
      // The page may be hours old; the server decides, and supplies the date
      // the file must stop opening.
      final access = (await _fetchAccess([courseId]))?[courseId];
      if (access == null) {
        throw const OfflineException(
          'Could not start the download. Check your internet connection.',
        );
      }
      if (!access.nodeIds.contains(module.nodeId)) {
        throw const OfflineException('Download is no longer allowed for this file.');
      }

      final name = (Uri.tryParse(url)?.pathSegments ?? const []).lastOrNull ?? '';
      final dot = name.lastIndexOf('.');
      final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
      final item = OfflineItem(
        id: OfflineCipher.randomBytes(
          16,
        ).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        owner: owner,
        courseId: courseId,
        courseName: _courseNames[courseId] ?? '',
        nodeId: module.nodeId,
        title: module.nodeName,
        isVideo: module.type == CourseContentType.video,
        extension: RegExp(r'^[a-z0-9]{2,5}$').hasMatch(extension) ? extension : '',
        nonce: base64Encode(OfflineCipher.randomBytes(OfflineCipher.nonceLength)),
        coursePurchasedId: access.purchasedId,
        expiresAt: access.expiresAt,
        activateWatermark: activateWatermark,
        isReel: module.isReelVideo,
      );
      _urls[item.id] = url;
      _items.add(item);
      await _save();
      notifyListeners();
      _pump();
    } finally {
      _adding.remove(guard);
    }
  }

  void retry(OfflineItem item) {
    if (item.status != OfflineStatus.failed && item.status != OfflineStatus.waiting) {
      return;
    }
    item
      ..status = OfflineStatus.queued
      ..error = null;
    _networkRetries.remove(item.id);
    _relinked.remove(item.id);
    notifyListeners();
    _pump();
  }

  /// Deletes a download, or cancels one in progress.
  Future<void> remove(OfflineItem item) async {
    await _delete(item);
    await _save();
    notifyListeners();
    _pump();
  }

  Future<void> _delete(OfflineItem item) async {
    if (identical(_active, item)) {
      _activeDownload?.cancel();
      _activeDownload = null;
      _active = null;
    }
    _items.remove(item);
    _urls.remove(item.id);
    _networkRetries.remove(item.id);
    _relinked.remove(item.id);
    try {
      final file = _fileOf(item);
      if (await file.exists()) await file.delete();
    } catch (e) {
      // Left behind encrypted; the next launch sweeps unknown files.
      debugPrint('OfflineLibrary: delete failed — $e');
    }
  }

  /// Downloads leave with the account, like everything else it stored.
  Future<void> clearForLogout() async {
    await _load();
    for (final item in List.of(_items)) {
      await _delete(item);
    }
    _viewerName = '';
    _viewerPhone = '';
    _courseNames.clear();
    _lastSync = null;
    await _save();
    _key = null;
    await secureStorage.delete(key: StorageKeys.offlineFileKey);
    notifyListeners();
  }

  void _pump() {
    if (_active != null) return;
    final next = items.where((e) => e.status == OfflineStatus.queued).firstOrNull;
    if (next == null) return;
    _active = next;
    next.status = OfflineStatus.downloading;
    notifyListeners();
    unawaited(
      _run(next).catchError((Object e) {
        _finish(next, OfflineStatus.failed, error: e is OfflineException ? e.message : null);
      }),
    );
  }

  Future<void> _run(OfflineItem item) async {
    final key = await _loadKey();
    var url = _urls[item.id];
    if (url == null) {
      final result = await _getCourseDetail(courseId: item.courseId);
      if (!identical(_active, item)) return;
      final course = result.fold((_) => null, (c) => c);
      if (course == null) return _finish(item, OfflineStatus.waiting);
      url = _findNode(course.courseNodes?.content, item.nodeId)?.primaryUrl;
      if (url == null || url.isEmpty) {
        return _finish(
          item,
          OfflineStatus.failed,
          error: 'This file is no longer available.',
        );
      }
      _urls[item.id] = url;
    }
    if (!identical(_active, item)) return;

    final download = _activeDownload = OfflineDownload(
      OfflineDownloadRequest(
        url: url,
        path: _fileOf(item).path,
        key: key,
        nonce: base64Decode(item.nonce),
        etag: item.etag,
      ),
    );
    await for (final event in download.events) {
      // Cancelled or deleted while this event was on its way.
      if (!identical(_active, item)) return;
      switch (event) {
        case OfflineDownloadStarted(:final totalBytes, :final etag):
          item
            ..totalBytes = totalBytes
            ..etag = etag;
          unawaited(_save());
          notifyListeners();
        case OfflineDownloadProgress(:final receivedBytes):
          item.receivedBytes = receivedBytes;
          _networkRetries.remove(item.id);
          notifyListeners();
        case OfflineDownloadDone():
          if (item.totalBytes == 0) item.totalBytes = item.receivedBytes;
          _finish(item, OfflineStatus.done);
        case OfflineDownloadFailed(:final error):
          await _onFailed(item, error);
      }
    }
  }

  Future<void> _onFailed(OfflineItem item, OfflineDownloadError error) async {
    switch (error) {
      case OfflineDownloadError.network:
        final tries = (_networkRetries[item.id] ?? 0) + 1;
        _networkRetries[item.id] = tries;
        if (tries > _maxNetworkRetries) {
          return _finish(item, OfflineStatus.waiting);
        }
        await Future<void>.delayed(Duration(seconds: 3 * tries));
        _finish(item, OfflineStatus.queued);
      case OfflineDownloadError.link:
        // The signed link ran out. One fresh link; refused again means no.
        _urls.remove(item.id);
        if (_relinked.add(item.id)) {
          _finish(item, OfflineStatus.queued);
        } else {
          _finish(item, OfflineStatus.failed, error: 'This file is no longer available.');
        }
      case OfflineDownloadError.storage:
        _finish(item, OfflineStatus.failed, error: "Couldn't save the file. Check your phone's free space.");
      case OfflineDownloadError.other:
        _finish(item, OfflineStatus.failed);
    }
  }

  void _finish(OfflineItem item, OfflineStatus status, {String? error}) {
    if (!identical(_active, item)) return;
    _active = null;
    _activeDownload = null;
    item
      ..status = status
      ..error = error;
    if (status == OfflineStatus.done) {
      _urls.remove(item.id);
      _networkRetries.remove(item.id);
      _relinked.remove(item.id);
    }
    unawaited(_save());
    notifyListeners();
    _pump();
  }

  static CourseContent? _findNode(List<CourseContent>? nodes, String nodeId) {
    for (final node in nodes ?? const <CourseContent>[]) {
      if (node.nodeId == nodeId) return node;
      final inside = _findNode(node.children, nodeId);
      if (inside != null) return inside;
    }
    return null;
  }

  // ── Opening ──────────────────────────────────────────────────────────

  Future<Uint8List> _prepare(OfflineItem? item) async {
    if (item == null || !item.isDone) {
      throw const OfflineException('This download is no longer available.');
    }
    final blocked = blockedReason(item);
    if (blocked != null) throw OfflineException(blocked);
    _touchClock();
    unawaited(_save());
    final key = await _loadKey();
    if (!await _fileOf(item).exists()) {
      throw const OfflineException('This download is no longer available.');
    }
    return key;
  }

  /// A local address the video player can stream from. The caller must stop
  /// the returned server when the player closes.
  Future<OfflineMediaServer> openVideo(String id) async {
    await _load();
    final item = itemById(id);
    final key = await _prepare(item);
    return OfflineMediaServer.start(
      path: _fileOf(item!).path,
      extension: item.extension,
      key: key,
      nonce: base64Decode(item.nonce),
    );
  }

  /// The decrypted PDF, in memory only.
  Future<Uint8List> readPdf(String id) async {
    await _load();
    final item = itemById(id);
    final key = await _prepare(item);
    return decryptFile(_fileOf(item!).path, key, base64Decode(item.nonce));
  }

  @visibleForTesting
  static Future<Uint8List> decryptFile(String path, Uint8List key, Uint8List nonce) {
    return Isolate.run(() {
      final bytes = File(path).readAsBytesSync();
      OfflineCipher(key, nonce).apply(bytes, 0);
      return bytes;
    });
  }
}

class _CourseAccess {
  final int purchasedId;
  final int? expiresAt;
  final Set<String> nodeIds;

  const _CourseAccess({
    required this.purchasedId,
    required this.expiresAt,
    required this.nodeIds,
  });
}
