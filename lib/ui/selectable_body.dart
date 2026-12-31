import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// 点按和长按分开处理。行内链接比外层选字先收到触摸。
class LinkRecognizer extends TapGestureRecognizer {
  final press = LongPressGestureRecognizer();

  @override
  void addPointer(PointerDownEvent event) {
    super.addPointer(event);
    press.addPointer(event);
  }

  @override
  void dispose() {
    press.dispose();
    super.dispose();
  }
}

/// 长按可以选字的一条正文，用系统的手柄和菜单。
class SelectableBody extends StatefulWidget {
  const SelectableBody({super.key, required this.child});

  final Widget child;

  @override
  State<SelectableBody> createState() => _SelectableBodyState();
}

class _SelectableBodyState extends State<SelectableBody> {
  /// 选中了文字才取得焦点。否则点一下或慢慢拖动正文就会抢走输入框的焦点，收起键盘。
  final _focus = FocusNode(debugLabel: 'SelectableBody', canRequestFocus: false);
  final _lines = _Lines();

  @override
  void dispose() {
    _focus.dispose();
    _lines.dispose();
    super.dispose();
  }

  void _onSelection(SelectedContent? content) {
    if (content?.plainText.isNotEmpty ?? false) {
      _focus
        ..canRequestFocus = true
        ..requestFocus();
    } else {
      _focus
        ..unfocus()
        ..canRequestFocus = false;
    }
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    focusNode: _focus,
    onSelectionChanged: _onSelection,
    child: Listener(
      onPointerDown: (event) {
        _lines.secondaryTap = event.buttons == kSecondaryMouseButton ? event.position : null;
      },
      child: SelectionContainer(delegate: _lines, child: widget.child),
    ),
  );
}

/// Flutter 复制时把各段直接连在一起，这里按位置补上换行，同一行里隔开的补空格。
class _Lines extends StaticSelectionContainerDelegate {
  Offset? secondaryTap;

  // Android 右键会把选区两端都移到点击处。改成和长按一样选词，系统菜单才有“复制”。
  @override
  SelectionResult handleSelectionEdgeUpdate(SelectionEdgeUpdateEvent event) {
    if (event.type == SelectionEventType.endEdgeUpdate && secondaryTap == event.globalPosition) {
      secondaryTap = null;
      return handleSelectWord(SelectWordSelectionEvent(globalPosition: event.globalPosition));
    }
    return super.handleSelectionEdgeUpdate(event);
  }

  @override
  SelectedContent? getSelectedContent() {
    final text = StringBuffer();
    Rect? last;
    for (final selectable in selectables) {
      final content = selectable.getSelectedContent();
      if (content == null) continue;
      final transform = selectable.getTransformTo(null);
      final first = MatrixUtils.transformRect(transform, selectable.boundingBoxes.first);
      if (last != null) {
        if (first.top >= last.bottom - 1) {
          text.write('\n');
        } else if (first.left > last.right + 1) {
          text.write(' ');
        }
      }
      text.write(content.plainText);
      last = MatrixUtils.transformRect(transform, selectable.boundingBoxes.last);
    }
    return last == null ? null : SelectedContent(plainText: text.toString());
  }
}
