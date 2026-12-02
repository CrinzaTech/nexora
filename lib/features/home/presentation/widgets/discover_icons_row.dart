import 'package:cached_network_image/cached_network_image.dart';
import 'package:nexora/core/router/app_routes.dart';
import 'package:nexora/core/theme/app_colors.dart';
import 'package:nexora/core/utils/utils.dart';
import 'dart:math' as math;

import 'package:nexora/features/home/data/models/home_model.dart';

import 'package:nexora/features/home_live/presentation/bloc/home_live_cubit.dart';
import 'package:nexora/features/news/presentation/bloc/news_home_cubit.dart';
import 'package:nexora/features/store/presentation/bloc/store_cart_cubit.dart';
import 'package:nexora/features/webinar/presentation/bloc/webinars_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

/// Row of four quick-access icons shown right under the home banner.
class DiscoverIconsRow extends StatelessWidget {
  /// Top padding when the row scrolls with the page.
  static const double topPadding = 20;

  /// Tighter top padding used while the row is pinned under the AppBar.
  static const double pinnedTopPadding = 8;

  final double top;

  /// Bottom padding; defaults to the page-row value.
  final double? bottom;

  /// Fixed icon size. Null (the default) lets four icons share the row's
  /// width; set, they are this size and spread evenly, like the navbar's.
  final double? iconSize;

  /// Org artwork from the dashboard API. A null slot (or one that fails to
  /// load) shows the bundled asset, so the row never goes blank.
  final DiscoverIcons icons;

  const DiscoverIconsRow({
    super.key,
    this.icons = const DiscoverIcons(),
    this.top = topPadding,
    this.bottom,
    this.iconSize,
  });

  static const double _side = 12;
  static const double _bottom = 10;
  static const double _itemGap = 4;
  static const double _shadowInset = 5;

  /// Height of the row for a screen [width]: four square icons, each
  /// inset by [_itemGap] on both sides, plus the row's own padding.
  static double extentFor(double width) {
    final cell = (width - _side * 2) / 4;
    return topPadding + (cell - _itemGap * 2) + _bottom;
  }

  /// The red ripple behind the Live Events icon: on while there is any live
  /// class or webinar on the way (scheduled or running), quicker and
  /// stronger while one is on air right now. Null when there is nothing.
  Widget? _liveRipple(BuildContext context) {
    final (classes, classesLive) = context
        .watch<HomeLiveCubit>()
        .state
        .maybeWhen(
          loaded: (sessions, liveCount, _, __, ___, ____) =>
              (sessions.length, liveCount),
          orElse: () => (0, 0),
        );
    final (webinars, webinarsLive) = context
        .watch<WebinarsCubit>()
        .state
        .maybeWhen(
          loaded: (items, liveCount, _, __, ___, ____) =>
              (items.length, liveCount),
          orElse: () => (0, 0),
        );
    if (classes + webinars == 0) return null;
    return _RedRipple(live: classesLive + webinarsLive > 0);
  }

  /// The org's uploaded image when there is one, else the bundled asset.
  /// The asset doubles as placeholder and error fallback, so a slow network,
  /// an expired link or a bad file all look like today's row.
  Widget _artwork(_DiscoverItem item) {
    final fallback = Image.asset(
      item.asset,
      semanticLabel: item.label,
      fit: BoxFit.contain,
    );
    final url = item.imageUrl;
    if (url == null) return fallback;
    return Semantics(
      label: item.label,
      image: true,
      child: CachedNetworkImage(
        imageUrl: url,
        // Pre-signed URLs change on every fetch; key on the object path so
        // the cached file is reused until admin uploads a new image.
        cacheKey: Utils.imageCacheKey(url),
        fit: BoxFit.contain,
        fadeInDuration: const Duration(milliseconds: 150),
        placeholder: (_, __) => fallback,
        errorWidget: (_, __, ___) => fallback,
      ),
    );
  }

  Widget _tile(BuildContext context, _DiscoverItem item) {
    // A soft drop shadow under the round artwork, drawn as a circle a hair
    // inside the image so it hugs the disc rather than its square canvas.
    final ripple = item.pulse ? _liveRipple(context) : null;
    final image = Stack(
      fit: StackFit.expand,
      // The ripple spreads past the icon's own box.
      clipBehavior: Clip.none,
      children: [
        // Behind the artwork, so the rings spread out from under it.
        if (ripple != null) Positioned.fill(child: ripple),
        Padding(
          padding: const EdgeInsets.all(_shadowInset),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.black.withValues(
                    alpha: AppColors.isDark ? 0.55 : 0.28,
                  ),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
          ),
        ),
        _artwork(item),
        if (item.badge > 0)
          Positioned(
            top: _shadowInset - 2,
            right: _shadowInset - 2,
            child: _CountBadge(count: item.badge),
          ),
      ],
    );
    final tappable = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      // Square, sized by the width it is given: the row has no height
      // bound of its own, and an expanding Stack needs one.
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: iconSize == null ? _itemGap : 0,
        ),
        child: AspectRatio(aspectRatio: 1, child: image),
      ),
    );
    if (iconSize == null) {
      // Each icon keeps a four-across cell however many there are, so
      // removing one doesn't blow the rest up; the row is centred.
      final cell = (MediaQuery.of(context).size.width - _side * 2) / 4;
      return SizedBox(width: cell, child: tappable);
    }
    // Flexible + a max size: on a narrow screen the icons shrink a little
    // rather than overflow the row.
    return Flexible(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: iconSize!, maxHeight: iconSize!),
        child: tappable,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final storeAvailable = context.select<StoreCartCubit, bool>(
      (c) => c.state.storeAvailable,
    );
    final newsUnread = context.select<NewsHomeCubit, int>(
      (c) => c.state.unreadCount,
    );
    final items = <_DiscoverItem>[
      _DiscoverItem(
        asset: 'assets/icons/discover/live.png',
        imageUrl: icons.live,
        label: 'Live Events',
        pulse: true,
        onTap: () => context.push(AppRoutes.liveEvents),
      ),
      _DiscoverItem(
        asset: 'assets/icons/discover/free.png',
        imageUrl: icons.free,
        label: 'Free Content',
        onTap: () => context.push(AppRoutes.freeContent),
      ),
      // Hidden once the Store API says this org has it switched off.
      if (storeAvailable)
        _DiscoverItem(
          asset: 'assets/icons/discover/store.png',
        imageUrl: icons.store,
          label: 'Store & More',
          onTap: () => context.push(AppRoutes.store),
        ),
      _DiscoverItem(
        asset: 'assets/icons/discover/news.png',
        imageUrl: icons.news,
        label: 'News',
        badge: newsUnread,
        onTap: () => context.push(AppRoutes.news),
      ),
    ];

    return Padding(
      padding: EdgeInsets.only(
        left: iconSize == null ? _side : 6,
        right: iconSize == null ? _side : 6,
        top: top,
        bottom: bottom ?? _bottom,
      ),
      child: Row(
        mainAxisAlignment: iconSize == null
            ? MainAxisAlignment.center
            : MainAxisAlignment.spaceBetween,
        children: [for (final item in items) _tile(context, item)],
      ),
    );
  }
}

class _DiscoverItem {
  final String asset;

  /// Org-uploaded replacement for [asset]; null keeps the asset.
  final String? imageUrl;
  final String label;
  final VoidCallback onTap;

  /// Shows the live ripple behind the icon when something is on the way.
  final bool pulse;

  /// Unread count in a red pill on the icon's corner; hidden at 0.
  final int badge;

  const _DiscoverItem({
    required this.asset,
    this.imageUrl,
    required this.label,
    required this.onTap,
    this.pulse = false,
    this.badge = 0,
  });
}

/// Red unread pill: the count, `9+` above 9. Ringed in the page colour so
/// it stays legible where it overlaps the artwork.
class _CountBadge extends StatelessWidget {
  final int count;

  const _CountBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.error,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.white, width: 1.5),
        ),
        child: Text(
          count > 9 ? '9+' : '$count',
          style: const TextStyle(
            color: AppColors.alwaysWhite,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
      ),
    );
  }
}

/// Two red rings that swell out from behind the icon and fade, one half a
/// cycle behind the other — a pulse that says "something is happening in
/// here". [live] (on air now) makes it faster and stronger than the calm
/// pulse for something merely scheduled.
class _RedRipple extends StatefulWidget {
  final bool live;

  const _RedRipple({required this.live});

  @override
  State<_RedRipple> createState() => _RedRippleState();
}

class _RedRippleState extends State<_RedRipple>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  Duration get _period => Duration(milliseconds: widget.live ? 1400 : 2400);

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: _period)..repeat();
  }

  @override
  void didUpdateWidget(_RedRipple old) {
    super.didUpdateWidget(old);
    if (old.live != widget.live) {
      _ctrl.duration = _period;
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _RipplePainter(
            progress: _ctrl,
            // A deeper red than the plain error colour, so the rings hold
            // up against the white icon and page.
            color: const Color(0xFFD50000),
            strength: widget.live ? 1.0 : 0.85,
          ),
        ),
      ),
    );
  }
}

class _RipplePainter extends CustomPainter {
  final Animation<double> progress;
  final Color color;
  final double strength;

  _RipplePainter({
    required this.progress,
    required this.color,
    required this.strength,
  }) : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final base = size.shortestSide / 2;
    for (var ring = 0; ring < 2; ring++) {
      final t = (progress.value + ring * 0.5) % 1.0;
      final eased = Curves.easeOut.transform(t);
      final radius = base * (0.78 + 0.5 * eased);
      final fade = math.pow(1 - t, 1.0).toDouble() * strength;
      canvas.drawCircle(
        centre,
        radius,
        Paint()..color = color.withValues(alpha: 0.5 * fade),
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = color.withValues(alpha: fade),
      );
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) =>
      old.color != color || old.strength != strength;
}
