import 'package:flutter/material.dart';
import 'package:flutter_ai_tools/flutter_ai_tools.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:ligy_tally/core/appearance/appearance.dart';
import 'package:ligy_tally/core/theme/app_theme.dart';
import 'package:ligy_tally/features/ai/application/ai_memory.dart';
import 'package:ligy_tally/features/ai/application/ai_memory_tool.dart';
import 'package:ligy_tally/features/ai/application/ai_settings.dart';
import 'package:ligy_tally/features/ai/data/ai_memory_store.dart';
import 'package:ligy_tally/features/ai/data/deepseek_key_store.dart';
import 'package:ligy_tally/features/ai/presentation/ai_settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyKeyStore extends DeepSeekKeyStore {
  @override
  Future<String?> readFor(AiPlatform platform) async => null;

  @override
  Future<void> writeFor(AiPlatform platform, String value) async {}

  @override
  Future<void> clearFor(AiPlatform platform) async {}
}

Widget _host(Widget home) {
  const config = AppearanceConfig.initial;
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      FLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildMaterialTheme(Brightness.light, config),
    builder: (context, child) =>
        FTheme(data: foruiThemeFor(Brightness.light, config), child: child!),
    home: home,
  );
}

void main() {
  test('替换一行时其他行和 id 不动，删掉的序号不回收', () async {
    SharedPreferences.setMockInitialValues({});
    final store = AiMemoryStore();
    final added = await store.apply([
      const AddMemory('奶茶记到餐饮'),
      const AddMemory('回答先给结论'),
    ]);
    expect(added.lines.map((line) => line.id), ['m1', 'm2']);
    expect(added.paragraph, '奶茶记到餐饮。回答先给结论。');
    expect(added.promptBlock, contains('之后以 update_memory 的返回为准'));

    final replaced = await store.apply([
      const ReplaceMemory(id: 'm1', text: '奶茶记到饮品。'),
    ]);
    expect(replaced.lines[0].text, '奶茶记到饮品');
    expect(replaced.lines[1].id, 'm2');

    final deleted = await store.apply([const DeleteMemory('m1')]);
    expect(deleted.lines.single.id, 'm2');
    final again = await store.apply([const AddMemory('报销不计入个人支出')]);
    expect(again.lines.last.id, 'm3');
  });

  test('id 不存在时不改记忆，并带回当前全部行', () async {
    SharedPreferences.setMockInitialValues({});
    final store = AiMemoryStore();
    await store.apply([const AddMemory('回答先给结论')]);
    final registry = ToolRegistry([memoryUpdateTool(store)]);
    final result = await registry.run(
      const ToolCallPart(
        toolCallId: 'c1',
        toolName: 'update_memory',
        args: {
          'desc': '改掉不存在的记忆',
          'ops': [
            {'op': 'replace', 'id': 'm9', 'text': '回答详细一点'},
          ],
        },
      ),
    );

    final body = result.result as Map;
    expect(result.isError, isFalse);
    expect(body['ok'], isFalse);
    expect(body['error'], '没有 m9 这一行');
    expect(body['lines'], [
      {'id': 'm1', 'text': '回答先给结论'},
    ]);
    expect((await store.read()).lines.single.text, '回答先给结论');
  });

  testWidgets('设置里的记忆是一段只读的话', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await AiMemoryStore().apply([
      const AddMemory('奶茶记到餐饮'),
      const AddMemory('回答先给结论'),
    ]);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deepSeekKeyStoreProvider.overrideWithValue(_EmptyKeyStore()),
        ],
        child: _host(const AiSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    const paragraph = '奶茶记到餐饮。回答先给结论。';
    expect(find.text('记忆'), findsOneWidget);
    expect(find.text(paragraph), findsOneWidget);
    expect(find.widgetWithText(TextField, paragraph), findsNothing);
  });
}
