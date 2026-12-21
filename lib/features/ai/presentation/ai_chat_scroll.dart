import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A reversed list follows at zero automatically. When reading older text,
/// compensate for the measured growth of the reply below it during layout.
/// The list's estimated max extent also changes when old rows are recycled,
/// so it cannot be used to determine how much the reply grew.
class AiChatScrollController extends ScrollController {
  AiChatScrollController() : super(keepScrollOffset: false);

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ChatPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    keepScrollOffset: false,
  );
}

class _ChatPosition extends ScrollPositionWithSingleContext {
  _ChatPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required super.keepScrollOffset,
  });

  double growth = 0;
  bool revealing = false;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final delta = growth;
    final keepAnchor = revealing || pixels > 1;
    growth = 0;
    revealing = false;
    if (delta != 0 && keepAnchor && activity is! DrivenScrollActivity) {
      final target = (pixels + delta).clamp(minScrollExtent, maxScrollExtent);
      if (target != pixels) {
        correctBy(target - pixels);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

class AiReplyAnchor extends SingleChildRenderObjectWidget {
  const AiReplyAnchor({super.key, required super.child});

  /// 最新一轮的高度变化已由布局测量。展开过程时即使在列表底部也固定标题，
  /// 让动画和流式正文共用这一次滚动补偿。
  static bool trackReveal(BuildContext context, ScrollPosition position) {
    if (position is! _ChatPosition ||
        context.findAncestorWidgetOfExactType<AiReplyAnchor>() == null) {
      return false;
    }
    position.revealing = true;
    return true;
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _ReplyBox(Scrollable.of(context).position);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderProxyBox renderObject,
  ) {
    (renderObject as _ReplyBox).position = Scrollable.of(context).position;
  }
}

class _ReplyBox extends RenderProxyBox {
  _ReplyBox(this.position);
  ScrollPosition position;

  @override
  void performLayout() {
    final before = hasSize ? size : null;
    super.performLayout();
    if (before != null &&
        before.width == size.width &&
        position is _ChatPosition) {
      (position as _ChatPosition).growth += size.height - before.height;
    }
  }
}
