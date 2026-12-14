import 'package:nexora/core/bloc/safe_cubit.dart';
import 'package:nexora/core/error/failures.dart';
import 'package:nexora/core/network/network_exception_mapper.dart';
import 'package:nexora/features/course_performance/data/course_performance_repository.dart';
import 'package:nexora/features/course_performance/data/models/course_performance.dart';

sealed class CoursePerformanceState {
  const CoursePerformanceState();
}

class CoursePerformanceLoading extends CoursePerformanceState {
  const CoursePerformanceLoading();
}

class CoursePerformanceLoaded extends CoursePerformanceState {
  final CoursePerformance report;
  const CoursePerformanceLoaded(this.report);
}

/// The report is a premium add-on the learner's institute has not unlocked
/// (trial never started, or the trial / paid year ended).
class CoursePerformanceLocked extends CoursePerformanceState {
  final String message;
  const CoursePerformanceLocked(this.message);
}

class CoursePerformanceError extends CoursePerformanceState {
  final String message;
  const CoursePerformanceError(this.message);
}

class CoursePerformanceCubit extends SafeCubit<CoursePerformanceState> {
  final CoursePerformanceRepository _repository;

  CoursePerformanceCubit(this._repository)
    : super(const CoursePerformanceLoading());

  Future<void> load(int courseId, {bool silent = false}) async {
    if (!silent) emit(const CoursePerformanceLoading());
    final result = await _repository.getPerformance(courseId);
    result.fold((failure) {
      // Locked wins even over a report on screen: access just ended.
      if (failure is ServerFailure &&
          failure.statusCode == premiumLockedStatusCode) {
        emit(CoursePerformanceLocked(failure.message));
        return;
      }
      // A failed pull-to-refresh keeps the report already on screen.
      if (!silent || state is! CoursePerformanceLoaded) {
        emit(
          CoursePerformanceError(
            failure.message.isNotEmpty
                ? failure.message
                : 'Could not load your performance. Please try again.',
          ),
        );
      }
    }, (report) => emit(CoursePerformanceLoaded(report)));
  }
}
