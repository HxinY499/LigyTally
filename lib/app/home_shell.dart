import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:image_picker/image_picker.dart';

import '../core/appearance/appearance.dart';
import '../core/preferences/quick_tally_mode.dart';
import '../core/summary/summary_notification_sync.dart';
import '../core/theme/app_motion.dart';
import '../core/theme/app_theme.dart';
import '../features/ai/application/ai_entry.dart';
import '../features/ai/presentation/ai_chat_images.dart';
import '../features/ai/presentation/ai_chat_screen.dart';
import '../features/ai/presentation/zhima.dart';
import '../features/ledger/application/providers.dart';
import '../features/ledger/presentation/ledger_screen.dart';
import '../features/ledger/presentation/template_sheet.dart';
import '../features/ledger/presentation/transaction_editor.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/statistics/presentation/statistics_screen.dart';
import '../shared/widgets/app_widgets.dart';

/// 四个主页面 + 贴底固定导航栏。
///
/// 换 IndexedStack 为 PageView：左右滑动即可切页，与底部导航双向同步。
/// 「记一笔」是居中悬浮的主按钮（FAB），落在导航栏上方：
/// 居中比右下角更适合单手（尤其左手）拇指够到。只在明细出现，
/// 统计 / 芝麻 / 设置都不该被它挡住。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with WidgetsBindingObserver {
  static const _tabLedger = 0;
  static const _tabAi = 2;
  static const _tabSettings = 3;

  final PageController _controller = PageController();
  int _index = 0;
  AiEntry? _entry;
  late final AiTabNavigation _navigation;

  void _openAi(AiEntry entry) {
    // 只处理明确的外部入口。普通切页保留会话和未发出的草稿。
    final home = ModalRoute.of(context);
    Navigator.of(context).popUntil((route) => route == home);
    setState(() => _entry = entry);
    _jumpTo(_tabAi);
  }

  static const _shares = MethodChannel('com.ligy.ligy_tally/image_shares');
  bool _takingShare = false;
  bool _sharePending = false;

  Future<void> _start() async {
    _shares.setMethodCallHandler((call) async {
      if (call.method == 'available') await _takeShares();
    });
    final shared = await _takeShares();
    if (mounted && !shared) await _openLaunchPageIfNeeded();
  }

  /// 冷启动优先处理分享；运行中收到的新分享也只消费一次。
  Future<bool> _takeShares() async {
    if (_takingShare) {
      _sharePending = true;
      return true;
    }
    _takingShare = true;
    var handled = false;
    var openedShare = false;
    try {
      do {
        _sharePending = false;
        final paths = await _shares.invokeListMethod<String>('take');
        if (paths == null) continue;
        handled = true;
        _sharePending = true;
        try {
          if (!mounted) return true;
          final images = await prepareChatImages(
            context,
            paths.map(XFile.new).toList(),
          );
          if (!mounted || images.length != paths.length || images.isEmpty) {
            continue;
          }
          final entry = AiEntry.shared(images);
          if (!openedShare && ModalRoute.of(context)?.isCurrent == true) {
            openedShare = true;
            _openAi(entry);
          } else {
            // 系统分享可能打断编辑、确认弹窗或前一批分享，保留原页面。
            unawaited(
              Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => AiChatScreen(entry: entry)),
              ),
            );
          }
        } finally {
          for (final path in paths) {
            try {
              await File(path).delete();
            } on FileSystemException {
              // 系统可能已清除缓存。
            }
          }
        }
      } while (mounted && _sharePending);
    } on MissingPluginException {
      // 非 Android 环境没有系统分享入口。
    } on Object catch (error) {
      handled = true;
      if (mounted) {
        showAppToast(
          context,
          level: AppToastLevel.error,
          message: error is PlatformException
              ? error.message ?? '无法读取图片'
              : '图片处理失败，请重新分享',
        );
      }
    } finally {
      _takingShare = false;
    }
    return handled;
  }

  @override
  void initState() {
    super.initState();
    _navigation = ref.read(aiTabNavigationProvider)..open = _openAi;
    WidgetsBinding.instance.addObserver(this);
    // 等首帧挂上 Navigator 再读偏好，按偏好打开记账页或切换到 AI 标签。
    // 只在本次挂载走一次，设置里改选项不会立刻弹页。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_start());
      unawaited(ref.read(summaryNotificationSyncProvider).start());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(summaryNotificationSyncProvider).onResumed();
    }
  }

  Future<void> _openLaunchPageIfNeeded() async {
    await ref.read(launchPageProvider.notifier).ready;
    if (!mounted) return;
    switch (ref.read(launchPageProvider)) {
      case LaunchPage.home:
        return;
      case LaunchPage.tally:
        await _addTransaction();
      case LaunchPage.ai:
        _jumpTo(_tabAi);
    }
  }

  @override
  void dispose() {
    _navigation.open = null;
    _shares.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _addTransaction() async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const TransactionEditor()));
  }

  void _jumpTo(int value) {
    if (value == _index) return;
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _index = value);
    // 点击底部导航直接跳转，不走滚动动画；滑动切换仍保留 PageView 的滑动动画。
    _controller.jumpToPage(value);
  }

  @override
  Widget build(BuildContext context) {
    final floating = ref.watch(navBarStyleProvider) == NavBarStyle.floating;
    final selecting = ref.watch(ledgerSelectingProvider);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final pages = PageView(
      controller: _controller,
      onPageChanged: (value) {
        if (_index == value) return;
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _index = value);
      },
      physics: const ClampingScrollPhysics(),
      children: [
        _KeptTab(child: LedgerScreen(active: _index == _tabLedger)),
        const _KeptTab(child: StatisticsScreen()),
        _KeptTab(
          child: AiChatScreen(
            key: ObjectKey(_entry),
            entry: _entry,
            active: _index == _tabAi,
          ),
        ),
        SettingsScreen(active: _index == _tabSettings),
      ],
    );
    return PopScope(
      canPop: _index != _tabAi,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _index == _tabAi) _jumpTo(_tabLedger);
      },
      child: Scaffold(
        // 悬浮档要的是内容真的从胶囊底下穿过去，而不是给它留一条空带子——
        // 留白的方案看起来就是「一条底栏，只是形状改成了胶囊」。
        extendBody: floating,
        // 内容穿过去之后，四个一级页必须知道底部有多少高度被盖住了，否则
        // 最后一张卡会压在胶囊下面。
        //
        // 走 MediaQuery 的 padding 而不是从这里往下传一个数：贴底档下 Scaffold
        // 自己就会把底部安全区从 body 的 MediaQuery 里摘掉（那块留白由底栏自己
        // 吃），于是页面侧只要一律加上 `paddingOf(context).bottom`，两档就都对了，
        // 不需要在页面里判断当前是哪一档。
        body: Builder(
          builder: (context) {
            final media = MediaQuery.of(context);
            // extendBody 会把底栏高度写进 padding。输入框仅需避让一次；
            // 键盘打开时 Scaffold 已经将可用空间缩到键盘上方。
            final bottom = !floating
                ? media.padding.bottom
                : _index == _tabAi
                ? (keyboardOpen
                      ? 0.0
                      : safeBottom + _BottomNavBar.floatingOverlap)
                : media.padding.bottom + _BottomNavBar.floatingOverlap;
            return MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(bottom: bottom),
              ),
              child: pages,
            );
          },
        ),
        // 记一笔：居中悬浮在导航栏上方，只在明细出现。
        // AI 的输入框不能被离场中的按钮挡住。
        // 用 centerFloat 而非 centerDocked：docked 会让 FAB 半嵌进栏里，
        // 四个 tab 时正好压在统计和 AI 的交界上，嵌进去两边都难受。
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
        floatingActionButton: AnimatedSwitcher(
          duration: _index == _tabAi
              ? Duration.zero
              : context.motion(const Duration(milliseconds: 200)),
          transitionBuilder: (child, animation) =>
              ScaleTransition(scale: animation, child: child),
          child: _index == _tabLedger && !selecting
              ? _AddDock(
                  key: const ValueKey('add'),
                  onAdd: _addTransaction,
                  onTemplates: () => showTemplateSheet(context),
                )
              : const SizedBox.shrink(key: ValueKey('none')),
        ),
        bottomNavigationBar: _BottomNavBar(
          index: _index,
          onChange: _jumpTo,
          floating: floating,
        ),
      ),
    );
  }
}

/// 只在第一次到达时构建，跨过相邻页也不销毁会话、月份或滚动位置。
class _KeptTab extends StatefulWidget {
  const _KeptTab({required this.child});
  final Widget child;

  @override
  State<_KeptTab> createState() => _KeptTabState();
}

class _KeptTabState extends State<_KeptTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// 分体记账按钮：一条细线划分记账与模板，两个入口各自响应按压。
class _AddDock extends StatelessWidget {
  const _AddDock({super.key, required this.onAdd, required this.onTemplates});

  final VoidCallback onAdd;
  final VoidCallback onTemplates;

  static const _height = 52.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = colors.onAction;
    final splash = foreground.withValues(alpha: 0.16);
    final highlight = foreground.withValues(alpha: 0.08);
    return Material(
      color: colors.action,
      shape: const StadiumBorder(),
      elevation: 2,
      shadowColor: Theme.of(context).shadowColor.withValues(alpha: 0.22),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: _height,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              label: '记一笔',
              excludeSemantics: true,
              child: InkWell(
                onTap: onAdd,
                splashColor: splash,
                highlightColor: highlight,
                child: Container(
                  height: _height,
                  padding: const EdgeInsets.only(left: 18, right: 16),
                  child: Row(
                    children: [
                      Icon(FLucideIcons.plus, size: 20, color: foreground),
                      const SizedBox(width: 6),
                      Text(
                        '记一笔',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: foreground,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 1,
              height: 18,
              child: ColoredBox(color: foreground.withValues(alpha: 0.26)),
            ),
            Tooltip(
              message: '模板记账',
              child: InkWell(
                onTap: onTemplates,
                splashColor: splash,
                highlightColor: highlight,
                child: SizedBox.square(
                  dimension: _height,
                  child: Icon(
                    FLucideIcons.layoutTemplate,
                    size: 18,
                    color: foreground,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 底部导航栏：四个 tab 均分宽度。
///
/// 选中态不做底色块——只靠图标/文字变品牌蓝 + 图标弹入来表达。
/// AI 的图标是彩色芝麻，不染色；选中与否交给文字颜色和同一套弹入。
///
/// 两种形态（见 [NavBarStyle]）共用同一个 [Row]，区别只在外壳：
/// - 贴底：铺满 + 一道极淡顶线，安全区留白吃在栏内；
/// - 悬浮：四周留白的胶囊 + 阴影，内容从它底下穿过去。
///
/// 悬浮档必须配 `Scaffold.extendBody`。只给胶囊加一圈外边距是不够的：
/// 那圈留白会露出 Scaffold 的底色，看起来仍然是「一条完整的底栏，
/// 只是里面画了个胶囊」——留白和栏在观感上是一回事。真正让人觉得它浮着的，
/// 是能看见内容在它旁边和底下继续流动。
class _BottomNavBar extends StatefulWidget {
  const _BottomNavBar({
    required this.index,
    required this.onChange,
    required this.floating,
  });

  final int index;
  final ValueChanged<int> onChange;
  final bool floating;

  /// 线标边长。芝麻不走这个尺寸：PNG 四周的留白会让它比旁边瘦一圈。
  static const _glyphSize = 20.0;

  /// 四个 tab 共用的图标槽高度，芝麻按这个边长画。
  ///
  /// 槽比线标高，文字才落在同一条基线上，栏高也不会被某一格单独撑开。
  /// [ZhimaEntryIcon.inlineSize] 补上留白之后，和 20 的线标看起来齐平。
  static const _iconSlot = ZhimaEntryIcon.inlineSize;

  static const _labelGap = 4.0;

  static const _items = <({IconData? icon, String label})>[
    (icon: FLucideIcons.receiptText, label: '明细'),
    (icon: FLucideIcons.chartPie, label: '统计'),
    (icon: null, label: '芝麻'),
    (icon: FLucideIcons.settings2, label: '设置'),
  ];

  /// 贴底档的内容区高度（不含系统安全区）。
  static const _barHeight = 58.0;

  /// 悬浮档的胶囊高度。比贴底档矮一档：它已经靠阴影和留白分层了，
  /// 不需要再靠高度撑存在感，矮一点还能把留白的成本抵掉一半。
  static const _floatHeight = 54.0;

  /// 胶囊左右留白，与一级页内容的 gutter 同源。
  static const _floatSideInset = 16.0;

  /// 胶囊离屏幕下沿的距离：太小不像浮着，太大又白吃掉一截内容。
  static const _floatBottomInset = 10.0;

  /// 悬浮档下这条栏盖住的内容高度（不含系统安全区）。
  ///
  /// 一级页靠它撑出底部留白，否则最后一张卡会压在胶囊下面。
  static const floatingOverlap = _floatHeight + _floatBottomInset;

  @override
  State<_BottomNavBar> createState() => _BottomNavBarState();
}

class _BottomNavBarState extends State<_BottomNavBar> {
  /// 切 tab、重绘、贴底/悬浮互换都不重抽。外壳一换，子树可能被卸掉再挂上，
  /// 头像记在栏上，下面的 key 再把同一行留在树上，避免空一帧。
  final ZhimaAvatar _avatar = ZhimaAvatar.random();
  final GlobalKey _tabsKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final index = widget.index;
    final row = KeyedSubtree(
      key: _tabsKey,
      child: Row(
        children: [
          for (var i = 0; i < _BottomNavBar._items.length; i++)
            Expanded(child: _tab(i, index)),
        ],
      ),
    );

    if (widget.floating) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          _BottomNavBar._floatSideInset,
          0,
          _BottomNavBar._floatSideInset,
          _BottomNavBar._floatBottomInset + bottomInset,
        ),
        child: Container(
          height: _BottomNavBar._floatHeight,
          decoration: BoxDecoration(
            color: colors.surface,
            // 胶囊：半径 = 高度一半，不跟全局圆角档位走。选「直角」时把
            // 悬浮栏压成方块，那不是圆角设置该管的事（见 AppRadius 文档）。
            borderRadius: BorderRadius.circular(_BottomNavBar._floatHeight / 2),
            border: Border.all(color: colors.lineSoft),
            // 沿用卡片阴影而不是另调一份：悬浮栏和内容卡是同一个「浮起来的
            // 白面」，浮在不同高度会让人以为它们不是一套东西。
            boxShadow: colors.shadowCard,
          ),
          clipBehavior: Clip.antiAlias,
          child: row,
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.lineSoft)),
      ),
      child: SizedBox(
        height: _BottomNavBar._barHeight + bottomInset,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: row,
        ),
      ),
    );
  }

  Widget _tab(int i, int index) {
    final item = _BottomNavBar._items[i];
    final selected = index == i;
    void onTap() => widget.onChange(i);
    final icon = item.icon;
    if (icon == null) {
      return _NavItem.mark(
        mark: ZhimaEntryIcon(avatar: _avatar, size: _BottomNavBar._iconSlot),
        label: item.label,
        selected: selected,
        onTap: onTap,
      );
    }
    return _NavItem(
      icon: icon,
      label: item.label,
      selected: selected,
      onTap: onTap,
    );
  }
}

/// 单个 tab：图标在上、小字在下。
///
/// 图标常态就是正常大小（1.0）；**只在被激活的那一刻**播一次脉冲——
/// 先快速压到 [_dip] 再弹回 1.0（[Curves.easeOutBack]带一点超调）。
/// 缩放只作用在图标上，文字仅跟随颜色渐变。
///
/// [mark] 是彩色芝麻。四个 tab 的图标都放进同一高度的槽里，文字基线才对齐。
class _NavItem extends StatefulWidget {
  const _NavItem({
    required IconData this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  }) : mark = null;

  const _NavItem.mark({
    required Widget this.mark,
    required this.label,
    required this.selected,
    required this.onTap,
  }) : icon = null;

  final IconData? icon;
  final Widget? mark;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem>
    with SingleTickerProviderStateMixin {
  /// 下压到的最小倍率：再小图标就像「闪没了」，不像被按下去。
  static const _dip = 0.88;

  static const _pulseDuration = Duration(milliseconds: 280);

  late final AnimationController _pulse = AnimationController(
    duration: _pulseDuration,
    vsync: this,
  );

  /// 控制器停在 0 时序列给出 1.0，所以静止态天然是正常大小，无需额外分支。
  /// 下压占 30% 时长（要快，才有「被按了一下」的因果感），回弹占 70%。
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: _dip,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
      weight: 30,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: _dip,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 70,
    ),
  ]).animate(_pulse);

  @override
  void didUpdateWidget(_NavItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只在「未选中 → 选中」的瞬间播；取消选中不播，
    // 否则切页时旧 tab 也会跟着抖一下。
    if (widget.selected && !oldWidget.selected) {
      // 时长在这里而不是在 build 里定：`forward()` 会把当时的 duration 抄进
      // 一条 simulation，之后再改字段影响不到已经跑起来的这一次。
      // 动效关闭档下这里是 Duration.zero，控制器直接落到终点，不需要分支。
      _pulse.duration = context.motion(_pulseDuration);
      _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final icon = widget.icon;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: TweenAnimationBuilder<Color?>(
        duration: context.motion(const Duration(milliseconds: 220)),
        curve: Curves.easeOutCubic,
        tween: ColorTween(end: widget.selected ? colors.action : colors.muted),
        builder: (context, color, stableMark) => Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: _BottomNavBar._iconSlot,
              child: Center(
                // 脉冲只包图标：每一帧都不去重建下面的文字。
                child: AnimatedBuilder(
                  animation: _scale,
                  builder: (context, child) =>
                      Transform.scale(scale: _scale.value, child: child),
                  child:
                      stableMark ??
                      Icon(icon!, size: _BottomNavBar._glyphSize, color: color),
                ),
              ),
            ),
            const SizedBox(height: _BottomNavBar._labelGap),
            Text(
              widget.label,
              style: TextStyle(
                color: color,
                fontSize: 11,
                height: 1.1,
                // 小字用常规字重，灰色粗体会发脏；选中态靠颜色区分即可。
                fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
        child: widget.mark,
      ),
    );
  }
}
