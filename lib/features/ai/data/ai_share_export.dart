import 'dart:io';

import 'package:file_selector/file_selector.dart'
    show getSaveLocation, XTypeGroup;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const _channel = MethodChannel('com.ligy.ligy_tally/image_shares');

String _fileName() => 'zhima-${DateTime.now().microsecondsSinceEpoch}.png';

Future<bool> saveChatImage(Uint8List bytes) async {
  final name = _fileName();
  if (defaultTargetPlatform == TargetPlatform.android) {
    return await _channel.invokeMethod<bool>('save', {
          'name': name,
          'bytes': bytes,
        }) ??
        false;
  }
  final target = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PNG', extensions: ['png']),
    ],
  );
  if (target == null) return false;
  await File(target.path).writeAsBytes(bytes, flush: true);
  return true;
}

Future<void> shareChatText(String text, Rect origin) async {
  await SharePlus.instance.share(
    ShareParams(text: text, sharePositionOrigin: origin),
  );
}

Future<void> shareChatImage(Uint8List bytes, Rect origin) async {
  final cache = await getTemporaryDirectory();
  final file = File(p.join(cache.path, _fileName()));
  await file.writeAsBytes(bytes, flush: true);
  if (defaultTargetPlatform == TargetPlatform.linux) {
    // share_plus 的 Linux 实现只接受纯文本，交给系统邮件编辑器附上图片。
    final result = await Process.run('xdg-email', ['--attach', file.path]);
    if (result.exitCode != 0) throw StateError('无法打开分享窗口');
    return;
  }
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        sharePositionOrigin: origin,
      ),
    );
  } finally {
    if (await file.exists()) await file.delete();
  }
}
