import 'dart:convert';

import 'package:fluent_ui/fluent_ui.dart' as f;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/fluent/component/pixiv_image.dart' as images;
import 'package:pixez/fluent/page/comment/comment_page.dart' as desktop;
import 'package:pixez/page/comment/comment_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';

import 'support/personal_18_fixtures.dart';
import 'support/personal_18_rendering.dart';

const _name = "Mío {A}'s";

void main() {
  setUpAll(P18Fixtures.initialize);
  const locale = Locale('es');
  const named = 'Responder a $_name';
  for (final fluent in [false, true]) {
    final ui = fluent ? 'Fluent' : 'Material';
    p18TestWidgets(
      '$ui Spanish comment reply semantics, reset and fixed novel thread',
      (tester, fixtures, render) async {
        images.pixivCacheManager = fixtures.images;
        addTearDown(() => images.pixivCacheManager = null);
        const illust = '/v3/illust/comments?illust_id=721';
        const novel = '/v2/novel/comment/replies?comment_id=901';
        fixtures.network.routes.add((r) {
          if (r.method != 'GET' || r.data != null) return null;
          final route = '${r.uri.path}?${r.uri.query}';
          if (![illust, novel].contains(route)) return null;
          return {
            'total_comments': 1,
            'next_url': null,
            'comments': [
              {
                'id': 901,
                'user': {
                  'id': 701,
                  'account': 'synthetic',
                  'name': _name,
                  'profile_image_urls': {'medium': '$p18ImageHost/avatar.png'},
                },
                'date': '2026-01-01T00:00:00+00:00',
                'has_replies': false,
                'comment': 'Synthetic comment',
              },
            ],
          };
        });
        final delegates = [
          AppLocalizations.delegate,
          if (fluent) f.FluentLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ];
        Future<void> open(bool thread) async {
          final type = thread
              ? CommentArtWorkType.NOVEL
              : CommentArtWorkType.ILLUST;
          final page = fluent
              ? desktop.CommentPage(
                  id: 721,
                  isReplay: thread,
                  pId: thread ? 901 : null,
                  name: thread ? _name : null,
                  type: type,
                )
              : CommentPage(
                  id: 721,
                  isReplay: thread,
                  pId: thread ? 901 : null,
                  name: thread ? _name : null,
                  type: type,
                );
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(thread),
              child: fluent
                  ? f.FluentApp(
                      locale: locale,
                      supportedLocales: AppLocalizations.supportedLocales,
                      localizationsDelegates: delegates,
                      home: page,
                    )
                  : MaterialApp(
                      locale: locale,
                      supportedLocales: AppLocalizations.supportedLocales,
                      localizationsDelegates: delegates,
                      home: page,
                    ),
            ),
          );
          await render.waitFor(find.text(_name));
          await render.frames(count: 6);
          render.expectNoOverflowOrException();
        }

        // p18TestWidgets owns the semantics handle and the offline fixture.
        final results = <String>[];
        String direct() =>
            AppLocalizations.of(tester.element(find.byType(EditableText)))!
                .reply;
        void check(bool targeted) {
          final label = fluent
              ? tester
                    .widget<f.InfoLabel>(find.byType(f.InfoLabel))
                    .label
                    .toPlainText()
              : tester
                    .widget<TextField>(find.byType(TextField))
                    .decoration!
                    .labelText!;
          results.add(label);
          expect(label, targeted ? named : direct());
          // The field and label can share a semantics node with other text.
          final spanish = find.semantics.byLabel(RegExp(RegExp.escape(named)));
          expect(spanish, targeted ? findsAtLeast(1) : findsNothing);
          expect(
            find.semantics.byLabel(RegExp(RegExp.escape('Reply to $_name'))),
            findsNothing,
          );
          final container = find.byType(fluent ? f.InfoLabel : TextField);
          expect(
            find.descendant(of: container, matching: find.text(label)),
            findsWidgets,
          );
          render.expectNoOverflowOrException();
        }

        final reset = find.byIcon(
          fluent ? f.FluentIcons.book_answers : Icons.book,
        );
        await open(false);
        check(false);
        final field = tester
            .widget<EditableText>(find.byType(EditableText))
            .controller;
        field.text = 'unsent draft';
        await render.frames(count: 5);
        final select = find.descendant(
          of: find.byType(fluent ? f.IconButton : InkWell),
          matching: find.text(fluent ? 'Reply' : direct()),
        );
        await tester.tap(select.hitTestable());
        await render.frames(count: 6);
        check(true);
        await tester.tap(reset.hitTestable());
        await render.frames(count: 6);
        check(false);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          'unsent draft',
        );
        await open(true);
        check(true);
        await tester.tap(reset.hitTestable());
        await render.frames(count: 6);
        check(true);
        expect(fixtures.network.calls, [
          'GET https://p18-api.invalid$illust',
          'GET https://p18-api.invalid$novel',
        ]);
        print(
          'ES_REPLY_SEMANTICS $ui ${jsonEncode(results)} GET=2 POST=0 draft=kept',
        );
      },
    );
  }
}
