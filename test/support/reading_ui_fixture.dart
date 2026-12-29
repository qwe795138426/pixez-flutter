import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/models/illust.dart';

import 'personal_18_fixtures.dart';

/// Artwork pages with distinguishable dimensions and bytes (no live URLs).
Illusts p18Manga({String? firstLarge}) {
  final work = p18Work(0);
  final pages = [
    for (var i = 0; i < 3; i++)
      <String, dynamic>{
        'image_urls': <String, dynamic>{
          ...p18Work(i)['image_urls'],
          if (i == 0 && firstLarge != null) 'large': firstLarge,
          'original': p18Work(i)['image_urls']['large'],
        },
      },
  ];
  return Illusts.fromJson({
    ...work,
    'type': 'manga',
    'page_count': pages.length,
    'image_urls': pages.first['image_urls'],
    'meta_pages': pages,
    'meta_single_page': <String, dynamic>{},
  });
}

/// Actual predictive-back binding messages (not a cancelled maybePop).
Future<void> p18BackGesture(
  WidgetTester tester,
  String method, [
  double? progress,
]) async {
  final message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(
      method,
      progress == null
          ? null
          : {
              'touchOffset': [8.0 + 80 * progress, 240.0],
              'progress': progress,
              'swipeEdge': 0,
            },
    ),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    message,
    (_) {},
  );
  await tester.pump();
}
