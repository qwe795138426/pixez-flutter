import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart' as material_images;
import 'package:pixez/fluent/component/pixiv_image.dart' as fluent_images;
import 'package:pixez/fluent/page/picture/ugoira_loader.dart' as desktop;
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/ugoira_loader.dart';
import 'package:pixez/page/picture/ugoira_store.dart';

import 'support/personal_18_fixtures.dart' show P18Images, p18Work;

class _Progress extends UgoiraStore {
  _Progress(this.total);
  final int total;
  @override
  UgoiraState build(int id) =>
      UgoiraState(status: UgoiraStatus.progress, count: 50, total: total);
}

void main() {
  for (final desktopUI in [false, true]) {
    for (final total in [100, -1]) {
      testWidgets(
        'ugoira ${desktopUI ? "Fluent" : "Material"} progress total=$total',
        (tester) async {
          final cache = P18Images();
          material_images.pixivCacheManager = cache;
          fluent_images.pixivCacheManager = cache;
          addTearDown(() {
            material_images.pixivCacheManager = null;
            fluent_images.pixivCacheManager = null;
            imageCache.clear();
            imageCache.clearLiveImages();
          });
          final art = Illusts.fromJson(p18Work(0));
          final loader = SizedBox(
            width: 120,
            height: 300,
            child: desktopUI
                ? desktop.UgoiraLoader(id: art.id, illusts: art)
                : UgoiraLoader(id: art.id, illusts: art),
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                ugoiraStoreProvider(art.id)
                    .overrideWith(() => _Progress(total)),
              ],
              child: desktopUI
                  ? fluent.FluentApp(home: Center(child: loader))
                  : MaterialApp(
                      home: Scaffold(body: Center(child: loader)),
                    ),
            ),
          );
          if (desktopUI) {
            expect(
              tester
                  .widget<fluent.ProgressBar>(find.byType(fluent.ProgressBar))
                  .value,
              total > 0 ? 50.0 : null,
            );
          } else {
            expect(
              tester
                  .widget<LinearProgressIndicator>(
                    find.byType(LinearProgressIndicator),
                  )
                  .value,
              total > 0 ? 0.5 : null,
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
          expect(cache.unmatched, isEmpty);
        },
      );
    }
  }
}
