import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';

import 'package:nexora/core/error/failures.dart';
import 'package:nexora/core/network/api_endpoints.dart';
import 'package:nexora/core/network/network_exception_mapper.dart';
import 'package:nexora/features/course_performance/data/models/course_performance.dart';

/// Loads the learner's performance report for one course.
///
/// Uses Dio directly rather than the generated ApiClient so the feature
/// needs no build_runner step.
class CoursePerformanceRepository {
  final Dio _dio;

  CoursePerformanceRepository(this._dio);

  ({bool locked, String? message})? _access;
  DateTime? _accessAt;

  /// Whether "My performance" is locked for the learner's institute (premium
  /// add-on not activated, or its trial / paid year ended). Kept for a minute
  /// so opening several courses asks once. Null when it could not be checked:
  /// the menu then shows no lock and the report page decides.
  Future<({bool locked, String? message})?> getAccess() async {
    final at = _accessAt;
    if (_access != null && at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 1)) {
      return _access;
    }
    try {
      final response = await _dio.get<dynamic>(ApiEndpoints.coursePerformanceAccess);
      final body = response.data;
      final data = body is Map<String, dynamic> ? body['data'] : null;
      if (data is! Map<String, dynamic>) return null;
      _access = (
        locked: data['locked'] == true,
        message: data['message'] as String?,
      );
      _accessAt = DateTime.now();
      return _access;
    } catch (_) {
      return null;
    }
  }

  Future<Either<Failure, CoursePerformance>> getPerformance(int courseId) async {
    try {
      final response = await _dio.get<dynamic>(
        ApiEndpoints.coursePerformance.replaceFirst('{courseId}', '$courseId'),
      );
      final body = response.data;
      final data = body is Map<String, dynamic> ? body['data'] : null;
      if (data is! Map<String, dynamic>) {
        return const Left(
          Failure.server(message: 'The report could not be read.'),
        );
      }
      return Right(CoursePerformance.fromJson(data));
    } on DioException catch (e) {
      return Left(mapDioExceptionToFailure(e));
    } catch (e) {
      return Left(Failure.unknown(message: e.toString()));
    }
  }
}
