# Ligy Tally

Android-first 的本地轻量记账应用，使用 Flutter、Riverpod、Drift 和 SQLite 构建。

## 下载 Android 安装包

- [当前版本 APK](https://ligy-tally-releases.oss-cn-hangzhou.aliyuncs.com/LigyTally-latest.apk)

已安装用户打开应用即可检查更新。覆盖安装新版本会保留数据；卸载应用会删除本地账单和图片。
在安卓系统中允许浏览器或文件管理器安装未知应用后，打开 APK 即可安装。

## 当前能力

- 收入、支出新增、编辑和删除
- 月度明细、类型筛选和备注/分类搜索
- 日、周、月、年和自定义时间范围统计
- 收支趋势和分类排行
- 通用两级分类、自定义分类、删除与停用
- 分类配置 JSON 导入和导出
- 每笔账单最多五张本地图片
- 包含图片的完整备份、可选密码和覆盖恢复
- 可选 AI 助手：自配模型服务 API Key，支持图片记账、分页查询、批量记账与修改、重新分类和消费解读
- AI 对话支持本地多会话：新建、切换、删除，旧单会话自动迁移
- 账单默认本地存储，无账号；AI 是可选功能，请求直接发往所选模型服务，不经过自建服务端

## 运行

```bash
flutter pub get
dart run build_runner build
flutter emulators --launch Ligy_Pixel_8_API_36
flutter run -d emulator-5554
```

## 检查

```bash
dart format lib test
flutter analyze
flutter test
flutter build apk --debug
```

## 构建 Android Release

简要发布步骤见：[发布流程.md](发布流程.md)。

正式 APK 使用长期发布签名。密钥、密码和混淆符号放在私有 OSS 桶
`ligy-tally-release-kit`，构建脚本运行时取用，用完删除。

```bash
./scripts/build_release.sh
```

输出位置：

```text
dist/LigyTally-<version>.apk
dist/LigyTally-<version>.apk.sha256
oss://ligy-tally-release-kit/symbols/<version>/
```

Debug APK 输出位置：

```text
build/app/outputs/flutter-apk/app-debug.apk
```

## 数据

账单和分类保存在应用私有 SQLite 数据库中，图片保存在应用私有 `media` 目录。备份文件扩展名为 `.ligytally`，迁移采用全量覆盖恢复，不提供多设备同步或数据合并。

AI 功能需要自行配置所选模型服务的 API Key。密钥保存在本机安全存储中。对话和记忆保存在本机，不进入账单备份。
推荐问题和统计页的消费洞察摘要在本地生成。发送问题时，当前会话历史、主动发送的图片、分类、记忆和所需的账单信息（可能包含备注和地点名称）会直接发往所选模型服务。完整说明见应用内「隐私与备案」。

从 Android 系统分享 1 至 4 张图片到里格账，可在独立会话中直接识别记账。请选用支持图片的模型。默认点「识别记账」发送，也可在 AI 设置中开启「分享后自动识别」。账单写入前可核对和调整。

## 已知事项

当前 `flutter_image_compress_common` 和 `share_plus` 仍会触发 Flutter 关于旧 Kotlin Gradle Plugin 接入方式的前瞻警告。当前 Flutter 3.44.9 / AGP 9 构建正常，后续升级 Flutter 前应先检查这两个插件的兼容版本。
