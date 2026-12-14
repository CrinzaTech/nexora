import 'package:dio/dio.dart';
import 'package:nexora/core/error/failures.dart';

/// Learner-facing copy for transport failures. [AppErrorView] matches on
/// these to pick the right illustration, so change them in one place only.
const String kTimeoutMessage =
    'Connection timed out. Check your internet connection.';
const String kNoInternetMessage = 'No internet connection.';

/// Converts a [DioException] into the app's [Failure] sealed type.
Failure mapDioExceptionToFailure(DioException e) {
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return Failure.network(message: kTimeoutMessage);
    case DioExceptionType.connectionError:
      return Failure.network(message: kNoInternetMessage);
    case DioExceptionType.badResponse:
      final statusCode = e.response?.statusCode;
      final message = _extractServerMessage(e.response) ??
          'Server error (${statusCode ?? 'unknown'})';
      // Terms & Conditions refusals come back as 400 with a `status`.
      // Surfaced as 428 so checkout code can tell them apart from a
      // real payment problem without parsing the message.
      // A premium report the learner's institute has not unlocked: 403
      // with `status: PREMIUM_LOCKED`. Surfaced as 402 so the report page
      // shows its premium lock screen instead of a plain error.
      if (_hasStatus(e.response, 'PREMIUM_LOCKED')) {
        return Failure.server(
          message: message,
          statusCode: premiumLockedStatusCode,
        );
      }
      if (_isTermsRefusal(e.response)) {
        return Failure.server(
          message: message,
          statusCode: termsRefusedStatusCode,
        );
      }
      return Failure.server(message: message, statusCode: statusCode);
    case DioExceptionType.cancel:
      return Failure.unknown(message: 'Request was cancelled.');
    case DioExceptionType.badCertificate:
      return Failure.network(message: 'SSL certificate error.');
    case DioExceptionType.unknown:
      return Failure.unknown(message: e.message ?? 'An unknown error occurred.');
  }
}

/// Pseudo status for a create-order refused over Terms & Conditions
/// (`TERMS_REQUIRED` / `TERMS_CHANGED`). Never sent by the server itself.
const int termsRefusedStatusCode = 428;

/// Pseudo status for a premium feature the institute has not unlocked
/// (`PREMIUM_LOCKED`). Never sent by the server itself.
const int premiumLockedStatusCode = 402;

bool _hasStatus(Response? response, String value) {
  final data = response?.data;
  if (data is! Map) return false;
  return (data['status'] ?? data['Status']) == value;
}

bool _isTermsRefusal(Response? response) {
  final data = response?.data;
  if (data is! Map) return false;
  final status = data['status'] ?? data['Status'];
  return status == 'TERMS_REQUIRED' || status == 'TERMS_CHANGED';
}

/// Pulls a user-readable error string off the response body when the
/// backend ships one. The API is not consistent about casing —
/// `Message` (PascalCase) on auth + assignment endpoints, `message`
/// (camelCase) on courses / payments — so the lookup walks several
/// known shapes and returns the first non-empty hit. Falls through
/// to `null` so the caller's "Server error (N)" default takes over.
String? _extractServerMessage(Response? response) {
  try {
    final data = response?.data;
    if (data is! Map) return null;
    const candidateKeys = [
      'message',
      'Message',
      'error',
      'Error',
      'errorMessage',
      'ErrorMessage',
      'detail',
      'Detail',
    ];
    for (final key in candidateKeys) {
      final value = data[key];
      if (value is String && value.trim().isNotEmpty) return value;
    }

    // ASP.NET `ProblemDetails`, raised by `[ApiController]` before the
    // handler runs — a missing or malformed field. It carries no
    // `message` at all, so without this a "Phone number is required."
    // reaches the user as "Server error (400)".
    //
    // The field errors are preferred over `title`, which is always the
    // generic "One or more validation errors occurred."
    final errors = data['errors'] ?? data['Errors'];
    if (errors is Map) {
      for (final entry in errors.values) {
        if (entry is List) {
          for (final line in entry) {
            if (line is String && line.trim().isNotEmpty) return line;
          }
        } else if (entry is String && entry.trim().isNotEmpty) {
          return entry;
        }
      }
    }

    final title = data['title'] ?? data['Title'];
    if (title is String && title.trim().isNotEmpty) return title;
  } catch (_) {}
  return null;
}

/// The live-session playback endpoint's 410 carries a machine-readable
/// session status alongside the message:
///
/// ```json
/// { "success": false, "message": "The host has paused the stream.", "status": "Paused" }
/// ```
///
/// Surfaced as [Failure.sessionStatus] whenever a 410 body has one, whatever
/// the value — the *caller* decides which statuses are terminal (deny-list:
/// `Ended` / `Cancelled`) and treats everything else, known or not, as "no
/// media yet". Returns null for any other response, including a 410 with no
/// `status` (an older backend), which then maps as a plain server failure.
Failure? liveSessionStatusFailure(DioException e) {
  if (e.response?.statusCode != 410) return null;
  final data = e.response?.data;
  if (data is! Map) return null;
  // The contract says `status` / `message`, but the deployed error path
  // serialises PascalCase (`{"Success":false,"Message":…,"Status":"Paused"}`)
  // while the 200 path is camelCase — same inconsistency
  // [_extractServerMessage] already tolerates. Accept both, or a terminal
  // `Status: "Ended"` silently degrades to the waiting screen.
  final status = _firstString(data, const ['status', 'Status']);
  if (status == null) return null;
  final message = _firstString(data, const ['message', 'Message']);
  return Failure.sessionStatus(message: message ?? '', status: status);
}

String? _firstString(Map data, List<String> keys) {
  for (final key in keys) {
    final value = data[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}
