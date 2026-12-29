/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful, but WITHOUT ANY
 *  WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 *  FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with
 *  this program. If not, see <http://www.gnu.org/licenses/>.
 */

import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:dio_compatibility_layer/dio_compatibility_layer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/hoster.dart';
import 'package:pixez/er/toaster.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/network/network_mode.dart';
import 'package:pixez/network/pixez_network_settings.dart';
import 'package:pixez/network/pixiv_cache_manager.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez/utils/haptic_util.dart';
import 'package:quiver/collection.dart';
import 'package:rhttp/rhttp.dart' as r;
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'fetcher.g.dart';

typedef _Transport = (String, NetworkMode, String?);
typedef _Progress = ({String url, int min, int total});
typedef _Result = ({String key, TransferableTypedData? bytes});

class TaskBean {
  final PixivImageRequest image;
  final Illusts illusts;
  final String fileName;

  TaskBean(this.image, this.illusts, this.fileName);
  String get url => image.url;
  _Transport get transport =>
      (image.scope.source, image.scope.mode, image.scope.proxyUrl);
}

class Fetcher {
  BuildContext? context;
  final List<TaskBean> queue = [];
  final _active = <String, TaskBean>{};
  List<TaskPersist> get runningTasks => [
    for (final task in _active.values)
      TaskPersist(
        userName: task.illusts.user.name,
        title: task.illusts.title,
        url: task.url,
        userId: task.illusts.user.id,
        illustId: task.illusts.id,
        fileName: task.fileName,
        status: 1,
      ),
  ];
  final _messages = ReceivePort();
  SendPort? _worker;
  Isolate? _isolate;
  TaskPersistProvider taskPersistProvider = TaskPersistProvider();
  final jobMaps = LruMap<String, JobEntity>();

  Future<void>? _startup;
  Future<void> start() => _startup ??= _start();

  Future<void> _start() async {
    await taskPersistProvider.open();
    _messages.listen((message) {
      switch (message) {
        case SendPort port:
          _worker = port;
          nextJob();
        case _Progress progress:
          jobMaps[progress.url] = JobEntity()
            ..status = 1
            ..min = progress.min
            ..max = progress.total;
        case _Result result:
          _finish(result);
      }
    });
    _isolate = await Isolate.spawn(_entryPoint, (
      _messages.sendPort,
      RootIsolateToken.instance!,
    ), debugName: 'imageDownloader');
  }

  Future<void> save(
    String url,
    Illusts illusts,
    String fileName, {
    PixivImageScope? scope,
  }) async {
    final image = (scope ?? PixivImageScope.current()).request(url);
    if (queue.any((task) => task.image.key == image.key)) return;
    queue.add(TaskBean(image, illusts, fileName));
    nextJob();
  }

  void nextJob() {
    final worker = _worker;
    if (worker == null) return;
    final limit = appContainer.read(userSettingProvider).maxRunningTask;
    for (final task in queue) {
      if (_active.length >= limit) break;
      if (_active.containsKey(task.url)) continue;
      // Drain the previous transport before replacing its adapter. Tasks
      // sharing a transport can download concurrently, even across accounts.
      if (_active.isNotEmpty &&
          _active.values.first.transport != task.transport)
        break;
      _active[task.url] = task;
      worker.send(task.image);
    }
  }

  Future<void> _finish(_Result result) async {
    final task = _active.values.firstWhere((t) => t.image.key == result.key);
    final url = task.url;
    try {
      final persisted = await taskPersistProvider.getAccount(url);
      if (persisted == null) return;
      final bytes = result.bytes;
      var saved = false;
      if (bytes != null) {
        try {
          await appContainer
              .read(saveStoreProvider)
              .saveToGallery(
                bytes.materialize().asUint8List(),
                task.illusts,
                task.fileName,
              );
          saved = true;
        } catch (_) {
          // Keep the cached file available for a gallery retry.
        }
      }
      if (saved) {
        final owner = context;
        if (owner != null && owner.mounted) {
          Toaster.downloadOk('${task.illusts.title} ${I18n.of(owner).saved}');
        }
      } else {
        HapticUtil.error();
      }
      final status = saved ? 2 : 3;
      jobMaps[url] = JobEntity()
        ..status = status
        ..min = 1
        ..max = 1;
      await taskPersistProvider.update(persisted..status = status);
    } finally {
      _active.remove(url);
      queue.remove(task);
      nextJob();
    }
  }

  void stop() {
    _isolate?.kill(priority: Isolate.immediate);
    _messages.close();
  }
}

/// The worker gets a fully resolved URL and key. No provider or mutable source
/// interceptor may change them between the cache lookup and the network read.
Future<Uint8List> downloadOriginal(
  PixivImageRequest image,
  CacheManager cache,
  void Function(int, int) onProgress,
) async {
  FileInfo? latest;
  await for (final result in cache.getFileStream(
    image.resolvedUrl,
    key: image.key,
    headers: Hoster.header(url: image.url),
    withProgress: true,
  )) {
    if (result is DownloadProgress) {
      onProgress(result.downloaded, result.totalSize ?? 1);
    } else if (result is FileInfo) {
      latest = result;
    }
  }
  // A stale entry followed by a refresh must produce only one gallery save.
  if (latest == null) throw StateError('Missing original image');
  return latest.file.readAsBytes();
}

Future<void> _entryPoint((SendPort, RootIsolateToken) message) async {
  final (parent, token) = message;
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  await r.Rhttp.init();
  await Hoster.initMap();
  Hoster.dnsQueryFetcher();
  final dio = Dio();
  PixivCacheManager.initialize(dio);
  _Transport? current;
  final requests = ReceivePort();
  parent.send(requests.sendPort);
  await for (final image in requests.cast<PixivImageRequest>()) {
    final scope = image.scope;
    final transport = (scope.source, scope.mode, scope.proxyUrl);
    if (transport != current) {
      try {
        final client = await r.RhttpCompatibleClient.create(
          settings: PixezNetworkSettings.forImages(
            scope.source,
            scope.mode,
            proxyUrl: scope.proxyUrl,
          ),
        );
        dio.httpClientAdapter.close();
        dio.httpClientAdapter = ConversionLayerAdapter(client);
        current = transport;
      } catch (_) {
        parent.send((key: image.key, bytes: null));
        continue;
      }
    }
    _download(image, parent);
  }
}

Future<void> _download(PixivImageRequest image, SendPort parent) async {
  TransferableTypedData? data;
  try {
    final bytes = await downloadOriginal(image, PixivCacheManager.instance, (
      min,
      total,
    ) {
      parent.send((url: image.url, min: min, total: total));
    });
    data = TransferableTypedData.fromList([bytes]);
  } catch (_) {
    // A missing payload reports failure without logging the URL or proxy.
  }
  parent.send((key: image.key, bytes: data));
}

@Riverpod(keepAlive: true)
Fetcher fetcher(Ref ref) {
  final fetcher = Fetcher();
  ref.onDispose(fetcher.stop);
  return fetcher;
}
