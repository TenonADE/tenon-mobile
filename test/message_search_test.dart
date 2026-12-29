import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/message_search.dart';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('几个词分开写，每个都要出现', () {
    expect(matchesAll('周报 tenon', '写周报 Tenon'), isTrue);
    expect(matchesAll('  TENON　周报 ', '写周报 tenon'), isTrue);
    expect(matchesAll('周报 合同', '写周报 tenon'), isFalse);
    expect(matchesAll(' ', '写周报'), isTrue);
  });

  test('命中的词前面只留 10 个字，不切开一个字符', () {
    expect(match('s', 'i', '先看部署', '部署').parts, ('先看', '部署', ''));
    expect(match('s', 'i', '${'😀' * 30}部署完成', '部署').parts, ('…${'😀' * 10}', '部署', '完成'));
  });

  group('在几台电脑上搜', () {
    MessageMatches found(List<MessageMatch> matches) => MessageMatches(matches: matches, hasMore: false);
    List<String> asked(FakeDesk desk) => [
      for (final command in desk.commands.whereType<SearchMessages>()) command.query,
    ];

    Future<(MessageSearch, Computers)> open(List<FakeDesk> desks) async {
      final computers = await pairAll(desks);
      final search = MessageSearch(computers);
      addTearDown(search.dispose);
      return (search, computers);
    }

    test('停下输入才搜，换了词后旧词的请求停下、迟到的结果作废，太长的不发', () async {
      useRealNetwork();
      final desk = await FakeDesk.start();
      final slow = Completer<MessageMatches>();
      desk
        ..sessions = [session('a')]
        ..search = (command) =>
            command.query == '旧词' ? slow.future : Future.value(found([match('a', 'i', '新词在这', '新词')]));
      final (search, _) = await open([desk]);
      search
        ..search('旧')
        ..search('旧词');
      await until(() => asked(desk).isNotEmpty);
      search.search('新词');
      await until(() => search.hits.isNotEmpty);
      expect(desk.cancelled, hasLength(1));
      slow.complete(found([match('a', 'j', '旧词在这', '旧词')]));
      await settle();
      expect(search.hits.single.match.itemId, 'i');
      search.search('😀' * 257);
      expect((search.tooLong, search.busy), (true, false));
      expect(asked(desk), ['旧词', '新词']);
    });

    test('首页只看一台时只搜它，没连上的连上后补搜', () async {
      useRealNetwork();
      final (one, two) = (await FakeDesk.start(), await FakeDesk.start(name: '客厅的 Mac'));
      for (final (desk, id) in [(one, 'a'), (two, 'b')]) {
        desk
          ..sessions = [session(id)]
          ..search = (_) async => found([match(id, 'i', '先部署', '部署')]);
      }
      final (search, computers) = await open([one, two]);
      computers.view.computer = computers.all.last.host.id;
      final restore = two.cut();
      await until(() => !computers.all.last.usable);
      search.search('部署');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(search.offline, [computers.all.last]);
      expect([...asked(one), ...asked(two)], isEmpty);
      restore();
      await until(() => search.hits.isNotEmpty);
      expect(search.hits.single.computer, computers.all.last);
      expect(asked(one), isEmpty);
    });
  });
}
