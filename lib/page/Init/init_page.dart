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
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/component/gallery.dart';
import 'package:pixez/page/about/languages.dart';
import 'package:pixez/store/user_setting.dart';

class InitPage extends ConsumerWidget {
  const InitPage({super.key});

  // Endonyms remain recognizable before the UI language has been chosen.
  static const names = <String, String>{
    'en-US': 'English',
    'zh-CN': '简体中文',
    'zh-TW': '繁體中文',
    'ja': '日本語',
    'ko': '한국어',
    'ru': 'Русский',
    'es': 'Español',
    'tr': 'Türkçe',
    'id': 'Bahasa Indonesia',
    'fil': 'Filipino',
    'de': 'Deutsch',
    'fa': 'فارسی',
    'ar': 'العربية',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(
      userSettingProvider.select((s) => s.languageNum),
    );
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Gallery.gutter,
                  24,
                  Gallery.gutter,
                  12,
                ),
                child: Row(
                  children: [
                    Icon(Icons.translate_outlined, color: scheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          I18n.of(context).select_language,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              for (final (index, language) in Languages.indexed)
                ListTile(
                  selected: selected == index,
                  selectedTileColor: scheme.surfaceContainer,
                  selectedColor: scheme.primary,
                  title: Text(names[language.language] ?? language.language),
                  trailing: selected == index
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => ref
                      .read(userSettingProvider.notifier)
                      .setLanguageNum(index),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
