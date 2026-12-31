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

enum RetryResult { queued, busy, justSaved, unavailable }

class TaskBean {
  final PixivImageRequest image;
  final Illusts illusts;
  final String fileName;

  final int rowId;
  bool cancelled = false;
  final bool retry;
  bool admitting = false;
  TaskBean(
    this.image,
    this.illusts,
    this.fileName,
    this.rowId, {
    this.retry = false,
  });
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
      if (!task.cancelled)
        TaskPersist(
          id: task.rowId,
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
  final jobMaps = LruMap<int, JobEntity>();

  void cancelRow(int id) {
    jobMaps.remove(id);
    queue.removeWhere((task) {
      if (task.rowId != id) return false;
      task.cancelled = true;
      if (identical(_active[task.url], task)) {
        // The same FIFO port orders cancellation before a same-key replacement.
        _worker?.send((cancel: task.image.key));
      }
      return true;
    });
    // A joined UI read has no worker registration, so it continues normally.
  }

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
          final task = _active[progress.url];
          if (task != null) _progress(task, progress.min, progress.total);
        case _Result result:
          final task = _active.values.firstWhere(
            (t) => t.image.key == result.key,
          );
          _finish(task, result.bytes?.materialize().asUint8List());
      }
    });
    await startWorker(_messages.sendPort);
  }

  // Keep the worker boundary injectable without replacing queue or save logic.
  Future<void> startWorker(SendPort parent) async {
    _isolate = await Isolate.spawn(_entryPoint, (
      parent,
      RootIsolateToken.instance!,
    ), debugName: 'imageDownloader');
  }

  // The legacy history has no account field. Prefer the live, scoped row;
  // never offer to delete another active account's task as a duplicate.
  Future<TaskPersist?> existingTask(PixivImageRequest image) async {
    final stored = await taskPersistProvider.getAccount(image.url);
    var otherLiveRow = false;
    for (final task in queue) {
      if (task.image.key == image.key) {
        return taskPersistProvider.getTask(task.rowId);
      }
      if (task.rowId == stored?.id) otherLiveRow = true;
    }
    return otherLiveRow ? null : stored;
  }

  Future<void> save(
    PixivImageRequest image,
    Illusts illusts,
    String fileName, {
    required int rowId,
  }) async {
    if (queue.any((task) => task.image.key == image.key)) return;
    queue.add(TaskBean(image, illusts, fileName, rowId));
    jobMaps[rowId] = JobEntity()..status = 0;
    nextJob();
  }

  // In-place requeue inspired by 686udjie's upstream PR #1493 (GPL-3.0+).
  // P28 owns work by row and scoped image key, not by the raw URL alone.
  Future<RetryResult> retry(TaskPersist row) async {
    final id = row.id;
    if (id == null) return RetryResult.unavailable;
    final image = PixivImageScope.current().request(row.url);
    if (queue.any((t) => t.rowId == id || t.image.key == image.key)) {
      return RetryResult.busy;
    }
    final previous = jobMaps[id];
    if (previous?.justSaved == true) return RetryResult.justSaved;
    // Reserve both identities before yielding to SQLite. cancelRow can still
    // withdraw the reservation; another completion must not dispatch it yet.
    final task = TaskBean(image, row.toIllusts(), row.fileName, id, retry: true)
      ..admitting = true;
    queue.add(task);
    try {
      final updated = await taskPersistProvider.markQueued(
        id,
        row.url,
        previous?.status ?? row.status,
      );
      if (!updated || task.cancelled) return RetryResult.unavailable;
      jobMaps[id] = JobEntity()..status = 0;
      task.admitting = false;
    } catch (_) {
      return RetryResult.unavailable;
    } finally {
      if (task.admitting) queue.remove(task);
    }
    nextJob();
    return RetryResult.queued;
  }

  void nextJob() {
    final worker = _worker;
    if (worker == null) return;
    final limit = appContainer.read(userSettingProvider).maxRunningTask;
    for (final task in queue) {
      if (_active.length >= limit) break;
      if (task.admitting || _active.containsKey(task.url)) continue;
      // Drain the previous transport before replacing its adapter. Tasks
      // sharing a transport can download concurrently, even across accounts.
      if (_active.isNotEmpty &&
          _active.values.first.transport != task.transport)
        break;
      _active[task.url] = task;
      _progress(task, 0, 0);
      final cache = pixivCacheManager;
      final joined = cache is SharedImageReads
          ? cache.joinOriginal(
              task.image.key,
              task.image.resolvedUrl,
              (min, total) => _progress(task, min, total),
            )
          : null;
      if (joined == null) {
        worker.send(task.image);
      } else {
        _finishJoined(task, joined);
      }
    }
  }

  void _progress(TaskBean task, int min, int total) {
    final id = task.rowId;
    if (task.cancelled) return;
    jobMaps[id] = JobEntity()
      ..status = 1
      ..min = min
      ..max = total;
  }

  Future<void> _finishJoined(TaskBean task, Future<Uint8List> joined) async {
    Uint8List? bytes;
    try {
      bytes = await joined;
    } catch (_) {
      // The shared reader already has the normal bounded transport retry.
      // Mark failure for manual retry rather than start another download.
    }
    await _finish(task, bytes);
  }

  Future<void> _finish(TaskBean task, Uint8List? bytes) async {
    final url = task.url;
    try {
      if (task.cancelled) return;
      final id = task.rowId;
      final persisted = await taskPersistProvider.getTask(id);
      // A cancelled task and its replacement can have exactly the same URL.
      if (task.cancelled || persisted == null || persisted.url != url) return;
      var saved = false;
      if (bytes != null) {
        try {
          await appContainer
              .read(saveStoreProvider)
              .saveToGallery(
                bytes,
                task.illusts,
                task.fileName,
                retry: task.retry,
              );
          saved = true;
        } catch (_) {
          // Keep the cached file available for a gallery retry.
        }
      }
      if (task.cancelled) return;
      if (saved) {
        final owner = context;
        if (owner != null && owner.mounted) {
          Toaster.downloadOk('${task.illusts.title} ${I18n.of(owner).saved}');
        }
      } else {
        HapticUtil.error();
      }
      final status = saved ? 2 : 3;
      jobMaps[id] = JobEntity.finished(status);
      await taskPersistProvider.update(persisted..status = status);
    } finally {
      _active.remove(url);
      queue.remove(task);
      nextJob();
    }
  }

  void stop() {
    for (final task in queue) {
      task.cancelled = true;
    }
    queue.clear();
    _worker = null;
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
) {
  Future<Uint8List> read() => originalBytes(
    cache.getFileStream(
      image.resolvedUrl,
      key: image.key,
      headers: Hoster.header(url: image.url),
      withProgress: true,
    ),
    onProgress,
  );
  final service = cache.config.fileService;
  if (service is OriginalFileService) {
    return service.track(image.key, image.resolvedUrl, onProgress, read);
  }
  return read();
}

Future<void> _entryPoint((SendPort, RootIsolateToken) message) async {
  final (parent, token) = message;
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  await r.Rhttp.init();
  await Hoster.initMap();
  Hoster.dnsQueryFetcher();
  final dio = Dio();
  final originals = OriginalFileService(dio);
  PixivCacheManager.initialize(dio, worker: originals);
  _Transport? current;
  final requests = ReceivePort();
  parent.send(requests.sendPort);
  await for (final request in requests) {
    if (request case (cancel: String key)) {
      originals.cancel(key);
      continue;
    }
    final image = request as PixivImageRequest;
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
