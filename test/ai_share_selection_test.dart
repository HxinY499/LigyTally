import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_elements/flutter_ai_elements.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_message_share.dart';
import 'package:ligy_tally/features/ai/presentation/ai_chat_pane.dart';
import 'package:ligy_tally/features/ai/presentation/ai_share_bar.dart';
import 'package:ligy_tally/features/ai/presentation/zhima.dart';
import 'package:ligy_tally/shared/widgets/app_widgets.dart';

class _ScriptProvider implements LlmProvider {
  @override
  Stream<AiStreamEvent> send(
    AiConversation conversation, {
    List<ToolDefinition>? tools,
    AiRequestOptions? options,
  }) async* {
    yield const MessageStarted(
      messageId: 'assistant-1',
      role: AiRole.assistant,
    );
    yield const TextDelta(messageId: 'assistant-1', delta: '本月支出 ¥100.00。');
    yield const MessageFinished(
      messageId: 'assistant-1',
      reason: FinishReason.stop,
    );
  }
}

Widget _host(Widget home) {
  const config = AppearanceConfig.initial;
  final theme = buildMaterialTheme(Brightness.light, config);
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      FLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: theme.copyWith(
      extensions: [...theme.extensions.values, AiThemeExtension.fallback()],
    ),
    builder: (context, child) => FTheme(
      data: foruiThemeFor(Brightness.light, config),
      child: FToaster(child: child!),
    ),
    home: home,
  );
}

Widget _chatHost(UseChatController controller) {
  return _host(
    Scaffold(
      body: AppTopBar(
        title: 'AI 助手',
        body: AiChatPane(controller: controller),
      ),
    ),
  );
}

Future<void> _cacheAvatars(WidgetTester tester) async {
  await tester.pumpWidget(_host(const Scaffold()));
  final context = tester.element(find.byType(Scaffold));
  await tester.runAsync(
    () => Future.wait([
      for (final avatar in ZhimaAvatar.values)
        precacheImage(AssetImage(avatar.asset), context),
    ]),
  );
}

Future<Uint8List> _png(
  WidgetTester tester, {
  required int width,
  required int height,
  Color color = const Color(0xFF3D6B99),
}) async {
  late Uint8List bytes;
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = color,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height * 0.18),
      Paint()..color = const Color(0xFFE8EEF5),
    );
    final image = await recorder.endRecording().toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    bytes = data!.buffer.asUint8List();
  });
  return bytes;
}

Future<void> _pumpImages(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pumpAndSettle();
}

Future<void> _precachePhoto(WidgetTester tester, Uint8List bytes) async {
  await tester.pumpWidget(_host(const Scaffold()));
  final context = tester.element(find.byType(Scaffold));
  await tester.runAsync(() => precacheImage(MemoryImage(bytes), context));
}

UseChatController _chatWithPhoto(Uint8List photo) {
  return UseChatController(
    provider: _ScriptProvider(),
    initial: AiConversation(
      id: 'share-photo',
      messages: [
        AiMessage(
          id: 'u-photo',
          role: AiRole.user,
          parts: [
            FilePart(mediaType: 'image/png', bytes: photo, name: 'order.png'),
            const TextPart('这张订单截图帮我看一下'),
          ],
        ),
        AiMessage.text(
          id: 'a-photo',
          role: AiRole.assistant,
          text: '已记好一笔，老板：今天山姆会员商店，超市支出 ¥154.60。',
        ),
      ],
    ),
  );
}

void _mockShare(WidgetTester tester) {
  final messenger = tester.binding.defaultBinaryMessenger;
  const channel = MethodChannel('dev.fluttercommunity.plus/share');
  messenger.setMockMethodCallHandler(channel, (call) async => 'test');
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('分享长图里用户长图按缩略尺寸靠右展示，不撑满整行', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final photo = await _png(tester, width: 360, height: 1280);
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: AiSharePoster(
                messages: [
                  AiShareMessage(
                    id: 'u-photo',
                    user: AiMessage(
                      id: 'u-photo',
                      role: AiRole.user,
                      parts: [
                        FilePart(
                          mediaType: 'image/png',
                          bytes: photo,
                          name: 'order.png',
                        ),
                        const TextPart('这张订单截图帮我看一下'),
                      ],
                    ),
                  ),
                  const AiShareMessage(
                    id: 'a-photo',
                    answer: '已记好一笔，老板：今天山姆会员商店，超市支出 ¥154.60。',
                  ),
                ],
                cards: const {},
                broken: const {},
                onCardReady: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpImages(tester);

    final poster = tester.getRect(find.byType(AiSharePoster));
    final image = tester.getRect(
      find.byKey(const ValueKey('share-user-photo-0')),
    );
    expect(image.width, lessThanOrEqualTo(kShareUserPhotoMaxWidth + 0.5));
    expect(image.height, lessThanOrEqualTo(kShareUserPhotoMaxHeight + 0.5));
    expect(image.width, lessThan(poster.width * 0.7));
    expect(image.right, closeTo(poster.right - 16, 1.5));
    expect(find.text('这张订单截图帮我看一下'), findsOneWidget);
    expect(find.textContaining('已记好一笔'), findsOneWidget);
    expect(tester.getSize(find.byType(AiSharePoster)).height, lessThan(560));
  });

  testWidgets('分享长图里多张用户图片按紧凑格子靠右排列', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final first = await _png(tester, width: 120, height: 200);
    final second = await _png(
      tester,
      width: 200,
      height: 120,
      color: const Color(0xFF8A5A2B),
    );
    final third = await _png(
      tester,
      width: 160,
      height: 160,
      color: const Color(0xFF2F6F4E),
    );
    await tester.pumpWidget(
      _host(
        Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: AiSharePoster(
                messages: [
                  AiShareMessage(
                    id: 'u-photos',
                    user: AiMessage(
                      id: 'u-photos',
                      role: AiRole.user,
                      parts: [
                        FilePart(
                          mediaType: 'image/png',
                          bytes: first,
                          name: 'a.png',
                        ),
                        FilePart(
                          mediaType: 'image/png',
                          bytes: second,
                          name: 'b.png',
                        ),
                        FilePart(
                          mediaType: 'image/png',
                          bytes: third,
                          name: 'c.png',
                        ),
                      ],
                    ),
                  ),
                ],
                cards: const {},
                broken: const {},
                onCardReady: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpImages(tester);

    final poster = tester.getRect(find.byType(AiSharePoster));
    final photos = [
      tester.getRect(find.byKey(const ValueKey('share-user-photo-0'))),
      tester.getRect(find.byKey(const ValueKey('share-user-photo-1'))),
      tester.getRect(find.byKey(const ValueKey('share-user-photo-2'))),
    ];
    for (final photo in photos) {
      expect(photo.width, closeTo(photos.first.width, 0.5));
      expect(photo.height, closeTo(photo.width, 0.5));
      expect(photo.width, lessThan(kShareUserPhotoMaxWidth / 2 + 1));
    }
    expect(photos[1].left, greaterThan(photos[0].right));
    expect(photos[2].top, greaterThan(photos[0].bottom));
    expect(photos[1].right, closeTo(poster.right - 16, 1.5));
  });

  testWidgets('只勾选芝麻回复时，分享长图和文本都不带出用户消息', (tester) async {
    await _cacheAvatars(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _mockShare(tester);

    final photo = await _png(tester, width: 360, height: 1280);
    await _precachePhoto(tester, photo);
    final chat = _chatWithPhoto(photo);
    addTearDown(chat.dispose);
    await tester.pumpWidget(_chatHost(chat));
    await _pumpImages(tester);

    await tester.tap(find.byTooltip('分享'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);

    String? text;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        text = call.arguments['text'] as String?;
        return 'test';
      },
    );
    await tester.tap(find.text('文本'));
    await tester.pumpAndSettle();
    expect(text, '芝麻\n已记好一笔，老板：今天山姆会员商店，超市支出 ¥154.60。');
    expect(text, isNot(contains('这张订单截图帮我看一下')));

    await tester.tap(find.text('图片'));
    await tester.pump();
    final poster = find.byType(AiSharePoster);
    expect(poster, findsOneWidget);
    expect(find.descendant(of: poster, matching: find.text('我')), findsNothing);
    expect(
      find.descendant(of: poster, matching: find.byType(AiShareUserPhotos)),
      findsNothing,
    );
    expect(
      find.descendant(of: poster, matching: find.textContaining('已记好一笔')),
      findsOneWidget,
    );
  });

  testWidgets('只勾选用户消息时，分享内容不带出芝麻回复', (tester) async {
    await _cacheAvatars(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? text;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        text = call.arguments['text'] as String?;
        return 'test';
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        null,
      ),
    );

    final photo = await _png(tester, width: 360, height: 1280);
    await _precachePhoto(tester, photo);
    final chat = _chatWithPhoto(photo);
    addTearDown(chat.dispose);
    await tester.pumpWidget(_chatHost(chat));
    await _pumpImages(tester);

    await tester.longPress(find.text('这张订单截图帮我看一下'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);

    await tester.tap(find.text('文本'));
    await tester.pumpAndSettle();
    expect(text, '我\n[1 张图片]\n这张订单截图帮我看一下');
    expect(text, isNot(contains('芝麻')));

    await tester.tap(find.text('图片'));
    await tester.pump();
    final poster = find.byType(AiSharePoster);
    expect(
      find.descendant(of: poster, matching: find.text('我')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: poster, matching: find.byType(AiShareUserPhotos)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: poster, matching: find.textContaining('已记好一笔')),
      findsNothing,
    );
    expect(
      find.descendant(of: poster, matching: find.text('芝麻')),
      findsNothing,
    );
  });

  testWidgets('用户消息和芝麻回复可以自由混选，导出仍按原顺序', (tester) async {
    await _cacheAvatars(tester);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? text;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        text = call.arguments['text'] as String?;
        return 'test';
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        null,
      ),
    );

    final chat = UseChatController(
      provider: _ScriptProvider(),
      initial: AiConversation(
        id: 'share-mix',
        messages: [
          AiMessage.text(id: 'u1', role: AiRole.user, text: '上个月呢'),
          AiMessage.text(id: 'a1', role: AiRole.assistant, text: '交通最多。'),
          AiMessage.text(id: 'u2', role: AiRole.user, text: '这个月呢'),
          AiMessage.text(id: 'a2', role: AiRole.assistant, text: '餐饮最多。'),
        ],
      ),
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(_chatHost(chat));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('分享').first);
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('上个月呢')));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('交通最多。')));
    await tester.pumpAndSettle();
    expect(find.text('已选 3'), findsOneWidget);

    await tester.tap(find.text('文本'));
    await tester.pumpAndSettle();
    expect(text, '我\n上个月呢\n\n芝麻\n交通最多。\n\n芝麻\n餐饮最多。');

    await tester.tapAt(tester.getCenter(find.text('交通最多。')));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('这个月呢')));
    await tester.pumpAndSettle();
    expect(find.text('已选 3'), findsOneWidget);
    await tester.tap(find.text('文本'));
    await tester.pumpAndSettle();
    expect(text, '我\n上个月呢\n\n我\n这个月呢\n\n芝麻\n餐饮最多。');
  });
}
