import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
import 'computers.dart';

/// 每个词都要出现，不分大小写和先后。没有输入时全部符合。
bool matchesAll(String query, String text) {
  final all = text.toLowerCase();
  return query.trim().toLowerCase().split(RegExp(r'\s+')).every(all.contains);
}

/// 搜到的一条消息。
typedef MessageHit = ({Computer computer, MessageMatch match});

extension HitParts on MessageMatch {
  /// 命中的原文。
  String get word => snippet.substring(matchStart, matchEnd);

  /// 命中的词前面留这么多字，免得被截到看不见的地方。
  static const _lead = 10;

  /// 命中的那句话，分成前、中、后三段。
  (String, String, String) get parts {
    final before = snippet.substring(0, matchStart).runes;
    final cut = max(0, before.length - _lead);
    return ('${cut > 0 ? '…' : ''}${String.fromCharCodes(before, cut)}', word, snippet.substring(matchEnd));
  }
}

/// 在首页显示的各台电脑上搜用户和 Agent 说过的话，每台各搜各的，先到的排在前面。
///
/// 停下输入才去搜，换了词，旧词的请求和结果都作废。没连上的电脑连上后补搜。
class MessageSearch extends ChangeNotifier {
  MessageSearch(this._computers) {
    _computers.addListener(_run);
  }

  static const _pause = Duration(milliseconds: 250);
  static const _step = 20;

  /// 协议允许的最多条数。
  static const most = 100;

  /// 协议允许的搜索词长度，按码点算。更长的发出去会断开连接。
  static const maxLength = 256;

  final Computers _computers;
  String _query = '';
  Timer? _typing;

  /// 每台电脑要多少条。
  int _limit = _step;
  final _hits = <MessageHit>[];

  /// 搜完的电脑：当时要了多少条，再多要还有没有。
  final _done = <Computer, ({int limit, bool more})>{};

  /// 正在等的请求。整台电脑搜的按电脑记，单个对话的按对话 ID 记。
  final _running = <Object, ({Computer computer, String requestId})>{};
  final _failed = <Computer>{};

  /// 还有更多命中的对话，和其余的也列出来了的对话。
  final _inside = <String>{};
  final _opened = <String>{};
  bool _insideFull = false;

  List<MessageHit> get hits => [
    for (final hit in _hits)
      if (_computers.shown.contains(hit.computer)) hit,
  ];

  bool get tooLong => _query.runes.length > maxLength;

  Iterable<Computer> get _online => _computers.shown.where((computer) => computer.status == ConnectionStatus.open);
  Iterable<Computer> get _able => _online.where(_supports);
  bool _supports(Computer computer) => computer.client.supports((features) => features.messageSearch);

  /// 没搜到的电脑，按原因分开。
  Iterable<Computer> get offline => _computers.shown.where((computer) => computer.status != ConnectionStatus.open);
  Iterable<Computer> get outdated => _online.where((computer) => !_supports(computer));
  Iterable<Computer> get failed => _able.where(_failed.contains);

  bool _left(Computer computer) =>
      !_failed.contains(computer) &&
      switch (_done[computer]) {
        null => true,
        (:final limit, :final more) => more && limit < _limit,
      };

  /// 这台电脑还没搜完，包括在等用户停下输入。
  bool searching(Computer computer) => _query.isNotEmpty && !tooLong && _able.contains(computer) && _left(computer);
  bool get busy => _able.any(searching);

  /// 有电脑搜完了。
  bool get searched => _able.any(_done.containsKey);

  bool get _more => _able.any((computer) => _done[computer]?.more ?? false);
  bool get canLoadEarlier => !busy && _more && _limit < most;

  /// 到了协议允许的条数，还有没列出来的。
  bool get full => _insideFull || _more && _limit >= most;

  /// [hits] 里的第 [index] 条是它那个对话的最后一条，而且那个对话里还有。
  bool hasMoreInside(List<MessageHit> hits, int index) {
    final id = hits[index].match.sessionId;
    return _inside.contains(id) &&
        !_running.containsKey(id) &&
        !hits.skip(index + 1).any((hit) => hit.match.sessionId == id);
  }

  void search(String text) {
    final query = text.trim();
    if (query == _query) return;
    _query = query;
    _cancel();
    _hits.clear();
    _done.clear();
    _failed.clear();
    _inside.clear();
    _opened.clear();
    _insideFull = false;
    _limit = _step;
    _typing?.cancel();
    _typing = Timer(_pause, _run);
    notifyListeners();
  }

  void loadEarlier() {
    _failed.clear();
    _limit += _step;
    _run();
    notifyListeners();
  }

  /// 把这个对话里其余的命中接在它最后一条后面。
  Future<void> searchInside(MessageHit hit) async {
    final (:computer, match: MessageMatch(:sessionId)) = hit;
    final asked = _ask(sessionId, computer, SearchMessages(sessionId: sessionId, query: _query, limit: most));
    notifyListeners();
    final result = await asked;
    if (result != null) {
      _inside.remove(sessionId);
      _opened.add(sessionId);
      _insideFull |= result.hasMore;
      final last = _hits.lastIndexWhere((item) => item.match.sessionId == sessionId);
      _hits.insertAll(last + 1, _fresh(computer, result));
    }
    if (_query.isNotEmpty) notifyListeners();
  }

  void _run() {
    if (_query.isEmpty || tooLong || _typing!.isActive) return;
    for (final computer in _able.where(_left).toList()) {
      if (!_running.containsKey(computer)) unawaited(_searchOn(computer));
    }
  }

  Future<void> _searchOn(Computer computer) async {
    final limit = _limit;
    final query = _query;
    final result = await _ask(computer, computer, SearchMessages(query: query, limit: limit));
    if (query != _query) return;
    if (result != null) {
      _hits.addAll(_fresh(computer, result));
      _inside.addAll({...?result.moreSessionIds}.difference(_opened));
      // 没到条数却还有更多，是每个对话的条数限制，多要也没有用。
      _done[computer] = (limit: limit, more: result.hasMore && result.matches.length >= limit);
    }
    notifyListeners();
  }

  List<MessageHit> _fresh(Computer computer, MessageMatches result) {
    final known = {for (final hit in _hits) (hit.computer, hit.match.sessionId, hit.match.itemId)};
    return [
      for (final match in result.matches)
        if (!known.contains((computer, match.sessionId, match.itemId))) (computer: computer, match: match),
    ];
  }

  /// 换了词、断线或出错时返回 null。断线的连上后再搜，出错的换个词再搜。
  Future<MessageMatches?> _ask(Object key, Computer computer, SearchMessages command) async {
    final asked = (computer: computer, requestId: newRequestId());
    _running[key] = asked;
    _failed.remove(computer);
    try {
      final result = await computer.client.request<MessageMatches>(command, requestId: asked.requestId);
      return _running[key] == asked ? result : null;
    } on Disconnected {
      return null;
    } on Exception catch (error) {
      if (_running[key] == asked) {
        debugPrint('搜索消息内容失败: $error');
        _failed.add(computer);
      }
      return null;
    } finally {
      if (_running[key] == asked) _running.remove(key);
    }
  }

  void _cancel() {
    for (final (:computer, :requestId) in _running.values) {
      computer.client.cancel(requestId);
    }
    _running.clear();
  }

  @override
  void dispose() {
    _computers.removeListener(_run);
    _typing?.cancel();
    _query = '';
    _cancel();
    super.dispose();
  }
}
