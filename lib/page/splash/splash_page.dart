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

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/page/splash/splash_store.dart';

/// Matches Android's launch_canvas and launch_mark resources, before we know
/// the user's theme. Keep this canvas stable until the chosen theme fades over
/// it, including when the app and the system have opposite brightness modes.
class LaunchCanvas extends StatelessWidget {
  const LaunchCanvas({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? const Color(0xff121411)
        : const Color(0xfff7f8f5),
    child: Center(
      child: Image.asset(
        'assets/images/icon.png',
        width: 72,
        height: 72,
        excludeFromSemantics: true,
      ),
    ),
  );
}

class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});
  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // askInit has already restored cached host mappings and prepared both
      // clients. Refresh DNS in the background; never hold a fixed logo timer
      // or fetch an unvisited recommendation feed from this route.
      ref.read(splashStoreProvider.notifier).maybeFetch();
      Leader.pushUntilHome(context);
    });
  }

  @override
  Widget build(BuildContext context) => const LaunchCanvas();
}
