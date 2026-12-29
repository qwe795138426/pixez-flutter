/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/page/novel/component/novel_bookmark_button.dart';
import 'package:pixez/page/novel/component/novel_lighting_store.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/store/mute_store.dart';

class NovelLightingList extends ConsumerStatefulWidget {
  final FutureGet futureGet;
  final bool? isNested;

  const NovelLightingList({Key? key, required this.futureGet, this.isNested})
    : super(key: key);

  @override
  _NovelLightingListState createState() => _NovelLightingListState();
}

class _NovelLightingListState extends ConsumerState<NovelLightingList> {
  late EasyRefreshController _easyRefreshController;
  late final String _tag = '${identityHashCode(this)}';
  late bool _isNested;

  @override
  void initState() {
    _isNested = widget.isNested ?? false;
    _easyRefreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    super.initState();
    Future.microtask(() {
      ref
          .read(novelLightingStoreProvider(_tag).notifier)
          .bind(widget.futureGet, controller: _easyRefreshController);
    });
  }

  @override
  void didUpdateWidget(NovelLightingList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.futureGet != widget.futureGet) {
      ref
          .read(novelLightingStoreProvider(_tag).notifier)
          .bind(widget.futureGet, controller: _easyRefreshController);
    }
  }

  @override
  void dispose() {
    _easyRefreshController.dispose();
    super.dispose();
  }

  Widget _buildBody(BuildContext context, NovelLightingState state) {
    ref.watch(muteStoreProvider);
    if (state.errorMessage != null) {
      return Container(
        child: Column(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Text(
                ':(',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            TextButton(
              onPressed: () {
                ref.read(novelLightingStoreProvider(_tag).notifier).fetch();
              },
              child: Text(I18n.of(context).retry),
            ),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text('${state.errorMessage}'),
            ),
          ],
        ),
      );
    }
    return _buildListBody(context, state);
  }

  ListView _buildListBody(BuildContext context, NovelLightingState state) {
    final novels = state.novels
        .where((element) => !element.hateByUser())
        .toList();
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: novels.length,
      separatorBuilder: (_, _) => const Divider(indent: Gallery.gutter),
      itemBuilder: (_, index) => _NovelListEntry(
        key: ValueKey(novels[index].id),
        novel: novels[index],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(novelLightingStoreProvider(_tag));
    return EasyRefresh(
      onLoad: () => ref.read(novelLightingStoreProvider(_tag).notifier).next(),
      onRefresh: () =>
          ref.read(novelLightingStoreProvider(_tag).notifier).fetch(),
      refreshOnStart: _isNested ? false : true,
      controller: _easyRefreshController,
      header: PixezDefault.header(context),
      footer: PixezDefault.footer(context),
      child: _buildBody(context, state),
    );
  }
}

/// The cover and bookmark have stable targets; all variable-width content
/// reflows in the middle column. In particular the author's link never has to
/// compete with the character count on a single line at large text sizes.
class _NovelListEntry extends StatelessWidget {
  const _NovelListEntry({super.key, required this.novel});
  final Novel novel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    return InkWell(
      onTap: () => navigator.push(
        MaterialPageRoute(
          builder: (_) => NovelViewerPage(id: novel.id, novel: novel),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          Gallery.gutter,
          12,
          8,
          12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: Gallery.radius,
              child: SizedBox(
                width: 64,
                height: 86,
                child: PixivImage(novel.imageUrls.medium, fit: BoxFit.cover),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          novel.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(width: 4),
                      NovelBookmarkButton(novel: novel),
                    ],
                  ),
                  InkWell(
                    onTap: () => navigator.push(
                      MaterialPageRoute(
                        builder: (_) => NovelUsersPage(id: novel.user.id),
                      ),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: Gallery.touch,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          novel.user.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      for (final (icon, count) in [
                        (Icons.article_outlined, novel.textLength),
                        (Icons.bookmark_outline, novel.totalBookmarks),
                      ])
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              icon,
                              size: 16,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '$count',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  if (novel.tags.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final tag in novel.tags)
                          Text(
                            '#${tag.name}',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
