import 'dart:io';

import 'package:pixez/component/gallery.dart';
import 'package:pixez/i18n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/Init/init_page.dart';
import 'package:pixez/page/about/languages.dart';
import 'package:pixez/page/network/network_page.dart';
import 'package:pixez/store/user_setting.dart';

class GuidePage extends ConsumerStatefulWidget {
  @override
  _GuidePageState createState() => _GuidePageState();
}

class _GuidePageState extends ConsumerState<GuidePage> {
  int index = 0;
  bool busy = false;

  Future<void> _next() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (index == 0) {
        final languageNum = ref.read(userSettingProvider).languageNum;
        await Prefer.setInt('language_num', languageNum);
        ApiClient.Accept_Language = Languages[languageNum].language;
        apiClient.httpClient.options.headers[HttpHeaders.acceptLanguageHeader] =
            ApiClient.Accept_Language;
        if (mounted) setState(() => index = 1);
      } else {
        await Prefer.setBool('guide_enable', false);
        if (mounted) Leader.pushUntilHome(context);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = index == 0 ? InitPage() : const NetworkPage();
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: Gallery.motion(context, Gallery.turn),
                switchInCurve: Gallery.curve,
                switchOutCurve: Gallery.curve,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final child in previous)
                      GalleryGate(active: false, child: child),
                    if (current != null) current,
                  ],
                ),
                child: current,
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Gallery.gutter,
                vertical: Gallery.gap,
              ),
              child: Row(
                children: [
                  if (index == 1)
                    BackButton(
                      onPressed: () {
                        if (!busy) setState(() => index = 0);
                      },
                    ),
                  Text(
                    '${index + 1} / 2',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Spacer(),
                  Flexible(
                    child: FilledButton(
                      onPressed: busy ? null : _next,
                      child: Text(
                        index == 0
                            ? I18n.of(context).next
                            : I18n.of(context).complete,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
