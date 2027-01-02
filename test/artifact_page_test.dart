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

    test('内容不足一屏或只多出一点时不收起', () {
      expect(BarReveal.fits(700, 700, bar), isTrue);
      expect(BarReveal.fits(780, 700, bar), isTrue);
      expect(BarReveal.fits(804, 700, bar), isFalse);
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

    test('最小倍数和写进桌面视口的一致，转屏后按新的宽度，普通视图只有横向溢出时才能缩小', () {
      for (final window in [360.0, 800.0]) {
        final scale = lowestScale(window, window: window, content: desktopWidth);
        expect(viewportHtml('', window: window), contains('minimum-scale=$scale,'));
      }
      expect(lowestScale(360, window: 800, content: desktopWidth), 0.781);
      expect(lowestScale(800, window: 360, content: desktopWidth), 0.781);
      expect(lowestScale(null, window: 390, content: 390), 1);
      expect(lowestScale(null, window: 390, content: 780), 0.5);
      // 桌面视图里按 0.8 倍看着超过一屏，缩到整页后就不够一屏。
      const bar = 52.0;
      final lowest = lowestScale(390, window: 390, content: desktopWidth);
      expect(BarReveal.fits(1500 * 0.8, 800, bar), isFalse);
      expect(BarReveal.fits(1500 * lowest, 800, bar), isTrue);
      expect(BarReveal.fits(3000 * lowest, 800, bar), isFalse);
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
