import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

/// 对一条审批、提问、派活授权或话题提议的处理：填写中的内容和提交状态。
///
/// 放在会话状态里而不是界面里，卡片滚出画面、断线或离开页面都不丢。只在内存里，请求处理完就丢弃。
class Reply extends ChangeNotifier {
  Reply(this._client);

  final DaemonClient _client;

  /// 选中的选项。
  final selected = <String>[];
  String text = '';

  /// MCP 表单各字段的编辑值：文本和数字是原始文字，是否为 bool，单选为 ID，多选为 ID 列表。
  final fields = <String, Object?>{};

  /// 开始话题时选的 Agent 和配置，没选时沿用主对话的。
  ({String runtimeId, SessionConfig config})? assistant;

  /// 提交过一次，开始显示表单里的错误。
  bool checked = false;

  ({String requestId, Command command})? _outgoing;

  /// 提交途中断线，不知道电脑收到没有，连上后会核对。
  bool interrupted = false;

  /// 电脑已经处理，等条目更新。
  bool done = false;

  /// 没有提交成功的原因。
  Exception? failure;

  bool get busy => _outgoing != null || done;

  void update(VoidCallback change) {
    if (busy) return;
    failure = null;
    change();
    notifyListeners();
  }

  /// 返回电脑是否接受。断线时返回 false，之后由 [confirm] 核对。
  Future<bool> submit(Command command) async => !busy && await _deliver(command, newRequestId());

  /// 重新连上后，用同一个请求 ID 再发一次来核对结果，电脑不会执行两次。
  Future<void> confirm() async {
    if (_outgoing case (:final requestId, :final command) when interrupted) await _deliver(command, requestId);
  }

  Future<bool> _deliver(Command command, String requestId) async {
    _outgoing = (requestId: requestId, command: command);
    interrupted = false;
    failure = null;
    notifyListeners();
    var accepted = false;
    try {
      await _client.request<CommandResult>(command, requestId: requestId);
      accepted = true;
      // 话题的第一句重发后可能又没发出去，要能再点。
      done = !(command is OpenTopic && (command.proposal?.retryFirstMessage ?? false));
    } on Disconnected {
      interrupted = true;
      notifyListeners();
      return false;
    } on RequestFailed catch (error) {
      // 别的设备已经处理，或请求已经失效。条目会更新成结果，不算出错。
      done = error.isCode('NotPending');
      if (!done) failure = error;
    } on FormatException catch (error) {
      failure = error;
    }
    _outgoing = null;
    if (done) {
      text = '';
      fields.clear();
    }
    notifyListeners();
    return accepted;
  }
}

/// 按字段类型生成要提交的表单内容，省略没填的可选字段。填的不是数字时为 NaN，由校验拦下。
Map<String, Object?> formContent(McpForm form, Map<String, Object?> draft) => {
  for (final MapEntry(:key, value: field) in form.fields.entries) key: ?_fieldValue(field, draft[key]),
};

Object? _fieldValue(McpFormField field, Object? raw) => switch (field.kind) {
  McpFormFieldKind.number || McpFormFieldKind.integer => switch ((raw as String? ?? '').trim()) {
    '' => null,
    final text => num.tryParse(text) ?? double.nan,
  },
  McpFormFieldKind.string => raw == '' && field.required != true ? null : raw,
  McpFormFieldKind.multiSelect => raw is List && raw.isEmpty && field.required != true ? null : raw,
  McpFormFieldKind.boolean || McpFormFieldKind.select => raw,
};
