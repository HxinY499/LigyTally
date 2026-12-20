import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;

import '../../../core/platform/open_url.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_widgets.dart';
import '../application/ai_settings.dart';
import 'ai_platform_logo.dart';

/// 每次只编辑一个平台。已保存的 Key 仅用于测试，不回填到输入框。
class AiKeySheet extends StatefulWidget {
  const AiKeySheet({
    super.key,
    required this.spec,
    required this.settings,
    required this.onSave,
    required this.onClear,
  });

  final AiPlatformSpec spec;
  final AiSettings settings;
  final Future<bool> Function(String key) onSave;
  final Future<bool> Function() onClear;

  @override
  State<AiKeySheet> createState() => _AiKeySheetState();
}

class _AiKeySheetState extends State<AiKeySheet> {
  String _typed = '';
  bool _testing = false;
  bool _saving = false;
  String? _feedback;
  bool _success = false;

  AiPlatformSpec get _spec => widget.spec;
  bool get _configured => widget.settings.hasKeyFor(_spec.id);
  bool get _busy => _testing || _saving;

  Future<void> _test() async {
    final typed = _typed;
    final key = typed.isEmpty ? widget.settings.keyFor(_spec.id) : typed;
    if (key == null || _busy) return;
    setState(() {
      _testing = true;
      _feedback = null;
    });
    final result = await _probe(_spec, key);
    if (!mounted) return;
    setState(() {
      _testing = false;
      // 等待请求期间修改了输入，旧的测试结果不再适用。
      if (typed != _typed) return;
      _feedback = result.message;
      _success = result.success;
    });
  }

  Future<void> _apply({bool clear = false}) async {
    if (_busy) return;
    final key = _typed;
    if (clear) {
      FocusScope.of(context).unfocus();
      final confirmed = await showAppConfirmDialog(
        context,
        message: '清除 ${_spec.label} Key 后，这个平台的模型不再可选。账单数据不受影响。',
        confirmLabel: '清除 Key',
      );
      if (!mounted || !confirmed) return;
    } else if (key.isEmpty) {
      return;
    }
    setState(() {
      _saving = true;
      _feedback = null;
    });
    final saved = await (clear ? widget.onClear() : widget.onSave(key));
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    if (saved) {
      Navigator.pop(context, clear ? 'Key 已清除' : '${_spec.label} Key 已保存');
      return;
    }
    setState(() {
      _saving = false;
      _success = false;
      _feedback = clear ? '清除失败，请重试' : '保存失败，请重试';
    });
  }

  Future<void> _openKeyPage() async {
    final ok = await openExternalUrl(_spec.keyPageUrl);
    if (!ok && mounted) {
      setState(() {
        _success = false;
        _feedback = '无法打开网页';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final feedbackColor = _success ? colors.success : colors.danger;
    final hasInput = _typed.isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        color: colors.surface,
        shape: context.radii.sheetTopShape,
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    AiPlatformLogo(_spec.id, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _spec.label,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                      ),
                    ),
                    AppHeaderAction(
                      tooltip: '关闭',
                      icon: FLucideIcons.x,
                      onTap: _saving ? null : () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _configured
                            ? '当前 Key  ${widget.settings.maskedKeyFor(_spec.id)}'
                            : 'API Key',
                        style: TextStyle(fontSize: 14, color: colors.muted),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _openKeyPage,
                      iconAlignment: IconAlignment.end,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: colors.action,
                      ),
                      label: const Text('申请 Key'),
                      icon: const Icon(FLucideIcons.externalLink, size: 14),
                    ),
                  ],
                ),
                AppTextField(
                  onChange: (value) {
                    final trimmed = value.trim();
                    if (_typed == trimmed) return;
                    setState(() {
                      _typed = trimmed;
                      _feedback = null;
                    });
                  },
                  autofocus: !_configured,
                  hint: _configured ? '粘贴新 API Key 以替换' : '粘贴 API Key',
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      _feedback == null
                          ? FLucideIcons.shieldCheck
                          : _success
                          ? FLucideIcons.circleCheck
                          : FLucideIcons.circleAlert,
                      color: _feedback == null ? colors.muted : feedbackColor,
                      size: 15,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _feedback ?? 'API Key 仅在本机加密保存',
                          style: TextStyle(
                            fontSize: 13,
                            color: _feedback == null
                                ? colors.muted
                                : feedbackColor,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        variant: AppButtonVariant.outline,
                        onPress: _busy || (!hasInput && !_configured)
                            ? null
                            : _test,
                        child: Text(_testing ? '测试中…' : '测试连接'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: AppButton(
                        onPress: _busy || !hasInput ? null : () => _apply(),
                        child: Text(
                          _saving
                              ? '处理中…'
                              : _configured
                              ? '更新 Key'
                              : '保存',
                        ),
                      ),
                    ),
                  ],
                ),
                if (_configured) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : () => _apply(clear: true),
                    style: TextButton.styleFrom(foregroundColor: colors.danger),
                    child: const Text('清除 Key'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// 仅请求各平台的连通性检查接口，无需发起对话。
Future<({bool success, String message})> _probe(
  AiPlatformSpec spec,
  String key,
) async {
  try {
    final response = await http
        .get(
          Uri.parse(spec.probeUrl),
          headers: {'Authorization': 'Bearer $key'},
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 200) {
      if (spec.id == AiPlatform.deepseek) {
        try {
          final body = jsonDecode(response.body);
          if (body is Map && body['is_available'] == false) {
            return (success: false, message: 'Key 有效，但账户当前不可用');
          }
        } on FormatException {
          // 余额接口的正文解析失败不影响连通性判断。
        }
      }
      return (success: true, message: '连接成功，Key 可用');
    }
    final message = switch (response.statusCode) {
      401 => 'Key 无效，请检查是否复制完整',
      402 => '${spec.label} 余额不足，请先充值',
      429 => '请求过于频繁，请稍后再试',
      _ => '连接失败（HTTP ${response.statusCode}）',
    };
    return (success: false, message: message);
  } on Object {
    return (success: false, message: '连接失败，请检查网络后重试');
  }
}
