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

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/document_plugin.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/fetcher.dart';
import 'package:pixez/er/toaster.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/js_eval_plugin.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/task_persist.dart';
import 'package:pixez/page/task/job_page.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'save_store.g.dart';

enum SaveState { JOIN, SUCCESS, ALREADY, INQUEUE }

Future<void> retryDownload(
  Fetcher fetcher,
  TaskPersist row, {
  BuildContext? feedback,
}) async {
  final result = await fetcher.retry(row);
  if (feedback == null || !feedback.mounted) return;
  final strings = I18n.of(feedback);
  BotToast.showText(
    text: switch (result) {
      RetryResult.queued => strings.append_to_query,
      RetryResult.busy => strings.already_in_query,
      RetryResult.justSaved => strings.saved,
      RetryResult.unavailable => strings.failed,
    },
  );
}

class SaveData {
  Illusts illusts;
  String fileName;

  SaveData({required this.illusts, required this.fileName});
}

class SaveStream {
  SaveState state;
  Illusts data;
  int? index;
  TaskPersist? entity;

  SaveStream(this.state, this.data, {this.index, this.entity});
}

class JobEntity {
  int? max;
  int? min;
  int? status;

  JobEntity();
  JobEntity.finished(this.status) {
    if (status == 2) _saved = Stopwatch()..start();
  }

  // A cache hit can finish between the two taps of one double-click.
  Stopwatch? _saved;
  bool get justSaved => _saved != null && _saved!.elapsed < kDoubleTapTimeout;

  double? get progress {
    final total = max ?? 0;
    return total <= 0 ? null : ((min ?? 0) / total).clamp(0.0, 1.0);
  }
}

/// 根据用户设置的格式模板或 JS 脚本生成文件名。
/// [memType] 须包含前导点，如 ".jpg"、".png"、".gif"、".zip"。
/// [withExtension] 默认为 true，返回带扩展名的文件名；设为 false 则不带扩展名。
Future<String> buildSaveFileName(
  Illusts illust,
  int index,
  String memType, {
  bool withExtension = true,
}) async {
  final userSetting = appContainer.read(userSettingProvider);
  if (userSetting.fileNameEval == 1) {
    if (userSetting.nameEval != null) {
      final result = await JSEvalPlugin.eval(
        illust,
        userSetting.nameEval!,
        index,
        memType,
      );
      if (result != null && result.isNotEmpty) return result;
    } else {
      await appContainer.read(userSettingProvider.notifier).setFileNameEval(0);
    }
  }
  final result = userSetting.format
      .replaceAll("{illust_id}", illust.id.toString())
      .replaceAll("{user_id}", illust.user.id.toString())
      .replaceAll("{part}", index.toString())
      .replaceAll("{user_name}", illust.user.name.toString())
      .replaceAll("{title}", illust.title);
  if (withExtension) {
    return "$result$memType".toLegal();
  }
  return result.toLegal();
}

/// 如果用户启用了 [singleFolder]，将 [baseName] 包装到作者子目录中。
String applySingleFolder(Illusts illust, String baseName) {
  if (appContainer.read(userSettingProvider).singleFolder) {
    return "${illust.user.name.toLegal()}_${illust.user.id}/$baseName";
  }
  return baseName;
}

class SaveStore {
  final StreamController<SaveStream> streamController =
      StreamController<SaveStream>.broadcast();

  Stream<SaveStream> get saveStream => streamController.stream;

  BuildContext? ctx;

  void dispose() async {
    await streamController.close();
  }

  void listenBehavior(SaveStream stream) {
    final owner = ctx;
    if (owner == null || !owner.mounted) return;
    final strings = I18n.of(owner);
    switch (stream.state) {
      case SaveState.SUCCESS:
        Toaster.downloadOk(
          "${stream.data.title} (p${stream.index ?? 0}) ${strings.saved}",
        );
        break;
      case SaveState.JOIN:
        BotToast.showCustomText(
          onlyOne: true,
          duration: Duration(seconds: 1),
          toastBuilder: (textCancel) => Align(
            alignment: Alignment(0, 0.8),
            child: Card(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    icon: Icon(Icons.arrow_downward),
                    onPressed: () {
                      if (!owner.mounted) return;
                      Navigator.of(owner, rootNavigator: true).push(
                        MaterialPageRoute(
                          builder: (context) {
                            return JobPage();
                          },
                        ),
                      );
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 8.0,
                    ),
                    child: Text("${strings.append_to_query}"),
                  ),
                ],
              ),
            ),
          ),
        );
        break;
      case SaveState.INQUEUE:
        BotToast.showCustomText(
          onlyOne: true,
          duration: Duration(seconds: 2),
          toastBuilder: (textCancel) => Align(
            alignment: Alignment(0, 0.8),
            child: Card(
              child: GestureDetector(
                onTap: () {
                  if (!owner.mounted) return;
                  Navigator.of(owner, rootNavigator: true).push(
                    MaterialPageRoute(
                      builder: (context) {
                        return JobPage();
                      },
                    ),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(icon: Icon(Icons.info), onPressed: () {}),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.0,
                        vertical: 8.0,
                      ),
                      child: Text("${strings.already_in_query}"),
                    ),
                    IconButton(
                      onPressed: () async {
                        final row = stream.entity;
                        if (row != null) {
                          await retryDownload(
                            appContainer.read(fetcherProvider),
                            row,
                            feedback: owner,
                          );
                        }
                      },
                      icon: Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        break;
      case SaveState.ALREADY:
        BotToast.showCustomText(
          onlyOne: true,
          duration: Duration(seconds: 1),
          toastBuilder: (textCancel) => Align(
            alignment: Alignment(0, 0.8),
            child: Card(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    icon: Icon(Icons.refresh),
                    onPressed: () {
                      redo(stream.data, stream.index ?? 0);
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 8.0,
                    ),
                    child: Text(
                      "${stream.data.title} (p${stream.index ?? 0}) ${strings.already_saved}",
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        break;
    }
  }

  Future<String> findLocalPath() async {
    final directory = Platform.isAndroid
        ? (await getTemporaryDirectory()).path
        : (await getApplicationDocumentsDirectory()).path + '/pixez';
    return directory;
  }

  // Rapid taps can overlap before either database insert is visible. Keep
  // only this short admission window, never completed or failed downloads.
  final _joining = <String>{};

  Future<void> _joinQueue(
    String url,
    Illusts illusts,
    String fileName,
    PixivImageScope scope,
  ) async {
    final image = scope.request(url);
    if (!_joining.add(image.key)) return;
    try {
      await _enqueue(image, illusts, fileName);
    } finally {
      _joining.remove(image.key);
    }
  }

  Future<void> _enqueue(
    PixivImageRequest image,
    Illusts illusts,
    String fileName,
  ) async {
    final url = image.url;
    final fetcher = appContainer.read(fetcherProvider);
    final result = await fetcher.existingTask(image);
    if (result != null) {
      streamController.add(
        SaveStream(SaveState.INQUEUE, illusts, entity: result),
      );
      return;
    }
    var taskPersist = TaskPersist(
      userId: illusts.user.id,
      userName: illusts.user.name,
      illustId: illusts.id,
      title: illusts.title,
      sanityLevel: illusts.sanityLevel,
      fileName: fileName,
      status: 0,
      medium: illusts.imageUrls.medium,
      url: url,
    );
    try {
      final row = await fetcher.taskPersistProvider.insert(taskPersist);
      await fetcher.save(image, illusts, fileName, rowId: row.id!);
    } catch (e) {}
  }

  Future<void> _saveInternal(
    PixivImageScope scope,
    String url,
    Illusts illusts,
    String fileName,
    int index, {
    bool redo = false,
  }) async {
    if (Platform.isAndroid || Platform.isWindows || Platform.isLinux) {
      try {
        String targetFileName = applySingleFolder(illusts, fileName);
        final isExist = await DocumentPlugin.exist(targetFileName);
        if (isExist! && !redo) {
          streamController.add(
            SaveStream(SaveState.ALREADY, illusts, index: index),
          );
          return;
        }
      } catch (e) {}
    }
    streamController.add(SaveStream(SaveState.JOIN, illusts, index: index));
    await _joinQueue(url, illusts, fileName, scope);
  }

  Future<void> saveToGalleryWithUser(
    Uint8List uint8list,
    String userName,
    int userId,
    int sanityLevel,
    String fileName, {
    bool retry = false,
  }) async {
    final userSetting = appContainer.read(userSettingProvider);
    if (Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isWindows ||
        Platform.isLinux) {
      final originalName = fileName;
      if (userSetting.singleFolder) {
        fileName = '${userName.toLegal()}_$userId/$originalName';
      }
      if (userSetting.overSanityLevelFolder && sanityLevel > 2) {
        fileName = 'sanity/$originalName';
      }
    }
    final saved = await DocumentPlugin.save(
      uint8list,
      fileName,
      clearOld: !retry && userSetting.isClearOldFormatFile,
    );
    if (saved == false) throw StateError('Image save failed');
  }

  void uint8ListProcess(Uint8List uint8list) {
    var random = Random(DateTime.now().millisecondsSinceEpoch);
    var randomList = List<int>.generate(
      8,
      (x) => random.nextInt(9223372036854775807),
    );
    uint8list.addAll(randomList);
  }

  Future<void> saveToGallery(
    Uint8List uint8list,
    Illusts illusts,
    String fileName, {
    bool retry = false,
  }) async {
    await saveToGalleryWithUser(
      uint8list,
      illusts.user.name,
      illusts.user.id,
      illusts.sanityLevel,
      fileName,
      retry: retry,
    );
  }

  void saveChoiceImage(Illusts illusts, List<bool> indexs) {
    if (illusts.pageCount == 1) {
      saveImage(illusts);
    } else {
      for (var i = 0; i < indexs.length; i++) {
        if (indexs[i]) {
          saveImage(illusts, index: i);
        }
      }
    }
  }

  redo(Illusts illusts, int index) async {
    saveImage(illusts, index: index, redo: true);
  }

  String main(
    int index,
    String memType,
    int id,
    String title,
    String type,
    String caption,
    String createDate,
    int pageCount,
    int width,
    int height,
    int totalView,
    int totalBookmarks,
    String userName,
    int userId,
    String tags,
  ) {
    return "${id}_p${index}_${tags.isEmpty}.$memType";
  }

  Future<String> testEvalName(
    String func,
    Illusts illust,
    int index,
    String memType,
  ) async {
    final result = await JSEvalPlugin.eval(illust, func, index, memType);
    return result ?? "";
  }

  Future<String> _handleFileName(
    Illusts illust,
    int index,
    String memType,
  ) async {
    return buildSaveFileName(illust, index, memType);
  }

  Future<void> saveImage(
    Illusts illusts, {
    int? index,
    bool redo = false,
  }) async {
    final scope = PixivImageScope.current();
    if (Platform.isIOS) {
      //IOS APP STORE REVIEW
      final status = await DocumentPlugin.permissionStatus() ?? false;
      if (!status) {
        await DocumentPlugin.requestPermission();
      }
    }
    String memType;
    if (illusts.pageCount == 1) {
      String url = illusts.metaSinglePage!.originalImageUrl!;
      memType = url.contains('.png') ? '.png' : '.jpg';
      String fileName = await _handleFileName(illusts, 0, memType);
      await _saveInternal(scope, url, illusts, fileName, 0, redo: redo);
    } else {
      if (index != null) {
        var url = illusts.metaPages[index].imageUrls!.original;
        memType = url.contains('.png') ? '.png' : '.jpg';
        String fileName = await _handleFileName(illusts, index, memType);
        await _saveInternal(scope, url, illusts, fileName, index, redo: redo);
      } else {
        int index = 0;
        for (var f in illusts.metaPages) {
          String url = f.imageUrls!.original;
          memType = url.contains('.png') ? '.png' : '.jpg';
          String fileName = await _handleFileName(illusts, index, memType);
          await _saveInternal(scope, url, illusts, fileName, index, redo: redo);
          index++;
        }
      }
    }
  }
}

@Riverpod(keepAlive: true)
SaveStore saveStore(Ref ref) {
  final store = SaveStore();
  ref.onDispose(store.dispose);
  return store;
}
