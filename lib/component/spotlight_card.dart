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

import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/models/spotlight_response.dart';
import 'package:pixez/page/soup/soup_page.dart';

/// A single editorial thumbnail with a real caption, never text on a gradient.
class SpotlightCard extends StatelessWidget {
  const SpotlightCard({
    super.key,
    required this.spotlight,
    this.compact = false,
    this.heroTag,
  });
  final SpotlightArticle spotlight;
  final bool compact;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget image = ClipRRect(
      borderRadius: Gallery.radius,
      child: PixivImage(spotlight.thumbnail, fit: BoxFit.cover, fade: false),
    );
    if (heroTag != null) image = Hero(tag: heroTag!, child: image);
    final caption = Text(
      spotlight.title,
      style: text.titleSmall,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: Gallery.radius,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SoupPage(
                url: spotlight.articleUrl,
                spotlight: spotlight,
                heroTag: heroTag,
              ),
            ),
          ),
          child: compact
              ? Row(
                  children: [
                    SizedBox(width: 88, height: 60, child: image),
                    const SizedBox(width: 12),
                    Expanded(child: caption),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(aspectRatio: 1.65, child: image),
                    const SizedBox(height: Gallery.gap),
                    caption,
                    if (spotlight.pureTitle.isNotEmpty &&
                        spotlight.pureTitle != spotlight.title)
                      Text(
                        spotlight.pureTitle,
                        style: text.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
