import 'package:nexora/features/course_performance/data/course_performance_repository.dart';
import 'package:nexora/features/course_performance/presentation/widgets/performance_access.dart';
import 'package:nexora/core/services/recent_videos_store.dart';
import 'package:nexora/core/services/recent_courses_store.dart';
import 'package:nexora/core/services/course_bookmark_store.dart';
import 'package:nexora/core/config/di/dependency_injection.dart';
import 'package:nexora/core/config/payment_policy.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/theme/app_sizes.dart';
import 'package:nexora/core/theme/app_typography.dart';
import 'package:nexora/core/theme/responsive_helper.dart';
import 'package:nexora/core/theme/screen.dart';
import 'package:nexora/core/utils/utils.dart';
import 'package:nexora/core/widgets/custom_appbar_widget.dart';
import 'package:nexora/core/widgets/custom_network_image.dart';
import 'package:nexora/core/widgets/custom_snackbar.dart';
import 'package:nexora/core/widgets/custom_outlined_action_button.dart';
import 'package:nexora/core/widgets/rating_and_review_row_widget.dart';
import 'package:nexora/core/widgets/scrolling_title.dart';
import 'package:nexora/core/widgets/star_rating.dart';
import 'package:nexora/features/bundles/presentation/widgets/bundle_rails.dart';
import 'package:nexora/features/bundles/presentation/widgets/related_rails.dart';
import 'package:nexora/features/courses/data/models/course_model.dart';
import 'package:nexora/features/courses/presentation/bloc/course_detail_cubit.dart';
import 'package:nexora/features/courses/domain/usecases/get_free_content_usecase.dart';
import 'package:nexora/features/courses/presentation/bloc/course_reviews_cubit.dart';
import 'package:nexora/features/courses/presentation/course_share.dart';
import 'package:nexora/core/router/app_routes.dart';
import 'package:nexora/features/courses/presentation/folder_navigation_cache.dart';
import 'package:nexora/features/courses/presentation/related_content_registry.dart';
import 'package:nexora/features/courses/presentation/widgets/module_card_widget.dart';
import 'package:nexora/features/courses/presentation/widgets/write_review_dialog.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:shimmer/shimmer.dart';

import '../widgets/view_demo_buy_now_row_widget.dart';
import 'package:nexora/features/courses/presentation/widgets/course_cover.dart';
import 'package:nexora/features/downloads/data/services/offline_library.dart';
import 'package:nexora/core/widgets/whole_image.dart';

/// Course Detail Screen — loads full course data from `/api/v1/course/{courseId}`.
class CourseDetailPage extends StatelessWidget {
  final int courseId;

  /// Optional title hint (e.g. [ctaName] from a banner tap). Shown in the
  /// AppBar immediately while the API is loading; replaced by the real
  /// [Course.courseTitle] once the data arrives.
  final String? courseTitle;

  /// Tab to open on: 0 About · 1 Content · 2 Reviews. Notification deep
  /// links land on Content — a "new content added" push that opened on
  /// the About blurb would make the user hunt for what changed.
  final int initialTabIndex;

  /// From the Home "Live classes" rail: the live-class node to scroll to
  /// and highlight once the course loads (purchased courses only), with
  /// the folders above it — outermost first — walked into on the way.
  /// [focusRoomId] is the fallback lookup (the node's `url`) if the id
  /// doesn't match the loaded tree.
  final String? focusNodeId;
  final String? focusRoomId;
  final List<String> focusParentNodeIds;

  /// Discover → Free Content: loads the org's Free Content instead of
  /// [courseId] (pass 0). Its id is only known once it loads, so reviews
  /// load after it.
  final bool freeContent;

  const CourseDetailPage({
    super.key,
    required this.courseId,
    this.courseTitle,
    this.initialTabIndex = 0,
    this.focusNodeId,
    this.focusRoomId,
    this.focusParentNodeIds = const [],
    this.freeContent = false,
  });

  @override
  Widget build(BuildContext context) {
    final view = _CourseDetailView(
      courseId: courseId,
      courseTitle: courseTitle,
      initialTabIndex: initialTabIndex,
      focusNodeId: focusNodeId,
      focusRoomId: focusRoomId,
      focusParentNodeIds: focusParentNodeIds,
      freeContent: freeContent,
    );
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => freeContent
              ? (sl<CourseDetailCubit>()..loadFreeContent())
              : (sl<CourseDetailCubit>()..load(courseId)),
        ),
        BlocProvider(
          create: (_) => freeContent
              ? sl<CourseReviewsCubit>()
              : (sl<CourseReviewsCubit>()..load(courseId)),
        ),
      ],
      child: !freeContent
          ? view
          : BlocListener<CourseDetailCubit, CourseDetailState>(
              listener: (context, state) => state.maybeWhen(
                loaded: (course) =>
                    context.read<CourseReviewsCubit>().load(course.courseId),
                orElse: () => null,
              ),
              child: view,
            ),
    );
  }
}

class _CourseDetailView extends StatefulWidget {
  final int courseId;
  final String? courseTitle;
  final int initialTabIndex;
  final String? focusNodeId;
  final String? focusRoomId;
  final List<String> focusParentNodeIds;
  final bool freeContent;

  const _CourseDetailView({
    required this.courseId,
    this.courseTitle,
    this.initialTabIndex = 0,
    this.focusNodeId,
    this.focusRoomId,
    this.focusParentNodeIds = const [],
    this.freeContent = false,
  });

  @override
  State<_CourseDetailView> createState() => _CourseDetailViewState();
}

class _CourseDetailViewState extends State<_CourseDetailView>
    with TickerProviderStateMixin {
  /// Tab index used by both the body's [TabBar] and the Scaffold's
  /// bottom bar (so the bar can hide / show buttons based on the
  /// currently-selected tab).
  late TabController _tabController;

  /// Whether the Recent tab (unfinished videos of this course) is showing.
  /// It sits after Content, so Reviews moves from index 2 to 3 with it.
  bool _showRecent = false;

  /// This learner's purchase of the course, once loaded; 0 = none / preview.
  int _purchasedId = 0;

  /// Index of the Reviews tab — the bottom bar hides on it.
  int get _reviewsTabIndex => _showRecent ? 3 : 2;

  /// The title shown in the AppBar. Initialised from the [widget.courseTitle]
  /// hint (if provided) so something meaningful shows immediately; updated
  /// to the authoritative [Course.courseTitle] once the API responds.
  late String _displayTitle;

  /// The node the Content tab should scroll to and highlight — set once
  /// the course has loaded and the focus request has been resolved.
  String? _tabFocusNodeId;
  bool _focusHandled = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      // Clamped, not trusted: the index arrives from a query string that
      // a push payload can set.
      initialIndex: widget.initialTabIndex.clamp(0, 2),
    );
    sl<RecentVideosStore>().videos.addListener(_syncRecentTab);
    _displayTitle =
        (widget.courseTitle != null && widget.courseTitle!.isNotEmpty)
        ? widget.courseTitle!
        : 'Course Details';
  }

  /// Resolve the rail's focus request against the loaded tree — once.
  ///
  /// Purchased only: if the purchase lapsed between the rail and here
  /// (refund, expiry) the request is ignored and the bottom bar's Buy Now
  /// stands. Nested nodes walk their folders in order, exactly as the
  /// module card does; an id the tree no longer contains stops the walk
  /// and leaves the learner on the Content tab. Never opens the player.
  void _handleFocus(Course course) {
    if (_focusHandled) return;
    final nodeId = widget.focusNodeId;
    if (nodeId == null || nodeId.isEmpty) return;
    _focusHandled = true;
    if (!course.hasAccess) return;
    final nodes = course.courseNodes;
    final content = nodes?.content ?? const <CourseContent>[];
    if (content.isEmpty) return;

    final roomId = widget.focusRoomId;
    final target =
        _findNode(content, (n) => n.nodeId == nodeId) ??
        (roomId == null || roomId.isEmpty
            ? null
            : _findNode(content, (n) => n.isLiveClass && n.url == roomId));
    final targetId = target?.nodeId ?? nodeId;

    final folders = <CourseContent>[];
    for (final id in widget.focusParentNodeIds) {
      final folder = _findNode(content, (n) => n.nodeId == id && n.isFolder);
      if (folder == null) break;
      folders.add(folder);
    }
    if (folders.isEmpty) {
      setState(() => _tabFocusNodeId = targetId);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final activateWatermark = nodes?.activateWatermark ?? false;
      for (var i = 0; i < folders.length; i++) {
        final folder = folders[i];
        final last = i == folders.length - 1;
        FolderNavigationCache.put(folder);
        context.push(
          '${AppRoutes.folderContent}'
          '?folderId=${Uri.encodeComponent(folder.nodeId)}'
          '&courseId=${course.courseId}'
          '&coursePurchasedId=${course.coursePurchasedId}'
          '&activateWatermark=$activateWatermark'
          '${last ? '&focusNodeId=${Uri.encodeComponent(targetId)}' : ''}',
        );
      }
    });
  }

  static CourseContent? _findNode(
    List<CourseContent> content,
    bool Function(CourseContent) test,
  ) {
    for (final node in content) {
      if (test(node)) return node;
      final inner = _findNode(node.children, test);
      if (inner != null) return inner;
    }
    return null;
  }

  /// Shows the Recent tab while this purchase has an unfinished video, and
  /// hides it once the last one is watched to the end. The controller is
  /// rebuilt for the new tab count, keeping the learner on the same tab.
  void _syncRecentTab() {
    if (!mounted) return;
    final show =
        _purchasedId > 0 &&
        sl<RecentVideosStore>().forPurchase(_purchasedId).isNotEmpty;
    if (show == _showRecent) return;

    final old = _tabController;
    final i = old.index;
    // About 0 and Content 1 never move; Reviews shifts by one; leaving a
    // Recent tab that just emptied lands back on Content.
    final next = show
        ? (i >= 2 ? i + 1 : i)
        : (i == 2 ? 1 : (i > 2 ? i - 1 : i));
    setState(() {
      _showRecent = show;
      _tabController = TabController(
        length: show ? 4 : 3,
        vsync: this,
        initialIndex: next,
      );
    });
    // The old controller is still attached until this frame rebuilds.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// Pull-to-refresh: new modules, folders or videos the educator just
  /// published show up without leaving the page. The tab and its scroll
  /// position stay; on a failed refresh the current content stays too.
  Future<void> _refresh() async {
    final error = await context.read<CourseDetailCubit>().refresh(
      freeContent: widget.freeContent,
    );
    if (error != null && mounted) {
      CustomSnackbar.error(
        context,
        title: 'Couldn\'t refresh',
        message: error.isNotEmpty ? error : 'Please try again.',
      );
    }
  }

  @override
  void dispose() {
    sl<RecentVideosStore>().videos.removeListener(_syncRecentTab);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Screen().adaptDeviceScreenSize(context);
    return Scaffold(
      appBar: CustomAppBar(
        title: _displayTitle,
        centerTitle: true,
        titleColor: AppColors.textPrimary,
        actions: [
          BlocBuilder<CourseDetailCubit, CourseDetailState>(
            builder: (context, state) => state.maybeWhen(
              // Free content has no shareable course link — the course
              // endpoint can't see it (it's opened from Discover only) —
              // and no purchase to measure, so it gets no menu at all.
              loaded: (course) => course.isFreeContent
                  ? const SizedBox.shrink()
                  : _CourseMoreMenu(course: course),
              orElse: () => const SizedBox.shrink(),
            ),
          ),
        ],
      ),
      bottomNavigationBar: BlocBuilder<CourseDetailCubit, CourseDetailState>(
        // Action bar is gated on the course payload — and on the active
        // tab when the user has already purchased.
        builder: (context, state) => state.maybeWhen(
          loaded: (course) => AnimatedBuilder(
            animation: _tabController,
            builder: (context, _) => _CourseDetailBottomBar(
              course: course,
              isOnReviewsTab: _tabController.index == _reviewsTabIndex,
            ),
          ),
          orElse: () => const SizedBox.shrink(),
        ),
      ),
      body: BlocListener<CourseDetailCubit, CourseDetailState>(
        // Update the AppBar title as soon as the API response arrives.
        listener: (context, state) {
          state.maybeWhen(
            loaded: (course) {
              if (course.courseTitle.isNotEmpty &&
                  course.courseTitle != _displayTitle) {
                setState(() => _displayTitle = course.courseTitle);
              }
              // Every load (and refresh): the video page finds its
              // related content here, however the video is opened.
              RelatedContentRegistry.registerCourse(
                courseId: course.courseId,
                content: course.courseNodes?.content ?? const [],
                coursePurchasedId: course.coursePurchasedId,
                activateWatermark:
                    course.courseNodes?.activateWatermark ?? false,
                isFreeContent: course.isFreeContent,
              );
              _handleFocus(course);
              _purchasedId = course.hasAccess && !course.isFreeContent
                  ? course.coursePurchasedId
                  : 0;
              _syncRecentTab();
              // My Courses → Recent: only the learner's own courses.
              if (course.coursePurchasedId > 0 && !course.isFreeContent) {
                sl<RecentCoursesStore>().recordOpened(course.courseId);
                sl<OfflineLibrary>().noteCourse(
                  course.courseId,
                  course.courseTitle,
                );
              }
            },
            orElse: () {},
          );
        },
        child: BlocBuilder<CourseDetailCubit, CourseDetailState>(
          builder: (context, state) {
            return state.maybeWhen(
              loading: () => const _CourseDetailShimmer(),
              loaded: (course) => _CourseDetailBody(
                course: course,
                tabController: _tabController,
                focusNodeId: _tabFocusNodeId,
                showRecent: _showRecent,
                onRefresh: _refresh,
              ),
              error: (message) => _ErrorView(
                message: message,
                // Nothing published yet is not something that went wrong.
                isEmptyState:
                    widget.freeContent && message == kNoFreeContentMessage,
                onRetry: () => widget.freeContent
                    ? context.read<CourseDetailCubit>().loadFreeContent()
                    : context.read<CourseDetailCubit>().load(widget.courseId),
              ),
              orElse: () => const _CourseDetailShimmer(),
            );
          },
        ),
      ),
    );
  }
}

/// App-bar share action: sends a link that opens this course's Content
/// tab in the app (or the store when the recipient doesn't have it).
///
/// Stateful only to show progress while the cover image downloads — the
/// share sheet can't open until the file is on disk, and a button that
/// does nothing for a second reads as broken.
enum _CourseMenuAction { share, performance, bookmark }

/// ⋮ menu on the course screen: Share, and — once the learner holds a
/// purchase of this course (paid, bundle or Enroll+) — My performance.
/// The report stays reachable after access expires: it is a record of
/// what they did while enrolled.
class _CourseMoreMenu extends StatefulWidget {
  final Course course;

  const _CourseMoreMenu({required this.course});

  @override
  State<_CourseMoreMenu> createState() => _CourseMoreMenuState();
}

class _CourseMoreMenuState extends State<_CourseMoreMenu> {
  bool _preparing = false;

  /// "My performance" is a premium report the institute unlocks; shown
  /// with a lock until it does. Tapping still opens the report page, which
  /// explains the lock.
  bool _performanceLocked = false;

  bool get _hasPerformance => widget.course.coursePurchasedId > 0;

  @override
  void initState() {
    super.initState();
    if (_hasPerformance) {
      sl<CoursePerformanceRepository>().getAccess().then((access) {
        if (mounted && access != null) {
          setState(() => _performanceLocked = access.locked);
        }
      });
    }
  }

  Future<void> _share() async {
    if (_preparing) return;
    setState(() => _preparing = true);
    try {
      await CourseShare.share(context: context, course: widget.course);
    } on CourseShareUnavailable {
      if (mounted) {
        CustomSnackbar.error(
          context,
          title: 'Not Available',
          message: 'Course link is not available right now.',
        );
      }
    } catch (e) {
      Utils.debugLog('Course share failed: $e');
      if (mounted) {
        CustomSnackbar.error(
          context,
          title: 'Cannot Share',
          message: 'Unable to open the share sheet.',
        );
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _toggleBookmark() async {
    final added = await sl<CourseBookmarkStore>().toggle(
      widget.course.courseId,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          content: Text(
            added ? 'Added to bookmarks' : 'Removed from bookmarks',
          ),
        ),
      );
  }

  Future<void> _openPerformance() async {
    if (_performanceLocked) {
      showPerformanceLocked(context);
      return;
    }
    if (await warnIfPerformanceLocked(context)) return;
    if (!mounted) return;
    final c = widget.course;
    context.push(
      '${AppRoutes.coursePerformance}'
      '?courseId=${c.courseId}'
      '&title=${Uri.encodeComponent(c.courseTitle)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_preparing) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SizedBox(
          width: Screen.getSize(18),
          height: Screen.getSize(18),
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.primary,
          ),
        ),
      );
    }

    return PopupMenuButton<_CourseMenuAction>(
      tooltip: 'More',
      icon: Icon(
        Icons.more_vert,
        color: AppColors.textPrimary,
        size: Screen.getSize(22),
      ),
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSizes.radiusM),
      ),
      onSelected: (action) {
        switch (action) {
          case _CourseMenuAction.share:
            _share();
          case _CourseMenuAction.performance:
            _openPerformance();
          case _CourseMenuAction.bookmark:
            _toggleBookmark();
        }
      },
      itemBuilder: (_) => [
        if (_hasPerformance)
          _menuItem(
            _CourseMenuAction.performance,
            Icons.insights_outlined,
            'My performance',
            premium: _performanceLocked,
          ),
        // Bookmarks are for the learner's own courses (My Courses → bookmark icon).
        if (_hasPerformance)
          sl<CourseBookmarkStore>().isBookmarked(widget.course.courseId)
              ? _menuItem(
                  _CourseMenuAction.bookmark,
                  Icons.bookmark_rounded,
                  'Remove bookmark',
                )
              : _menuItem(
                  _CourseMenuAction.bookmark,
                  Icons.bookmark_border_rounded,
                  'Bookmark course',
                ),
        _menuItem(
          _CourseMenuAction.share,
          Icons.share_outlined,
          'Share course',
        ),
      ],
    );
  }

  PopupMenuItem<_CourseMenuAction> _menuItem(
    _CourseMenuAction value,
    IconData icon,
    String label, {
    bool premium = false,
  }) {
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.textPrimary),
          const SizedBox(width: 12),
          Text(
            label,
            style: AppTypography.bodyTextMedium.copyWith(
              color: AppColors.textPrimary,
            ),
          ),
          if (premium) ...[const SizedBox(width: 8), const LockBadge()],
        ],
      ),
    );
  }
}

class _CourseDetailBody extends StatelessWidget {
  final Course course;
  final TabController tabController;
  final String? focusNodeId;
  final bool showRecent;
  final Future<void> Function() onRefresh;

  const _CourseDetailBody({
    required this.course,
    required this.tabController,
    required this.onRefresh,
    this.focusNodeId,
    this.showRecent = false,
  });

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: AppColors.primary,
      // A pull at the top reaches NestedScrollView as overscroll on the
      // open tab's list, which sits two viewports down (outer scroll view →
      // TabBarView's PageView → the list). Horizontal tab swipes are
      // filtered out by RefreshIndicator itself.
      notificationPredicate: (n) => n.depth == 2,
      child: _buildScroll(context, rh),
    );
  }

  Widget _buildScroll(BuildContext context, ResponsiveHelper rh) {
    return NestedScrollView(
      headerSliverBuilder: (context, _) => [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: rh.isLargeScreen
                  ? rh.horizontalPadding
                  : Screen.getHorizontalSize(15),
              vertical: Screen.getVerticalSize(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CourseBanner(course: course),
                SizedBox(height: Screen.getVerticalSize(14)),
                ScrollingTitle(
                  text: course.courseTitle,
                  style: AppTypography.h5SemiBold.copyWith(
                    color: AppColors.textPrimary,
                    // Decrease the title size by 1.5x to balance the global scaling
                    fontSize: rh.isLargeScreen
                        ? (rh.cappedFontSize(20) / 1.5)
                        : null,
                  ),
                ),
                SizedBox(height: Screen.getVerticalSize(4)),
                RatingAndReviewRowWidget(
                  rating: course.totalRating.toString(),
                  reviewCount: Utils.formatReviewCount(
                    course.totalReviewsCounts,
                  ),
                ),
                SizedBox(height: Screen.getVerticalSize(12)),
                // Purchased: the pill and the access window share one
                // line — stacked, they pushed the tabs (and the content
                // the learner came for) a long way down the screen.
                // Wrap, not Row, so a narrow phone drops the expiry to a
                // second line instead of overflowing.
                // iOS shows neither — "Purchased" is exactly what App
                // Review flags (see PaymentPolicy); the else branch below
                // renders nothing there either.
                // Free content: no price, no expiry — just say it's free.
                if (course.isFreeContent)
                  const _PurchasedBadge(
                    label: 'Free',
                    icon: Icons.lock_open_rounded,
                  )
                else if (course.isPurchased && PaymentPolicy.allowsPurchases)
                  Wrap(
                    spacing: Screen.getHorizontalSize(12),
                    runSpacing: Screen.getVerticalSize(6),
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const _PurchasedBadge(),
                      _ExpiryDetailsLine(course: course, inline: true),
                    ],
                  )
                else ...[
                  _PriceRow(course: course),
                  _ExpiryDetailsLine(course: course),
                ],
                SizedBox(height: Screen.getVerticalSize(12)),
              ],
            ),
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _TabBarDelegate(
            tabBar: TabBar(
              controller: tabController,
              labelColor: AppColors.primary,
              unselectedLabelColor: AppColors.grey300,
              labelStyle: AppTypography.bodyTextSemiBold.copyWith(
                fontSize: rh.isLargeScreen ? rh.cappedFontSize(14) : null,
              ),
              unselectedLabelStyle: AppTypography.bodyTextMedium.copyWith(
                fontSize: rh.isLargeScreen
                    ? rh.cappedFontSize(13)
                    : Screen.getFontSize(13),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              indicatorColor: AppColors.primary,
              indicatorWeight: 1,
              tabs: [
                const Tab(text: "About"),
                const Tab(text: "Content"),
                if (showRecent) const Tab(text: "Recent"),
                const Tab(text: "Reviews"),
              ],
            ),
          ),
        ),
      ],
      body: TabBarView(
        controller: tabController,
        children: [
          _AboutTab(course: course),
          _CurriculumTab(course: course, focusNodeId: focusNodeId),
          if (showRecent)
            _RecentVideosTab(coursePurchasedId: course.coursePurchasedId),
          _ReviewsTab(courseId: course.courseId),
        ],
      ),
    );
  }
}

/// The banner at the top of the detail page.
///
/// Shown whole — an educator's upload is rarely the shape of this box,
/// and cropping it to fill used to cut off the edges they designed —
/// and tappable: it opens full-screen with pinch and double-tap zoom.
/// The expand button is what says so; a banner carries none of the
/// "tap me" convention an avatar does.
class _CourseBanner extends StatelessWidget {
  final Course course;

  const _CourseBanner({required this.course});

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    final hasImage = course.courseImageUrl.isNotEmpty;

    return Stack(
      children: [
        GestureDetector(
          onTap: hasImage
              ? () => showCourseCover(context, course.courseImageUrl)
              : null,
          child: CourseCoverImage(
            url: course.courseImageUrl,
            width: double.infinity,
            height: rh.isLargeScreen
                ? Screen.getVerticalSize(280)
                : Screen.getVerticalSize(210),
            borderRadius: BorderRadius.circular(AppSizes.radiusL),
            fallbackIconSize: Screen.getSize(40),
          ),
        ),
        if (hasImage)
          const Positioned(right: 12, bottom: 12, child: ImageExpandButton()),
      ],
    );
  }
}

class _PriceRow extends StatelessWidget {
  final Course course;

  const _PriceRow({required this.course});

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    // Purchased courses never reach here — the body shows the
    // "Purchased" pill in place of the price block.
    // No prices at all where the platform can't sell (iOS).
    if (!PaymentPolicy.allowsPurchases) return const SizedBox.shrink();
    // Multi-tier courses defer pricing to the "Choose Plan" sheet —
    // showing just `primaryPricing` up top would mislead the user
    // into thinking that's the only option. The CTA below renders
    // as "Choose Plan" in this case.
    if (course.pricing.length > 1) return const SizedBox.shrink();
    final finalP = course.finalPrice ?? course.originalPrice;
    if (finalP == null) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Final / payable price \u2014 what the user actually pays. Never
        // struck through. Falls back to originalPrice when the backend
        // hasn't shipped a separate discounted value, so a single full-
        // price course still renders as one bold number.
        Text(
          "\u20B9 ${Utils.formatPrice(finalP.toDouble())}",
          style: AppTypography.h5SemiBold.copyWith(
            color: AppColors.textPrimary,
            fontSize: rh.isLargeScreen ? rh.cappedFontSize(20) : null,
          ),
        ),
        // MSRP \u2014 rendered struck through only when there's an actual
        // discount (originalPrice is set AND strictly larger than the
        // final price). Without this guard the same number would print
        // twice when no discount applies.
        if (course.hasDiscount) ...[
          SizedBox(width: Screen.getHorizontalSize(10)),
          Text(
            "\u20B9 ${Utils.formatPrice(course.originalPrice!.toDouble())}",
            style: AppTypography.bodyTextLargeMedium.copyWith(
              color: AppColors.mutedTextPrimary,
              decoration: TextDecoration.lineThrough,
              decorationColor: AppColors.mutedTextPrimary,
              fontSize: rh.isLargeScreen ? rh.cappedFontSize(16) : null,
            ),
          ),
        ],
      ],
    );
  }
}

/// Informational line under the price block — shows the backend's
/// human-readable access window (e.g. "Access for 2 months",
/// "109567 days remaining"). Rendered for every state of the course
/// (purchased / not, single tier / multi tier) so the user always
/// sees the duration their purchase grants; the only thing that
/// suppresses it is the backend shipping a null / empty string.
class _ExpiryDetailsLine extends StatelessWidget {
  final Course course;

  /// Sitting beside the "Purchased" pill rather than under the price, so
  /// it drops the top gap that separates it from the price block.
  final bool inline;

  const _ExpiryDetailsLine({required this.course, this.inline = false});

  @override
  Widget build(BuildContext context) {
    final raw = course.expiryDetails?.trim();
    if (raw == null || raw.isEmpty) return const SizedBox.shrink();
    // Plan length before purchase, time left after — both read as a
    // sale on iOS, which shows neither (see PaymentPolicy).
    if (!PaymentPolicy.allowsPurchases) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: inline ? 0 : Screen.getVerticalSize(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.schedule_rounded,
            size: Screen.getSize(16),
            color: AppColors.mutedTextPrimary,
          ),
          SizedBox(width: Screen.getHorizontalSize(6)),
          Flexible(
            child: Text(
              raw,
              style: AppTypography.bodyTextMedium.copyWith(
                color: AppColors.mutedTextPrimary,
                fontSize: ResponsiveHelper.of(context).isLargeScreen
                    ? ResponsiveHelper.of(context).cappedFontSize(14)
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PurchasedBadge extends StatelessWidget {
  final String label;
  final IconData icon;

  const _PurchasedBadge({
    this.label = 'Purchased',
    this.icon = Icons.check_circle_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    // Compact pill: it shares a line with the access window, so it is
    // sized like a tag rather than a button.
    return Container(
      padding: Screen.getPadding(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.successBackground,
        borderRadius: BorderRadius.circular(AppSizes.radiusCircle),
        border: Border.all(
          color: AppColors.success.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: rh.isLargeScreen
                ? Screen.getSize(15) * rh.fontScaleFactor
                : Screen.getSize(15),
            color: AppColors.successDark,
          ),
          SizedBox(width: Screen.getHorizontalSize(5)),
          Text(
            label,
            style: AppTypography.bodyTextSemiBold.copyWith(
              color: AppColors.successDark,
              fontSize: rh.isLargeScreen ? rh.cappedFontSize(14) : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;

  const _TabBarDelegate({required this.tabBar});

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final rh = ResponsiveHelper.of(context);
    return Container(
      // Blends into the page — same colour as the scaffold instead of the
      // raised card surface. Still opaque: the header is pinned, so a
      // transparent fill would let tab content scroll visibly beneath it.
      color: Theme.of(context).scaffoldBackgroundColor,
      padding: EdgeInsets.symmetric(
        horizontal: rh.isLargeScreen
            ? rh.horizontalPadding
            : Screen.getHorizontalSize(15),
      ),
      child: tabBar,
    );
  }

  @override
  // The Recent tab comes and goes, which swaps the controller and the tab
  // count; anything else about the bar is fixed.
  bool shouldRebuild(_TabBarDelegate oldDelegate) =>
      oldDelegate.tabBar.controller != tabBar.controller ||
      oldDelegate.tabBar.tabs.length != tabBar.tabs.length;
}

class _AboutTab extends StatelessWidget {
  final Course course;

  const _AboutTab({required this.course});

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    final description = course.description ?? '';
    final horizontal = rh.isLargeScreen
        ? rh.horizontalPadding
        : Screen.getHorizontalSize(15);
    // Horizontal padding sits on the text, not the ListView, so the rails
    // below can scroll edge to edge.
    return ListView(
      padding: EdgeInsets.symmetric(vertical: Screen.getVerticalSize(20)),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontal),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "About this course",
                style: AppTypography.h6SemiBold.copyWith(
                  color: AppColors.textPrimary,
                  fontSize: rh.isLargeScreen ? rh.cappedFontSize(18) : null,
                ),
              ),
              SizedBox(height: Screen.getVerticalSize(10)),
              if (description.isEmpty)
                Text(
                  "No description available.",
                  style: AppTypography.bodyTextLargeMedium.copyWith(
                    color: AppColors.mutedTextPrimary,
                    fontSize: rh.isLargeScreen ? rh.cappedFontSize(16) : null,
                  ),
                )
              else
                MarkdownBody(
                  data: description,
                  // shrinkWrap so the description sizes itself inside the
                  // parent ListView; selectable so users can copy snippets
                  // out of the course outline.
                  shrinkWrap: true,
                  selectable: true,
                  styleSheet: _descriptionMarkdownStyle(context, rh),
                ),
            ],
          ),
        ),
        // Cross-sell rails — each hides itself when it has nothing.
        // Free Content is not a real course, so it has neither.
        if (!course.isFreeContent) ...[
          CourseBundlesRail(
            courseId: course.courseId,
            listPadding: EdgeInsets.symmetric(horizontal: horizontal),
            // A bundle bought from here may include this course.
            onCoursesUnlocked: () =>
                context.read<CourseDetailCubit>().load(course.courseId),
          ),
          CourseRelatedProductsRail(courseId: course.courseId),
        ],
        SizedBox(height: Screen.getVerticalSize(80)),
      ],
    );
  }

  /// Maps the app's typography tokens onto flutter_markdown's stylesheet so
  /// rendered headings/lists/code feel native to the design system.
  MarkdownStyleSheet _descriptionMarkdownStyle(
    BuildContext context,
    ResponsiveHelper rh,
  ) {
    final body = AppTypography.bodyTextLargeMedium.copyWith(
      height: 1.5,
      fontWeight: FontWeight.w300,
      color: AppColors.textSecondary,
      fontSize: rh.isLargeScreen ? rh.cappedFontSize(16) : null,
    );
    return MarkdownStyleSheet(
      p: body,
      a: body.copyWith(
        color: AppColors.primary,
        decoration: TextDecoration.underline,
      ),
      h1: AppTypography.h4SemiBold.copyWith(color: AppColors.textPrimary),
      h2: AppTypography.h5SemiBold.copyWith(color: AppColors.textPrimary),
      h3: AppTypography.h6SemiBold.copyWith(color: AppColors.textPrimary),
      h4: AppTypography.bodyTextLargeSemiBold.copyWith(
        color: AppColors.textPrimary,
      ),
      h5: AppTypography.bodyTextSemiBold.copyWith(color: AppColors.textPrimary),
      h6: AppTypography.bodyTextSemiBold.copyWith(color: AppColors.textPrimary),
      strong: body.copyWith(fontWeight: FontWeight.w600),
      em: body.copyWith(fontStyle: FontStyle.italic),
      listBullet: body,
      blockquote: body.copyWith(color: AppColors.mutedTextPrimary),
      blockquoteDecoration: BoxDecoration(
        color: AppColors.grey100,
        borderRadius: BorderRadius.circular(AppSizes.radiusS),
        border: Border(left: BorderSide(color: AppColors.primary, width: 3)),
      ),
      code: body.copyWith(
        fontFamily: 'monospace',
        backgroundColor: AppColors.grey100,
      ),
      codeblockDecoration: BoxDecoration(
        color: AppColors.grey100,
        borderRadius: BorderRadius.circular(AppSizes.radiusS),
      ),
    );
  }
}

class _CurriculumTab extends StatefulWidget {
  final Course course;

  /// A top-level node to scroll to and highlight (Home "Live classes"
  /// rail). Nested nodes are handled by walking into their folder
  /// instead — see `_handleFocus`.
  final String? focusNodeId;

  const _CurriculumTab({required this.course, this.focusNodeId});

  @override
  State<_CurriculumTab> createState() => _CurriculumTabState();
}

class _CurriculumTabState extends State<_CurriculumTab> {
  final GlobalKey _focusKey = GlobalKey();
  String? _scrolledTo;

  @override
  void didUpdateWidget(covariant _CurriculumTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleScroll();
  }

  @override
  void initState() {
    super.initState();
    _scheduleScroll();
  }

  void _scheduleScroll() {
    final id = widget.focusNodeId;
    if (id == null || id == _scrolledTo) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _focusKey.currentContext;
      if (ctx == null || !mounted) return;
      _scrolledTo = id;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.2,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final course = widget.course;
    final rh = ResponsiveHelper.of(context);
    final content = course.courseNodes?.content ?? const <CourseContent>[];
    if (content.isEmpty) {
      // A list, not a plain Center, so pull-to-refresh still works here —
      // this is exactly where the learner waits for new content.
      return LayoutBuilder(
        builder: (context, constraints) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: constraints.maxHeight,
              child: Center(
                child: Text(
                  "No curriculum available yet",
                  style: AppTypography.bodyTextLargeMedium.copyWith(
                    color: AppColors.mutedTextPrimary,
                    fontSize: rh.isLargeScreen ? rh.cappedFontSize(16) : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.symmetric(
        horizontal: rh.isLargeScreen
            ? rh.horizontalPadding
            : Screen.getHorizontalSize(15),
        vertical: Screen.getVerticalSize(20),
      ),
      children: [
        ...content.map((node) {
          final focused =
              widget.focusNodeId != null && node.nodeId == widget.focusNodeId;
          return ModuleCard(
            key: focused ? _focusKey : null,
            module: node,
            courseId: course.courseId,
            coursePurchasedId: course.coursePurchasedId,
            activateWatermark: course.courseNodes?.activateWatermark ?? false,
            isFreeContent: course.isFreeContent,
            highlighted: focused,
          );
        }),
        SizedBox(height: Screen.getVerticalSize(80)),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  /// A neutral icon instead of the red error one.
  final bool isEmptyState;

  const _ErrorView({
    required this.message,
    required this.onRetry,
    this.isEmptyState = false,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: Screen.getPadding(horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            isEmptyState
                ? Icon(
                    Icons.menu_book_rounded,
                    size: 64,
                    color: AppColors.mutedTextPrimary,
                  )
                : Icon(Icons.error_outline, size: 64, color: AppColors.error),
            SizedBox(height: Screen.getVerticalSize(12)),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppTypography.bodyTextLargeMedium.copyWith(
                color: AppColors.mutedTextPrimary,
              ),
            ),
            SizedBox(height: Screen.getVerticalSize(16)),
            TextButton(
              onPressed: onRetry,
              child: Text(
                "Retry",
                style: AppTypography.bodyTextSemiBold.copyWith(
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Reviews tab — loads reviews from `/api/v1/course/{courseId}/reviews`
/// via [CourseReviewsCubit].
class _ReviewsTab extends StatelessWidget {
  final int courseId;

  const _ReviewsTab({required this.courseId});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CourseReviewsCubit, CourseReviewsState>(
      builder: (context, state) {
        return state.maybeWhen(
          loading: () => const _ReviewsShimmer(),
          submitting: () => const _ReviewsShimmer(),
          loaded: (reviews) {
            if (reviews.isEmpty) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.rate_review_outlined,
                      size: 64,
                      color: AppColors.grey300,
                    ),
                    SizedBox(height: Screen.getVerticalSize(12)),
                    Text(
                      "No reviews yet",
                      style: AppTypography.bodyTextLargeMedium.copyWith(
                        color: AppColors.mutedTextPrimary,
                      ),
                    ),
                  ],
                ),
              );
            }
            return ListView.separated(
              padding: EdgeInsets.symmetric(
                horizontal: ResponsiveHelper.of(context).isLargeScreen
                    ? ResponsiveHelper.of(context).horizontalPadding
                    : Screen.getHorizontalSize(15),
                vertical: Screen.getVerticalSize(20),
              ),
              itemCount: reviews.length,
              separatorBuilder: (_, __) =>
                  SizedBox(height: Screen.getVerticalSize(12)),
              itemBuilder: (_, index) => _ReviewCard(review: reviews[index]),
            );
          },
          error: (message) => _ErrorView(
            message: message,
            onRetry: () => context.read<CourseReviewsCubit>().load(courseId),
          ),
          orElse: () => const _ReviewsShimmer(),
        );
      },
    );
  }
}

/// Sticky bottom action bar — "Write a Review" + "Enroll Now".
///
/// Lives at the [Scaffold.bottomNavigationBar] level so both buttons stay
/// visible across all three tabs (About, Curriculum, Reviews).
/// Sticky bottom action bar — content depends on (`isPurchased`, active
/// tab):
/// - **Not purchased** (any tab) → `View Demo` + `Buy Now`.
/// - **Purchased + Reviews tab**  → `Write a Review`.
/// - **Purchased + other tab**    → bar is hidden entirely.
/// Free content behaves as purchased: it is never sold, so it never shows
/// Buy / Get Free Access — only `Write a Review` on the Reviews tab.
class _CourseDetailBottomBar extends StatelessWidget {
  final Course course;
  final bool isOnReviewsTab;

  const _CourseDetailBottomBar({
    required this.course,
    required this.isOnReviewsTab,
  });

  @override
  Widget build(BuildContext context) {
    // Purchased users (and free content) only see the bar on the Reviews tab.
    if (course.hasAccess && !isOnReviewsTab) return const SizedBox.shrink();

    // iOS can't sell (see PaymentPolicy): a paid, unpurchased course has
    // no action to offer here, so the bar goes. Free courses keep their
    // "Get Free Access" — nothing is being sold.
    final isFree =
        course.isCourseFree ||
        (course.pricing.isNotEmpty &&
            course.pricing.every((t) => t.calculatedFinalPrice <= 0));
    if (!course.hasAccess && !isFree && !PaymentPolicy.allowsPurchases) {
      return const SizedBox.shrink();
    }

    final rh = ResponsiveHelper.of(context);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: rh.isLargeScreen
                ? rh.horizontalPadding
                : Screen.getHorizontalSize(16),
            vertical: Screen.getVerticalSize(12),
          ),
          child: course.hasAccess
              ? _WriteReviewButton(courseId: course.courseId)
              : ViewDemoBuyNowRow(
                  courseId: course.courseId,
                  // Hand the already-loaded tier list down so the CTA
                  // can render as "Choose Plan" up-front when the
                  // course has more than one buyable plan, instead of
                  // the user discovering that only on tap.
                  tiers: course.pricing,
                  // Free courses get "Get Free Access" instead of "Buy
                  // Now" — the tap enrols directly, no Razorpay.
                  isCourseFree: course.isCourseFree,
                  showBuyNow: true,
                  showViewDemo: false,
                  showViewDetails: false,
                  // Refetch the detail so isPurchased flips and the price
                  // block becomes the "Purchased" badge.
                  onPurchased: () =>
                      context.read<CourseDetailCubit>().load(course.courseId),
                ),
        ),
      ),
    );
  }
}

/// Single full-width "Write a Review" pill — shown on the Reviews tab for
/// purchased courses.
class _WriteReviewButton extends StatelessWidget {
  final int courseId;

  const _WriteReviewButton({required this.courseId});

  @override
  Widget build(BuildContext context) {
    return CustomOutlinedActionButton(
      isFormFilled: true,
      name: 'Write a Review',
      buttonHeight: 50,
      onTap: (_, __, ___) => WriteReviewDialog.show(context, courseId),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  final CourseReview review;

  const _ReviewCard({required this.review});

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _formatDate(String iso) {
    try {
      final d = DateTime.parse(iso);
      return "${d.day.toString().padLeft(2, '0')} ${_months[d.month - 1]}, ${d.year}";
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: Screen.getPadding(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.white,
        border: Border.all(
          width: 1.5,
          color: AppColors.mutedTextPrimary.withValues(alpha: 0.25),
        ),
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        boxShadow: [
          BoxShadow(
            blurRadius: 8,
            offset: const Offset(0, 2),
            color: Colors.black.withValues(alpha: 0.04),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ReviewAvatar(
                imageUrl: review.profileImageUrl,
                initials: review.initials,
              ),
              SizedBox(width: Screen.getHorizontalSize(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      review.learnerName ?? 'Anonymous',
                      style: AppTypography.bodyTextLargeSemiBold.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                    SizedBox(height: Screen.getVerticalSize(4)),
                    StarRating(
                      rating: review.courseRating,
                      size: Screen.getSize(16),
                    ),
                  ],
                ),
              ),
              Text(
                _formatDate(review.reviewDate),
                style: AppTypography.bodyTextMedium.copyWith(
                  color: AppColors.mutedTextPrimary,
                  fontSize: Screen.getFontSize(12),
                ),
              ),
            ],
          ),
          SizedBox(height: Screen.getVerticalSize(12)),
          Text(
            review.reviewMessage,
            style: AppTypography.bodyTextMedium.copyWith(
              color: AppColors.mutedTextPrimary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewAvatar extends StatelessWidget {
  final String? imageUrl;
  final String initials;

  const _ReviewAvatar({required this.imageUrl, required this.initials});

  @override
  Widget build(BuildContext context) {
    final size = Screen.getSize(44);
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return ClipOval(
        child: CustomNetworkImage(
          url: imageUrl,
          width: size,
          height: size,
          errorWidget: _initialsAvatar(size),
        ),
      );
    }
    return _initialsAvatar(size);
  }

  Widget _initialsAvatar(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.primaryFill,
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: AppTypography.bodyTextSemiBold.copyWith(
          color: AppColors.onPrimary,
          fontSize: Screen.getFontSize(14),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// Reviews Shimmer — placeholder list while reviews load
// ─────────────────────────────────────────────────────────────
class _ReviewsShimmer extends StatelessWidget {
  const _ReviewsShimmer();

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    return ListView.separated(
      padding: EdgeInsets.symmetric(
        horizontal: rh.isLargeScreen
            ? rh.horizontalPadding
            : Screen.getHorizontalSize(15),
        vertical: Screen.getVerticalSize(20),
      ),
      itemCount: 4,
      separatorBuilder: (_, __) => SizedBox(height: Screen.getVerticalSize(12)),
      itemBuilder: (_, __) => const _ReviewCardShimmer(),
    );
  }
}

class _ReviewCardShimmer extends StatelessWidget {
  const _ReviewCardShimmer();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: Screen.getPadding(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.white,
        border: Border.all(
          width: 1.5,
          color: AppColors.mutedTextPrimary.withValues(alpha: 0.15),
        ),
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
      ),
      child: Shimmer.fromColors(
        baseColor: AppColors.grey200.withValues(alpha: 0.6),
        highlightColor: AppColors.white,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Avatar placeholder
                Container(
                  width: Screen.getSize(44),
                  height: Screen.getSize(44),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    shape: BoxShape.circle,
                  ),
                ),
                SizedBox(width: Screen.getHorizontalSize(12)),
                // Name + stars
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ShimmerBar(
                        width: Screen.getHorizontalSize(120),
                        height: 14,
                      ),
                      SizedBox(height: Screen.getVerticalSize(8)),
                      _ShimmerBar(
                        width: Screen.getHorizontalSize(90),
                        height: 12,
                      ),
                    ],
                  ),
                ),
                // Date placeholder
                _ShimmerBar(width: Screen.getHorizontalSize(60), height: 10),
              ],
            ),
            SizedBox(height: Screen.getVerticalSize(14)),
            // Message lines
            _ShimmerBar(width: double.infinity, height: 10),
            SizedBox(height: Screen.getVerticalSize(6)),
            _ShimmerBar(width: double.infinity, height: 10),
            SizedBox(height: Screen.getVerticalSize(6)),
            _ShimmerBar(width: Screen.getHorizontalSize(180), height: 10),
          ],
        ),
      ),
    );
  }
}

class _ShimmerBar extends StatelessWidget {
  final double width;
  final double height;
  const _ShimmerBar({required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// Course Detail Shimmer — placeholder while the course payload loads
// ─────────────────────────────────────────────────────────────

/// Mirrors the layout of [_CourseDetailBody]: hero image, title, rating,
/// price, tab strip, then a few module-card placeholders. Wrapped in a
/// single [Shimmer.fromColors] so the highlight sweeps across the whole
/// page in one pass instead of every block animating independently.
class _CourseDetailShimmer extends StatelessWidget {
  const _CourseDetailShimmer();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: AppColors.grey200.withValues(alpha: 0.6),
      highlightColor: AppColors.white,
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: Screen.getPadding(horizontal: 15, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hero image
            Container(
              width: Screen.width,
              height: Screen.getVerticalSize(210),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppSizes.radiusL),
              ),
            ),
            SizedBox(height: Screen.getVerticalSize(20)),

            // Title
            _ShimmerBar(width: Screen.getHorizontalSize(220), height: 22),
            SizedBox(height: Screen.getVerticalSize(10)),

            // Rating row
            _ShimmerBar(width: Screen.getHorizontalSize(140), height: 14),
            SizedBox(height: Screen.getVerticalSize(20)),

            // Price row (final + original strikethrough placeholders)
            Row(
              children: [
                _ShimmerBar(width: Screen.getHorizontalSize(90), height: 22),
                SizedBox(width: Screen.getHorizontalSize(10)),
                _ShimmerBar(width: Screen.getHorizontalSize(60), height: 16),
              ],
            ),
            SizedBox(height: Screen.getVerticalSize(24)),

            // Tab strip placeholder (3 tabs)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(
                3,
                (_) => _ShimmerBar(
                  width: Screen.getHorizontalSize(80),
                  height: 14,
                ),
              ),
            ),
            SizedBox(height: Screen.getVerticalSize(28)),

            // A few module-card placeholders below the tab strip
            ...List.generate(
              3,
              (_) => Padding(
                padding: EdgeInsets.only(bottom: Screen.getVerticalSize(10)),
                child: const _ModuleCardShimmer(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Single module-row placeholder used inside [_CourseDetailShimmer].
class _ModuleCardShimmer extends StatelessWidget {
  const _ModuleCardShimmer();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 85,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        border: Border.all(
          width: 1.5,
          color: AppColors.mutedTextPrimary.withValues(alpha: 0.15),
        ),
      ),
      child: Row(
        children: [
          // Leading icon block
          Container(
            width: Screen.getVerticalSize(40),
            height: Screen.getVerticalSize(40),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          SizedBox(width: Screen.getHorizontalSize(12)),
          // Title + subtitle
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ShimmerBar(width: Screen.getHorizontalSize(160), height: 14),
                SizedBox(height: Screen.getVerticalSize(6)),
                _ShimmerBar(width: Screen.getHorizontalSize(80), height: 12),
              ],
            ),
          ),
          // Trailing chevron
          Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: AppColors.white,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────────────────────────────────────────────
// Recent tab — this course's videos the learner started and hasn't
// finished, newest first. Tap resumes where they stopped; a video
// leaves once watched to the end, and the tab itself goes with the
// last one.
// ───────────────────────────────────────────────────────────────────
class _RecentVideosTab extends StatelessWidget {
  final int coursePurchasedId;

  const _RecentVideosTab({required this.coursePurchasedId});

  @override
  Widget build(BuildContext context) {
    final rh = ResponsiveHelper.of(context);
    return ValueListenableBuilder<List<RecentVideo>>(
      valueListenable: sl<RecentVideosStore>().videos,
      builder: (context, all, _) {
        final list = [
          for (final v in all)
            if (v.coursePurchasedId == coursePurchasedId) v,
        ];
        if (list.isEmpty) return const SizedBox.shrink();
        return ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(
            horizontal: rh.isLargeScreen
                ? rh.horizontalPadding
                : Screen.getHorizontalSize(15),
            vertical: Screen.getVerticalSize(14),
          ),
          itemCount: list.length + 1,
          separatorBuilder: (_, __) =>
              SizedBox(height: Screen.getVerticalSize(10)),
          itemBuilder: (context, i) {
            if (i == 0) {
              return Text(
                'Pick up where you left off',
                style: AppTypography.bodyTextMedium.copyWith(
                  color: AppColors.mutedTextPrimary,
                  fontSize: Screen.getFontSize(12),
                ),
              );
            }
            return _RecentVideoTile(video: list[i - 1]);
          },
        );
      },
    );
  }
}

class _RecentVideoTile extends StatelessWidget {
  final RecentVideo video;

  const _RecentVideoTile({required this.video});

  static String _clock(int seconds) {
    final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  static String _ago(int epochMs) {
    final diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(epochMs),
    );
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1) return '${diff.inHours} h ago';
    if (diff.inDays == 1) return 'Yesterday';
    return '${diff.inDays} days ago';
  }

  void _open(BuildContext context) {
    final room = video.liveRoomId;
    context.push(
      '${AppRoutes.videoPlayer}'
      '?title=${Uri.encodeComponent(video.title)}'
      '&url=${Uri.encodeComponent(video.url)}'
      '&coursePurchasedId=${video.coursePurchasedId}'
      '&nodeId=${Uri.encodeComponent(video.nodeId)}'
      '&activateWatermark=${video.activateWatermark}'
      '${room != null && room.isNotEmpty ? '&liveRoomId=${Uri.encodeComponent(room)}' : ''}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = video.progress;
    final d = video.durationSec;
    final left = d != null ? d - video.positionSec : null;
    final detail = [
      if (d != null)
        '${_clock(video.positionSec)} / ${_clock(d)}'
      else
        'At ${_clock(video.positionSec)}',
      _ago(video.at),
    ].join('  ·  ');

    return Dismissible(
      key: ValueKey('recent-${video.key}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => sl<RecentVideosStore>().remove(video.key),
      background: Container(
        alignment: Alignment.centerRight,
        padding: EdgeInsets.symmetric(horizontal: Screen.getHorizontalSize(18)),
        decoration: BoxDecoration(
          color: AppColors.error.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppSizes.radiusL),
        ),
        child: Icon(Icons.delete_outline_rounded, color: AppColors.error),
      ),
      child: Material(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppSizes.radiusL),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSizes.radiusL),
          onTap: () => _open(context),
          child: Container(
            padding: EdgeInsets.all(Screen.getSize(12)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppSizes.radiusL),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.12),
              ),
            ),
            child: Row(
              children: [
                // Play button ringed by how much is watched.
                SizedBox(
                  width: Screen.getSize(48),
                  height: Screen.getSize(48),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: progress ?? 0,
                          strokeWidth: 3,
                          backgroundColor: AppColors.primary.withValues(
                            alpha: 0.12,
                          ),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            AppColors.primary,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.play_arrow_rounded,
                        color: AppColors.primary,
                        size: Screen.getSize(26),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: Screen.getHorizontalSize(12)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyTextSemiBold.copyWith(
                          color: AppColors.textPrimary,
                          fontSize: Screen.getFontSize(14),
                          height: 1.25,
                        ),
                      ),
                      SizedBox(height: Screen.getVerticalSize(4)),
                      Text(
                        detail,
                        style: AppTypography.bodyTextMedium.copyWith(
                          color: AppColors.mutedTextPrimary,
                          fontSize: Screen.getFontSize(12),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: Screen.getHorizontalSize(8)),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Resume',
                      style: AppTypography.bodyTextSemiBold.copyWith(
                        color: AppColors.primary,
                        fontSize: Screen.getFontSize(13),
                      ),
                    ),
                    if (left != null && left > 0)
                      Text(
                        '${_clock(left)} left',
                        style: AppTypography.bodyTextMedium.copyWith(
                          color: AppColors.mutedTextPrimary,
                          fontSize: Screen.getFontSize(11),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
