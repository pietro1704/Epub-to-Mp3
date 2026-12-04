import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../conversion/desktop_embedded_converter.dart';

/// Dart face of the shared continuous-scroll model in `converter-core` (`reader::continuous`,
/// reached through `converter_reader_scroll_plan_json_v1` on desktop and `nativeReaderScrollPlan` on
/// Android). The model decides which chapters stay mounted and which chapter/offset a scroll offset
/// belongs to; this class only moves JSON. Lengths are logical pixels.

class ScrollPosition {
  const ScrollPosition({required this.chapter, required this.offset});
  final int chapter;
  final double offset;

  Map<String, Object> toJson() => {'chapter': chapter, 'offset': offset};

  static ScrollPosition fromJson(Map<dynamic, dynamic> json) => ScrollPosition(
    chapter: (json['chapter'] as num).toInt(),
    offset: (json['offset'] as num).toDouble(),
  );

  @override
  bool operator ==(Object other) =>
      other is ScrollPosition &&
      other.chapter == chapter &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(chapter, offset);
}

class ScrollWindow {
  const ScrollWindow({required this.first, required this.last});
  final int first;
  final int last;

  bool contains(int chapter) => chapter >= first && chapter <= last;
  Iterable<int> get chapters => [for (var i = first; i <= last; i++) i];

  Map<String, Object> toJson() => {'first': first, 'last': last};

  static ScrollWindow fromJson(Map<dynamic, dynamic> json) => ScrollWindow(
    first: (json['first'] as num).toInt(),
    last: (json['last'] as num).toInt(),
  );

  @override
  bool operator ==(Object other) =>
      other is ScrollWindow && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);
}

/// What narration follow should do. The user's deliberate scroll always holds.
sealed class FollowAction {
  const FollowAction();
}

class FollowHold extends FollowAction {
  const FollowHold();
}

class FollowScrollTo extends FollowAction {
  const FollowScrollTo({
    required this.window,
    required this.windowOffset,
    required this.position,
  });
  final ScrollWindow window;
  final double windowOffset;
  final ScrollPosition position;
}

typedef ReaderScrollPlanCall = Future<String?> Function(String request);

Future<String?> _androidPlan(String request) =>
    const MethodChannel(
      'epub_to_mp3/embedded_converter',
    ).invokeMethod<String>('readerScrollPlan', {'request': request});

class ReaderScrollPlanner {
  ReaderScrollPlanner([ReaderScrollPlanCall? call])
    : _call = call ?? _platformCall;

  /// Where no Rust binding exists (iOS Flutter), reader scrolling stays per chapter.
  static final instance = ReaderScrollPlanner(
    Platform.isIOS
        ? (_) async => null
        : Platform.isAndroid
        ? _androidPlan
        : desktopReaderScrollPlanJson,
  );

  static Future<String?> _platformCall(String request) => instance._call(request);

  final ReaderScrollPlanCall _call;
  bool _available = true;

  /// False once the library answered nothing: callers then keep per-chapter scrolling.
  bool get isAvailable => _available;

  Future<ScrollWindow?> planWindow({
    required int chapterCount,
    required ScrollPosition position,
    required List<double?> heights,
    required double estimate,
    required double viewport,
  }) async {
    final reply = await _send({
      'op': 'plan_window',
      'chapterCount': chapterCount,
      'position': position.toJson(),
      'heights': heights,
      'estimate': estimate,
      'viewport': viewport,
    });
    final window = reply?['window'];
    return window is Map ? ScrollWindow.fromJson(window) : null;
  }

  /// The chapter and chapter-relative offset at [windowOffset] below the top of [window].
  Future<ScrollPosition?> resolve({
    required ScrollWindow window,
    required List<double?> heights,
    required double estimate,
    required double windowOffset,
  }) async {
    final reply = await _send({
      'op': 'resolve',
      'window': window.toJson(),
      'heights': heights,
      'estimate': estimate,
      'windowOffset': windowOffset,
    });
    final position = reply?['position'];
    return position is Map ? ScrollPosition.fromJson(position) : null;
  }

  /// Distance from the top of [window] to [position]; null when its chapter is not mounted.
  Future<double?> windowOffset({
    required ScrollWindow window,
    required List<double?> heights,
    required double estimate,
    required ScrollPosition position,
  }) async {
    final reply = await _send({
      'op': 'window_offset',
      'window': window.toJson(),
      'heights': heights,
      'estimate': estimate,
      'position': position.toJson(),
    });
    return (reply?['windowOffset'] as num?)?.toDouble();
  }

  Future<FollowAction> follow({
    required int chapterCount,
    required ScrollWindow window,
    required List<double?> heights,
    required double estimate,
    required double viewport,
    required double windowOffset,
    required ScrollPosition playing,
    required bool userScrolledRecently,
  }) async {
    final reply = await _send({
      'op': 'follow',
      'chapterCount': chapterCount,
      'window': window.toJson(),
      'heights': heights,
      'estimate': estimate,
      'viewport': viewport,
      'windowOffset': windowOffset,
      'playing': playing.toJson(),
      'userScrolledRecently': userScrolledRecently,
    });
    if (reply == null || reply['action'] != 'scroll_to') {
      return const FollowHold();
    }
    final window = reply['window'];
    final position = reply['position'];
    final offset = reply['windowOffset'];
    if (window is! Map || position is! Map || offset is! num) {
      return const FollowHold();
    }
    return FollowScrollTo(
      window: ScrollWindow.fromJson(window),
      windowOffset: offset.toDouble(),
      position: ScrollPosition.fromJson(position),
    );
  }

  Future<Map<dynamic, dynamic>?> _send(Map<String, Object?> request) async {
    String? raw;
    try {
      raw = await _call(jsonEncode(request));
    } catch (_) {
      raw = null;
    }
    if (raw == null) {
      _available = false;
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
