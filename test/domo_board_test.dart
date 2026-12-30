import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('任务面板和输入框共用一份账本，断线后不发送取消', () async {
    useRealNetwork();
    final desk = await FakeDesk.start();
    var titles = ['a', 'b'];
    desk
      ..coordinator = 'super-agent'
      ..sessions = [
        session(
          's',
          projectId: 'tmp',
          more: {
            'plugins': [
              {'pluginId': 'super-agent'},
            ],
          },
        ),
      ]
      ..answer = (request) => switch (request.command) {
        GetPluginView() => Response(
          requestId: request.requestId,
          result: PluginView.fromJson({
            'type': 'PluginView',
            'pluginId': 'super-agent',
            'viewId': 'board',
            'content': {
              'type': 'list',
              'items': [
                for (final title in titles) {'id': title, 'title': title, 'group': 'todo'},
              ],
            },
          }),
        ),
        InvokePluginAction() => Response(
          requestId: request.requestId,
          result: const PluginActionResult(text: ''),
        ),
        _ => null,
      };
    final computer = (await pairAll([desk])).all.single;
    await until(() => computer.coordinator != null);
    Iterable<bool?> reads() => desk.commands.whereType<GetPluginView>().map((command) => command.subscribe);
    void composer() {}
    void panel() {}

    final board = computer.board('s')..addListener(composer);
    await until(() => board.group('todo').length == 2);
    board.addListener(panel);
    expect(reads(), [true]);
    await board.invoke('b', 'cancel');
    final action = desk.commands.whereType<InvokePluginAction>().single;
    expect(
      [action.pluginId, action.sessionId, action.viewId, action.itemId, action.actionId],
      ['super-agent', 's', 'board', 'b', 'cancel'],
    );

    // 关掉面板后输入框还在看，继续收更新。
    board.removeListener(panel);
    titles = ['a'];
    desk.send(const PluginViewChanged(pluginId: 'super-agent', viewId: 'board', sessionId: 's'));
    await until(() => board.group('todo').length == 1);
    expect(reads(), [true, true]);

    board.removeListener(composer);
    await until(() => reads().length == 3);
    expect(reads().last, isFalse);
    expect(board.items, isNull);

    // 用户点了取消，确认框还开着时电脑断线。
    board.addListener(panel);
    await until(() => board.group('todo').isNotEmpty);
    final item = board.group('todo').first;
    desk.cut();
    await until(() => board.plugin == null);
    await expectLater(board.invoke(item.id, 'cancel'), throwsA(isA<Disconnected>()));
    expect(desk.commands.whereType<InvokePluginAction>(), hasLength(1));
    board.removeListener(panel);
  });
}
