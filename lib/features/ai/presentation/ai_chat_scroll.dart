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

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final delta = growth;
    growth = 0;
    if (delta != 0 && pixels > 1 && activity is! DrivenScrollActivity) {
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
