import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/session_panel.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'confirm.dart';
import 'line_icon.dart';
import 'question_card.dart';
import 'round_button.dart';
import 'session_panel_page.dart';

void openTerminal(BuildContext context, Computer computer, Session session) {
  final tabs = TerminalTabs(AppShell.of(context).widget.computers, computer, session.id);
  AppShell.open(
    context,
    SessionPanelPage(
      computer: computer,
      session: session,
      pluginId: 'terminal',
      title: (s) => s.terminalTitle,
      terminal: tabs,
      accepts: tabs.accepts,
    ),
  );
}

bool terminalAllowed(Map<String, Object?> payload) => switch (payload) {
  {'type': 'start' || 'restart' || 'resize', 'cols': int cols, 'rows': int rows} =>
    payload.length == 3 && cols >= 2 && cols <= 500 && rows >= 1 && rows <= 300,
  {'type': 'input', 'data': String data} => payload.length == 2 && data.isNotEmpty && data.length <= 100000,
  {'type': 'clear'} => payload.length == 1,
  _ => false,
};

Uri? terminalUrl(String raw) {
  if (raw.length > 8192 || RegExp(r'[\s\x00-\x1f\x7f\\]').hasMatch(raw)) return null;
  final url = Uri.tryParse(raw);
  if (url == null || !url.hasAuthority || url.host.isEmpty || url.userInfo.isNotEmpty) return null;
  return url.isScheme('http') || url.isScheme('https') ? url : null;
}

final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');

/// 一个页面只接一个通道。切换时让旧终端在电脑上继续跑，接回时由插件补整屏。
class TerminalTabs {
  TerminalTabs(this._computers, this._computer, this._session) {
    if (_computers.terminals(_computer, _session) case {'ids': List ids, 'active': int active}) {
      _ids.addAll(ids.whereType<String>().where(_uuid.hasMatch));
      if (active >= 0 && active < _ids.length) _index = active;
    }
  }

  final Computers _computers;
  final Computer _computer;
  final String _session;
  final _ids = <String>[];
  final _titles = <String, String>{};
  int _index = 0;
  bool _started = false;
  bool _attached = false;
  bool _busy = false;
  bool _exited = false;

  Object? get state => _index < _ids.length ? {'terminalId': _ids[_index]} : null;

  void disconnected() {
    _started = _attached = false;
  }

  void _save() => _computers.saveTerminals(_computer, _session, _ids, _index);

  /// 标识、标题和关闭确认只从当前插件通道读取。网页不能写入恢复状态。
  bool update(Object? payload) {
    if (payload case {'type': 'state', 'terminalId': String id, 'title': String title, 'busy': bool busy}
        when _started && _uuid.hasMatch(id)) {
      if (_index == _ids.length) {
        _ids.add(id);
        _save();
      } else if (_ids[_index] != id) {
        _ids[_index] = id;
        _save();
      }
      _titles[id] = String.fromCharCodes(title.runes.take(80))
          .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), '');
      _busy = busy;
      _exited = payload['exit'] != null;
      _attached = true;
      return true;
    }
    return false;
  }

  bool accepts(Map<String, Object?> payload) {
    if (!terminalAllowed(payload)) return false;
    switch (payload['type']) {
      case 'start':
        if (_started) return false;
        _started = true;
        return true;
      case 'resize':
        return _started;
      case 'restart':
        return _attached && _exited;
      case 'input':
        return _attached && !_exited;
      default:
        return _attached;
    }
  }

  /// 不开放通用的 copy、update、open。选字和复制走系统菜单。
  bool receive(BuildContext context, Map<String, Object?> message, {required bool ready}) {
    switch (message) {
      case {'type': 'url', 'url': String raw} when message.length == 2 && ready && _attached:
        if (terminalUrl(raw) case final url? when ModalRoute.isCurrentOf(context) == true) {
          unawaited(openUrl(url, Strings.of(context), ScaffoldMessenger.of(context)));
        }
        return false;
      case {'type': 'send', 'id': int id, 'payload': Map<String, Object?> _}:
        return ready && id > 0 && id <= 0x7fffffff && message.length == 3;
      case {'type': 'loaded' || 'ready' || 'failed' || 'received' || 'close'}:
        return message.length == 1;
      default:
        return false;
    }
  }

  String _label(Strings s, int index) {
    final name = index < _ids.length ? _titles[_ids[index]] : null;
    return '${s.terminalTitle} ${index + 1}${name == null || name.isEmpty ? '' : ' · $name'}';
  }

  String failure(String? reason, Strings s) {
    if (reason == null || reason.trim().isEmpty) return s.panelFailed;
    return '${String.fromCharCodes(reason.runes.take(256))}\n${s.panelFailed}';
  }

  String title(Strings s) => '${_computer.host.name} · ${_label(s, _index)}';

  Widget? menu(BuildContext context, SessionPanel? panel, VoidCallback reopen) {
    if (panel == null || !_attached) return null;
    final s = Strings.of(context);
    void select(int index) {
      if (!_attached || index == _index) return;
      _index = index;
      if (index < _ids.length) _save();
      reopen();
    }

    return RoundButton(
      LineIcons.stack,
      raised: true,
      label: s.terminalSwitch,
      onPressed: () => showActionSheet(context, s.terminalSwitch, [
        for (var i = 0; i < _ids.length; i++)
          SheetItem(_label(s, i), icon: LineIcons.terminalWindow, checked: i == _index, onTap: () => select(i)),
        SheetItem(s.terminalNew, icon: LineIcons.plus, divided: true, onTap: () => select(_ids.length)),
        SheetItem(s.terminalClose, icon: LineIcons.x, onTap: () => _close(context, panel, reopen)),
      ], detail: panel.cwd),
    );
  }

  Future<void> _close(BuildContext context, SessionPanel panel, VoidCallback reopen) async {
    final s = Strings.of(context);
    if (_busy) {
      final confirmed = await showConfirm(
        context,
        title: s.terminalClose,
        body: s.terminalBusy,
        action: s.terminalClose,
        danger: true,
      );
      if (confirmed != true) return;
    }
    if (!context.mounted || !_attached || panel.panels != _computer.client.panels) return;
    panel.closeTerminal();
    _titles.remove(_ids.removeAt(_index));
    if (_index > 0) _index--;
    _save();
    if (_ids.isEmpty) {
      Navigator.pop(context);
    } else {
      reopen();
    }
  }
}
