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

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/er/hoster.dart';
import 'package:pixez/er/pixiv_image_source.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/models/ugoira_metadata_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/document_plugin.dart';
import 'package:pixez_saf/pixez_saf.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/store/save_store.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:pixez_gif/pixez_gif.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'ugoira_store.freezed.dart';
part 'ugoira_store.g.dart';

enum UgoiraStatus { pre, progress, play }

enum ZipExportResult { cancelled, busy, failed, success }

Future<ZipExportResult> exportAndroidZip(String name, Uint8List data) async {
  final String? uri;
  try {
    uri = await SAFPlugin.createFile(name, 'application/zip');
  } on PlatformException catch (error) {
    return error.code == 'PICKER_BUSY'
        ? ZipExportResult.busy
        : ZipExportResult.failed;
  } catch (_) {
    return ZipExportResult.failed;
  }
  if (uri == null) return ZipExportResult.cancelled;

  // A selected document may already contain data. Never delete or retry it.
  try {
    await SAFPlugin.writeUri(uri, data);
    return ZipExportResult.success;
  } catch (_) {
    return ZipExportResult.failed;
  }
}

@freezed
abstract class UgoiraState with _$UgoiraState {
  const factory UgoiraState({
    UgoiraStatus? status,
    @Default(0) int count,
    @Default(1) int total,
    @Default(false) bool isEncoding,
    @Default([]) List<FileSystemEntity> drawPool,
    UgoiraMetadataResponse? ugoiraMetadataResponse,
  }) = _UgoiraState;
}

extension UgoiraProgress on UgoiraState {
  // Material takes a fraction, Fluent takes a percentage. Both accept null.
  double? downloadProgress({double scale = 1}) =>
      total <= 0 ? null : (count / total).clamp(0.0, 1.0) * scale;
}

@riverpod
class UgoiraStore extends _$UgoiraStore {
  // Claims are shared only by active requests for this ID in the UI isolate.
  // A later request supersedes an earlier one, even across ProviderContainers.
  static final _writers = <int, Object>{};
  Directory? _playback;

  @override
  UgoiraState build(int id) {
    ref.onDispose(() {
      _discard(_playback);
      _playback = null;
    });
    return const UgoiraState();
  }

  Future<void> export(Illusts illusts) async {
    try {
      Directory tempDir = await getTemporaryDirectory();
      String tempPath = tempDir.path;
      String fullPath = "$tempPath/${id}.zip";
      File fullPathFile = File(fullPath);
      if (fullPathFile.existsSync()) {
        final data = fullPathFile.readAsBytesSync();
        String zipFileName = await buildSaveFileName(illusts, 0, ".zip");
        zipFileName = applySingleFolder(illusts, zipFileName);
        if (Platform.isAndroid) {
          final result = await exportAndroidZip(zipFileName, data);
          BotToast.showText(
            text: switch (result) {
              ZipExportResult.cancelled => 'export cancelled',
              ZipExportResult.busy =>
                'File picker busy. Retry export when it closes.',
              ZipExportResult.failed =>
                'ZIP export failed. Select Export to retry.',
              ZipExportResult.success => 'export success',
            },
          );
          return;
        }
        final success = await DocumentPlugin.save(data, zipFileName);
        if (success == true) {
          BotToast.showText(text: "export success");
        } else {
          BotToast.showText(text: "export failed");
        }
      } else {
        BotToast.showText(text: "zip file not found, please download first");
      }
    } catch (e) {
      LPrinter.d(e);
      BotToast.showText(text: "export error: ${e.toString()}");
    }
  }

  Future<void> encodeGif(Illusts illusts) async {
    if (state.isEncoding) return;
    final frames = state.ugoiraMetadataResponse?.ugoiraMetadata.frames;
    if (state.drawPool.isEmpty || frames == null || frames.isEmpty) {
      BotToast.showText(text: "not ready");
      return;
    }
    // The encoder may continue reading the private files after autoDispose.
    final lifetime = ref;
    final playback = _playback;
    final drawPool = state.drawPool;
    _playback = null;
    try {
      state = state.copyWith(isEncoding: true);
      final gifName = await buildSaveFileName(illusts, 0, ".gif");
      BotToast.showText(text: "[Encoding] $gifName");
      final frameDelays = frames.map((frame) => frame.delay).toList();
      final targetName = applySingleFolder(illusts, gifName);
      final files = {
        for (final file in drawPool.whereType<File>())
          file.uri.pathSegments.last: file.path,
      };
      final framePaths = [
        for (final frame in frames)
          files[frame.file] ??
              (throw FileSystemException('GIF frame not found', frame.file)),
      ];
      final tempDir = await (await getTemporaryDirectory()).createTemp('gif_');
      final gifFile = File.fromUri(tempDir.uri.resolve('encoded.gif'));
      final bool? saved;
      try {
        await encodeGifFrames(
          framePaths: framePaths,
          frameDelays: frameDelays,
          outputPath: gifFile.path,
        );
        saved = Platform.isWindows
            ? await DocumentPlugin.save(await gifFile.readAsBytes(), targetName)
            : await DocumentPlugin.saveFromPath(gifFile.path, targetName);
      } finally {
        await tempDir.delete(recursive: true);
      }
      if (saved != true) {
        BotToast.showText(text: "encode failed: could not save GIF");
        return;
      }
      BotToast.showText(text: "[GifSaved] $gifName");
      if (!lifetime.mounted) return;
      await _autoBookmarkAfterSave(illusts);
    } on PlatformException catch (e) {
      BotToast.showText(text: "encode failed: ${e.message ?? e.toString()}");
    } catch (e) {
      LPrinter.d(e);
      BotToast.showText(text: "encode failed: $e");
    } finally {
      if (lifetime.mounted) {
        _playback = playback;
        state = state.copyWith(isEncoding: false);
      } else {
        _discard(playback);
      }
    }
  }

  Future<void> _autoBookmarkAfterSave(Illusts illusts) async {
    final setting = ref.read(userSettingProvider);
    if (!setting.starAfterSave) return;
    final provider = illustStoreProvider(illusts.id, illusts);
    if (ref.read(provider).state != 0) return;
    final success = await ref
        .read(provider.notifier)
        .star(restrict: setting.defaultPrivateLike ? "private" : "public");
    if (success && setting.followAfterStar) {
      await ref.read(provider.notifier).followAfterStar();
    }
  }

  static void _discard(Directory? privateDir) {
    if (privateDir == null) return;
    try {
      privateDir.deleteSync(recursive: true);
    } on FileSystemException catch (error) {
      // The OS can also evict files from the temporary directory.
      LPrinter.d(error);
    }
  }

  static List<File> _extract(File zip, Directory work, List<Frame> frames) {
    final archive = ZipDecoder().decodeBytes(
      zip.readAsBytesSync(),
      verify: true,
    );
    final output = Directory('${work.path}/frames')..createSync();
    final files = <File>[];
    for (final frame in frames) {
      final name = frame.file;
      final entry = archive.find(name);
      if (name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\\') ||
          name.contains(':') ||
          entry == null ||
          !entry.isFile ||
          entry.isSymbolicLink ||
          entry.size == 0) {
        throw const FormatException('Missing or invalid ugoira frame');
      }
      final bytes = entry.content;
      if (bytes.length != entry.size) {
        throw const FormatException('Incomplete ugoira frame');
      }
      files.add(File('${output.path}/$name')..writeAsBytesSync(bytes));
    }
    return files;
  }

  Future<void> downloadAndUnzip() async {
    if (state.status == UgoiraStatus.progress ||
        state.status == UgoiraStatus.play) {
      return;
    }
    final lifetime = ref;
    final key = id;
    final claim = Object();
    _writers[key] = claim;
    bool current() => lifetime.mounted && identical(_writers[key], claim);
    void release() {
      if (identical(_writers[key], claim)) _writers.remove(key);
    }

    final unregister = lifetime.onDispose(release);
    Directory? work;
    try {
      state = state.copyWith(status: UgoiraStatus.progress, count: 0, total: 0);
      final temp = await getTemporaryDirectory();
      if (!current()) return;
      final response = await apiClient.getUgoiraMetadata(key);
      if (!current()) return;
      final metadata = response.ugoiraMetadata;
      if (metadata.frames.isEmpty) return;
      state = state.copyWith(ugoiraMetadataResponse: response);
      if (!current()) return;
      final cache = File('${temp.path}/$key.zip');
      work = temp.createTempSync('ugoira-$key-');
      List<File>? files;
      if (cache.existsSync()) {
        try {
          files = _extract(cache, work, metadata.frames);
        } on FormatException {
          // A legacy writer may have left a partial ZIP. Keep it in place
          // until a verified replacement exists. Disk errors do not refetch.
          _discard(work);
          work = temp.createTempSync('ugoira-$key-');
        }
      }
      if (files == null) {
        final part = File('${work.path}/$key.zip.part');
        final setting = ref.read(userSettingProvider);
        final zipUrl = metadata.zipUrls.medium;
        final source = PixivImageSource.resolve(
          zipUrl,
          networkMode: setting.networkMode,
          pictureSource: setting.pictureSource,
        );
        final dio = Dio(BaseOptions(headers: Hoster.header(url: zipUrl)));
        try {
          if (setting.networkMode.usesAppTransport) {
            dio.httpClientAdapter = await ApiClient.createCompatibleClient();
            if (!current()) return;
          }
          // As in ControlNet #1407, await file close, not a progress fraction.
          await dio.download(
            source,
            part.path,
            onReceiveProgress: (count, total) {
              if (current()) state = state.copyWith(count: count, total: total);
            },
          );
        } finally {
          dio.close();
        }
        if (!current()) return;
        files = _extract(part, work, metadata.frames);
        // Same filesystem; no await or state notification between ownership
        // check and atomic publication. Never unlink the shared cache first.
        if (!current()) return;
        part.renameSync(cache.path);
      }
      _playback = work;
      work = null;
      state = state.copyWith(drawPool: files, status: UgoiraStatus.play);
    } catch (error) {
      LPrinter.d('Ugoira load failed: ${error.runtimeType}');
    } finally {
      if (lifetime.mounted) unregister();
      release();
      _discard(work);
      if (lifetime.mounted && state.status == UgoiraStatus.progress) {
        state = state.copyWith(status: UgoiraStatus.pre, count: 0, total: 0);
      }
    }
  }
}
