import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/artifact_files.dart';
import 'package:tenon_mobile/state/bar_reveal.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/message_input.dart';
import 'package:tenon_mobile/state/view_settings.dart';
import 'package:tenon_mobile/ui/artifact_theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'artifacts_test.dart' show artifact, plugin;
import 'fake_desk.dart';
import 'fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('顶栏收起', () {
    const bar = 52.0;
    test('往下滑过顶栏才收起，往回滑一点出来但不移动内容，到顶部再让开', () {
      final r = BarReveal();
      for (final y in [0.0, 30.0, 60.0]) {
        expect(r.scroll(y, bar), isFalse);
      }
      expect(r.scroll(70, bar), isTrue);
      expect((r.shown, r.docked, r.moving), (false, false, true));
      expect(r.settle(bar), isFalse);
      r.scroll(400, bar);
      expect(r.scroll(390, bar), isFalse);
      expect(r.scroll(380, bar), isTrue);
      expect((r.shown, r.docked, r.moving), (true, false, false));
      expect(r.scroll(389, bar), isTrue);
      expect(r.shown, isFalse);
      r.scroll(300, bar);
      expect(r.scroll(0, bar), isTrue);
      expect((r.shown, r.docked, r.moving), (true, true, true));
    });

    test('收起和让开时手指下的内容会补一段滚动，不来回抖动', () {
      final r = BarReveal()..scroll(0, bar);
      r.scroll(65, bar);
      expect(r.shown, isFalse);
      for (final y in [50.0, 30.0, 13.0]) {
        expect(r.scroll(y, bar), isFalse);
      }
      expect(r.settle(bar), isFalse);
      expect(r.scroll(14, bar), isFalse);
      expect(r.shown, isFalse);
      r.scroll(0, bar);
      r.scroll(bar, bar);
      expect(r.settle(bar), isFalse);
      expect(r.scroll(bar + 10, bar), isFalse);
      expect((r.shown, r.docked), (true, true));
    });

    test('移动期间直接滑到顶部，停下后让开', () {
      final r = BarReveal()..scroll(200, bar);
      expect(r.moving, isTrue);
      r.scroll(0, bar);
      expect(r.settle(bar), isTrue);
      expect((r.shown, r.docked), (true, true));
    });

    test('已经滑到中间或末尾时重来，顶栏盖在内容上，不把底部推出屏幕', () {
      final r = BarReveal()..reset(300, bar);
      expect((r.shown, r.docked, r.moving), (true, false, false));
      expect(r.scroll(295, bar), isFalse);
      expect(r.scroll(304, bar), isTrue);
      expect((r.shown, r.moving), (false, false));
      r.reset(40, bar);
      expect(r.docked, isTrue);
    });
  });

  group('网页够不够长', () {
    const bar = 52.0, full = 800.0;

    /// [content] 按现在能占的高度给出内容高度。量到停下为止，返回换了几次。
    int settle(PageLength page, double Function(double height) content) {
      var changes = 0;
      for (var round = 0; round < 5; round++) {
        page.restart();
        while (page.pending) {
          if (page.sample(content(page.long ? full : full - bar), full, bar)) changes++;
        }
      }
      return changes;
    }

    test('桌面视图 0.8 倍能滚动时收起，缩到整页后排在顶栏下面，放大回来又能收起', () {
      final page = PageLength();
      expect(settle(page, (_) => 1500 * 0.8), 0);
      expect(page.long, isTrue);
      expect(settle(page, (_) => 1500 * 0.38), 1);
      expect(page.long, isFalse);
      expect(settle(page, (_) => 1500 * 0.8), 1);
      expect(page.long, isTrue);
    });

    test('横向溢出的普通页面缩小后同样处理', () {
      final page = PageLength();
      expect(settle(page, (_) => 1400), 0);
      expect(settle(page, (_) => 1400 * 0.5), 1);
      expect(page.long, isFalse);
    });

    test('放大不足一屏的网页后能收起，缩回去就换回来', () {
      final page = PageLength();
      settle(page, (_) => 600);
      expect(page.long, isFalse);
      settle(page, (_) => 600 * 3);
      expect(page.long, isTrue);
      settle(page, (_) => 600);
      expect(page.long, isFalse);
    });

    test('内容高度跟着网页高度变时最多换一次', () {
      for (final start in [true, false]) {
        for (var ratio = 0.5; ratio < 3; ratio += 0.01) {
          for (final extra in [-100, 0, 100, 200]) {
            final page = PageLength(long: start);
            expect(settle(page, (height) => height * ratio + extra), lessThanOrEqualTo(1));
          }
        }
      }
      // 网页矮了内容反而高一点，也不来回换。
      final page = PageLength();
      expect(settle(page, (height) => height == full ? 903 : 950), 1);
      expect(page.long, isFalse);
    });

    test('手指没全离开时不判断，缩放停下才采用', () {
      final page = PageLength()
        ..down(1)
        ..down(2)
        ..restart();
      expect(page.pending, isFalse);
      expect(page.sample(500, full, bar), isFalse);
      page.up(1);
      expect(page.pending, isFalse);
      page
        ..up(2)
        ..restart();
      for (final height in [1200.0, 900.0, 600.0, null, 500.0]) {
        expect(page.sample(height, full, bar), isFalse);
        expect(page.pending, isTrue);
      }
      expect(page.sample(500, full, bar), isTrue);
      expect((page.long, page.pending), (false, false));
    });

    test('内容一直在变时量够次数就停', () {
      final page = PageLength()..restart();
      var times = 0;
      while (page.pending) {
        page.sample(100.0 + times++, full, bar);
      }
      expect((times, page.long), (12, true));
    });
  });

  test('只有比正在看的新才提示新版', () {
    expect(newerVersion(2, 3, 2), 3);
    expect(newerVersion(2, null, 4), 4);
    expect(newerVersion(3, 3, 3), isNull);
    expect(newerVersion(3, 2, null), isNull);
    expect(newerVersion(null, 3, 3), isNull);
  });

  group('视口改写', () {
    const meta = '<meta name="viewport" content="width=device-width, initial-scale=1">';
    const phone =
        '<meta name="viewport" content="width=1024,initial-scale=0.8,minimum-scale=0.351,maximum-scale=5,user-scalable=yes">';
    String desktop(String html) => viewportHtml(html, window: 360);

    test('没有、有一个、有多个时都只剩桌面视口，放在文档开头', () {
      expect(desktop('<p>a</p>'), '$phone<p>a</p>');
      expect(
        desktop('<!DOCTYPE html><html><head><title>a</title>$meta</head></html>'),
        '<!DOCTYPE html><html><head>$phone<title>a</title></head></html>',
      );
      expect(
        desktop(
          "<head>$meta<META content='width=500' NAME = ' Viewport ' /><meta name=viewport content=width=1></head>",
        ),
        '<head>$phone</head>',
      );
    });

    test('脚本、注释、模板、属性和正文里的同样文字不动', () {
      for (final body in [
        '<script>const a = `$meta`</script>',
        '<!-- $meta -->',
        '<!--$meta',
        '<template>$meta</template>',
        '<textarea>$meta</textarea>',
        "<div data-html='$meta'></div>",
        '<meta name="description" content="name=viewport">',
        '1 < 2 name="viewport"',
      ]) {
        expect(desktop('<p>$body'), '$phone<p>$body');
        expect(viewportHtml(body), body);
      }
      expect(desktop('<!-->$meta'), '$phone<!-->');
    });

    test('竖屏平板直接放下整页', () {
      expect(viewportHtml('', window: 800), contains('initial-scale=0.781,minimum-scale=0.781'));
    });

    test('普通视图只去掉禁止缩放的设置', () {
      expect(viewportHtml(meta), meta);
      expect(
        viewportHtml('<meta name="viewport" content="width=device-width, maximum-scale=1.0, user-scalable=no">'),
        '<meta name="viewport" content="width=device-width">',
      );
    });

    test('只改返回的副本，其他编码的字节不变，不碰别的文件', () {
      const html = '<head>$meta</head>中文';
      final file = (bytes: utf8.encode('\uFEFF$html'), mimeType: 'text/html; charset=utf-8');
      expect(utf8.decode(viewportFile(file, window: 360).bytes), '<head>$phone</head>中文');
      expect(utf8.decode(file.bytes), html);
      final gbk = (bytes: utf8.encode('<p>')..[0] = 0xd6, mimeType: 'text/html');
      expect(viewportFile(gbk).bytes, gbk.bytes);
      final css = (bytes: file.bytes, mimeType: 'text/css');
      expect(viewportFile(css, window: 360).bytes, same(file.bytes));
    });
  });

  test('桌面视图按电脑和产物分开记住，重启后还在', () async {
    useRealNetwork();
    final desk = await FakeDesk.start();
    final vault = (await pairAll([desk])).vault;
    final view = await ViewSettings.load(vault);
    view
      ..setDesktop('h', 'a', true)
      ..setDesktop('h', 'b', true)
      ..setDesktop('h', 'b', false);
    await settle();
    final again = await ViewSettings.load(vault);
    expect([again.desktop('h', 'a'), again.desktop('h', 'b'), again.desktop('other', 'a')], [true, false, false]);
  });

  group('引用进草稿', () {
    const ref = SessionMention.resource('artifact', 'a', '首页', deviceId: 'host', deviceName: '电脑');

    test('接在原文后面，原有引用不丢，重复点不重复加', () {
      const todo = SessionMention.resource('todo', 't', '计划', pinned: true);
      final input = MessageInput(text: '按 @周报 改', mentions: const [todo, SessionMention('s', '周报', start: 2)])
        ..selection = const TextSelection.collapsed(offset: 0);
      input
        ..cite(ref, 'host')
        ..cite(ref, 'host');
      expect(input.text, '按 @周报 改 @首页 ');
      expect(input.selection.baseOffset, input.text.length);
      expect(input.card, todo);
      expect(input.inline.map((m) => (m.id, m.start)), [('s', 2), ('a', 8)]);
      expect(input.takeFocus(), isTrue);
      expect(input.takeFocus(), isFalse);
      expect((MessageInput()..cite(ref, 'host')).text, '@首页 ');
    });

    test('没写来源的算这台电脑，别的电脑上同一个 ID 是另一条', () {
      const local = SessionMention.artifact('a', '首页');
      final input = MessageInput(text: '看 @首页', mentions: const [local]);
      expect(input.cites(ref, 'host'), isTrue);
      expect(input.cites(ref, 'chat'), isFalse);
    });

    Future<Computers> pair(FakeDesk desk, {bool access = true}) async {
      desk
        ..sessions = [session('s', title: '主对话'), session('child', parent: 's')]
        ..settings = PeerFeatures(
          unifiedWorkbench: true,
          artifactFiles: true,
          builtinPlugins: true,
          resourceAccess: access,
        )
        ..answer = (request) {
          final result = switch (request.command) {
            ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: true)]),
            ListTodos() => const TodoList(todos: []),
            ListArtifacts() => ArtifactList(artifacts: [artifact(1)]),
            _ => null,
          };
          return result == null ? null : Response(requestId: request.requestId, result: result);
        };
      final computers = await pairAll([desk]);
      await until(() => computers.all.single.artifacts.isNotEmpty && computers.all.single.sessions != null);
      return computers;
    }

    test('发给 Agent 时带上产物所在的电脑，只读子会话和已删除的产物不能引用', () async {
      useRealNetwork();
      final desk = await FakeDesk.start();
      final computer = (await pair(desk)).all.single;
      final chat = computer.conversation('s');
      final local = computer.resource('artifact', 'a', '首页');
      const remote = SessionMention.resource('artifact', 'x', '设计', deviceId: 'other', deviceName: '另一台');
      expect(chat.canCite(local), isTrue);
      expect(chat.canCite(remote), isTrue);
      expect(chat.canCite(computer.resource('artifact', 'gone', '没了')), isFalse);
      expect(computer.conversation('child').canCite(local), isFalse);
      chat.draft
        ..cite(remote, computer.host.deviceId)
        ..cite(local, computer.host.deviceId);
      final sources = [for (final m in chat.draft.mentions) m.remoteFrom(computer.host.deviceId) ? m.deviceName : null];
      expect(sources, ['另一台', null]);
    });

    test('对话所在的电脑不能跨机读取时，不能引用别的电脑上的产物', () async {
      useRealNetwork();
      final computer = (await pair(await FakeDesk.start(), access: false)).all.single;
      final chat = computer.conversation('s');
      expect(chat.canCite(computer.resource('artifact', 'a', '首页')), isTrue);
      expect(
        chat.canCite(const SessionMention.resource('artifact', 'x', '设计', deviceId: 'other', deviceName: '另一台')),
        isFalse,
      );
    });
  });
}
