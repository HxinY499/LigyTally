import 'dart:async';

import 'package:drift/drift.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/location/place_fix.dart';
import '../../../core/media/image_storage.dart';
import '../../../core/utils/ledger_date.dart';

class LedgerService {
  LedgerService(this.database, this.imageStorage);

  final AppDatabase database;
  final ImageStorage imageStorage;
  final Uuid _uuid = const Uuid();

  /// 保存一笔账单，返回账单 id。
  ///
  /// 返回值给 AI 工具用：模型需要把「已记好」对应到具体账单，撤销/后续
  /// 编辑也才有稳定目标。既有调用方忽略返回值不受影响。
  Future<String> save({
    /// AI 工具用同一个 toolCallId 重试时，传入稳定 id，避免网络重试写出
    /// 两笔完全相同的账。手动记账不传，仍由服务生成 UUID。
    String? id,
    LedgerItem? existing,
    required int kind,
    required int amountCents,
    required String categoryId,
    required DateTime accountingDate,
    required DateTime occurredAt,
    required String note,
    PlaceFix? place,
    required List<XFile> pendingImages,
    required List<TransactionImageEntry> existingImages,
    required Set<String> removedImageIds,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final transactionId = existing?.transaction.id ?? id ?? _uuid.v4();
    final stored = <({String id, StoredImage image})>[];

    try {
      for (final source in pendingImages) {
        final imageId = _uuid.v4();
        final image = await imageStorage.store(
          source: source,
          transactionId: transactionId,
          imageId: imageId,
        );
        stored.add((id: imageId, image: image));
      }

      final keptCount = existingImages
          .where((image) => !removedImageIds.contains(image.id))
          .length;
      await database.saveTransaction(
        entry: TransactionsCompanion.insert(
          id: transactionId,
          kind: kind,
          amountCents: amountCents,
          categoryId: categoryId,
          accountingDate: dateKey(accountingDate),
          occurredAt: occurredAt.millisecondsSinceEpoch,
          note: Value(note.trim()),
          locationLatitude: Value(place?.latitude),
          locationLongitude: Value(place?.longitude),
          locationName: Value(place?.storedName),
          createdAt: existing?.transaction.createdAt ?? now,
          updatedAt: now,
        ),
        newImages: [
          for (var index = 0; index < stored.length; index++)
            TransactionImagesCompanion.insert(
              id: stored[index].id,
              transactionId: transactionId,
              imagePath: stored[index].image.imagePath,
              thumbnailPath: stored[index].image.thumbnailPath,
              width: Value(stored[index].image.width),
              height: Value(stored[index].image.height),
              sizeBytes: stored[index].image.sizeBytes,
              sortOrder: Value(keptCount + index),
              createdAt: now,
            ),
        ],
        removedImageIds: removedImageIds,
      );
    } catch (_) {
      for (final item in stored) {
        await imageStorage.deleteFile(item.image.imagePath);
        await imageStorage.deleteFile(item.image.thumbnailPath);
      }
      rethrow;
    }

    for (final image in existingImages) {
      if (removedImageIds.contains(image.id)) {
        await imageStorage.deleteFile(image.imagePath);
        await imageStorage.deleteFile(image.thumbnailPath);
      }
    }
    return transactionId;
  }

  Future<void> saveTemplate({
    TemplateItem? existing,
    required int kind,
    required int amountCents,
    required String categoryId,
    required String note,
  }) {
    return database.saveTemplate(
      existingId: existing?.template.id,
      newId: _uuid.v4(),
      kind: kind,
      amountCents: amountCents,
      categoryId: categoryId,
      note: note.trim(),
    );
  }

  Future<void> deleteTemplate(TemplateItem item) =>
      database.deleteTemplate(item.template.id);

  /// 按模板记一笔：日期取今天、时刻取此刻，不带位置和图片。返回新账单 id，
  /// 供「撤销」删回去。
  Future<String> recordTemplate(TemplateItem item, {DateTime? at}) async {
    final moment = at ?? DateTime.now();
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = _uuid.v4();
    final template = item.template;
    await database.saveTransaction(
      entry: TransactionsCompanion.insert(
        id: id,
        kind: template.kind,
        amountCents: template.amountCents,
        categoryId: template.categoryId,
        accountingDate: dateKey(moment),
        occurredAt: moment.millisecondsSinceEpoch,
        note: Value(template.note),
        createdAt: now,
        updatedAt: now,
      ),
      newImages: const [],
      removedImageIds: const {},
    );
    return id;
  }

  /// 撤销 [recordTemplate] 记下的那笔。模板记的账没有图片，直接删行即可。
  Future<void> undoTemplateRecord(String transactionId) =>
      database.deleteTransaction(transactionId);

  Future<void> delete(LedgerItem item) => deleteAll([item]);

  /// 先改库再删文件目录：库失败时账单还在，图也还在。
  /// 目录删失败只留下孤儿文件，占用空间页会清，不把已经删掉的账单救回来。
  Future<void> deleteAll(Iterable<LedgerItem> items) async {
    final list = items.toList();
    if (list.isEmpty) return;
    await database.deleteTransactions({
      for (final item in list) item.transaction.id,
    });
    // 目录清不完不挡「删成功」：库已经没有这些账单了。
    unawaited(_deleteDirectories(list));
  }

  Future<void> _deleteDirectories(List<LedgerItem> items) async {
    for (final item in items) {
      try {
        await imageStorage.deleteTransactionDirectory(item.transaction.id);
      } catch (_) {}
    }
  }

  /// 只删图片，不动账单。
  ///
  /// 先改库再删文件：库失败时文件还在，账单打开仍看得到图。
  /// 文件删除失败会留下孤儿，和编辑页移除图片同一条补偿路径。
  Future<void> deleteImages(Iterable<TransactionImageEntry> images) async {
    final list = images.toList();
    if (list.isEmpty) return;
    await database.deleteImages({for (final image in list) image.id});
    for (final image in list) {
      await imageStorage.deleteFile(image.imagePath);
      await imageStorage.deleteFile(image.thumbnailPath);
    }
  }

  /// 把 [images] 里长边超过 [kRecompressMaxSide] 的账单原图重新压小。
  ///
  /// 账单和图都保留。只挑「长边确实超标」的压：已经小于目标的图再压一次
  /// 只会白掉画质，体积也省不下多少。库里 width 为 0 的是早期数据，尺寸
  /// 未知，一并尝试——[ImageStorage.recompress] 压不出更小的结果时会自己放弃。
  ///
  /// 缩略图不动：它本来就是 320px，占的是零头。
  ///
  /// 先落盘再写库：文件已经变小而库还写着旧体积，最坏是排序和统计偏大，
  /// 下次重压会修正；反过来库说压过了、文件其实没动，就再也不会被处理了。
  Future<RecompressResult> recompressImages(
    Iterable<TransactionImageEntry> images, {
    void Function(int done, int total)? onProgress,
  }) async {
    final targets = [
      for (final image in images)
        if (image.width == 0 ||
            image.width > kRecompressMaxSide ||
            image.height > kRecompressMaxSide)
          image,
    ];

    var compressed = 0;
    var done = 0;
    var freed = 0;
    onProgress?.call(0, targets.length);
    for (final image in targets) {
      final result = await imageStorage.recompress(
        relativePath: image.imagePath,
      );
      if (result != null) {
        await database.updateImageMetrics(
          id: image.id,
          sizeBytes: result.sizeBytes,
          width: result.width,
          height: result.height,
        );
        freed += image.sizeBytes - result.sizeBytes;
        compressed++;
      }
      done++;
      onProgress?.call(done, targets.length);
    }
    return RecompressResult(
      candidateCount: targets.length,
      compressedCount: compressed,
      freedBytes: freed < 0 ? 0 : freed,
    );
  }

  /// 把库里所有偏大的账单原图重新压小。图库按选中集合压缩走 [recompressImages]。
  Future<RecompressResult> recompressLargeImages({
    void Function(int done, int total)? onProgress,
  }) async {
    return recompressImages(
      await database.exportImages(),
      onProgress: onProgress,
    );
  }
}

/// 一次批量重压的结果。
///
/// [candidateCount] 和 [compressedCount] 分开报：挑中 40 张、真压小 12 张是
/// 正常结果（其余压完反而更大，被放弃了），只报一个数字会让用户以为出错。
class RecompressResult {
  const RecompressResult({
    required this.candidateCount,
    required this.compressedCount,
    required this.freedBytes,
  });

  final int candidateCount;
  final int compressedCount;
  final int freedBytes;
}
