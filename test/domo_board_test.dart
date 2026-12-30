import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('任务面板和输入框共用一份账本，都不看了才退订', () async {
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
  });
}
