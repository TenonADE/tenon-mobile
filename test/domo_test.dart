import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/domo.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

const _lead = SessionPlugin(pluginId: 'lead', projectIds: ['tmp', 'p']);

Session _domo({String? role, List<SessionPlugin> plugins = const [_lead]}) => session(
  's',
  projectId: 'tmp',
  more: {
    'plugins': [for (final plugin in plugins) plugin.toJson()],
    if (role != null) 'superAgentSettings': {'roleInstructions': role},
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computers computers;
  late Computer computer;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk.settings = const PeerFeatures(superAgentSettings: true, projectPlugins: true);
    computers = await pairAll([desk]);
    computer = computers.all.single;
  });

  Iterable<C> sent<C extends Command>() => desk.commands.whereType<C>();

  Message refuse(Request request) => Error(
    requestId: request.requestId,
    error: const CommandError(code: 'InternalError', message: ''),
  );

  group('新建', () {
    CreateSession command([String title = '管家']) => CreateSession(runtimeId: 'r', title: title, plugins: const [_lead]);

    /// 记下每次新建的请求 ID，[lost] 为 true 时电脑已建好，但回复没送到。
    late List<String> ids;
    late bool lost;
    setUp(() {
      ids = [];
      lost = false;
      desk.answer = (request) {
        if (request.command is! CreateSession) return null;
        ids.add(request.requestId);
        if (!lost) return Response(requestId: request.requestId, result: _domo());
        lost = false;
        Future.microtask(desk.host.sockets.last.close);
        return const Pong();
      };
    });

    Future<void> loseReply(DomoCreation creation) async {
      lost = true;
      await expectLater(creation.create(computers, computer, command()), throwsA(isA<Disconnected>()));
      await until(() => computer.status == ConnectionStatus.open);
    }

    test('断线后原样再试沿用同一个请求 ID，由电脑核对，不重复创建', () async {
      final creation = DomoCreation();
      await loseReply(creation);
      final created = await creation.create(computers, computer, command());
      expect(created!.session.id, 's');
      expect(ids, hasLength(2));
      expect(ids.toSet(), hasLength(1));
    });

    test('断线后改了内容算新的请求', () async {
      final creation = DomoCreation();
      await loseReply(creation);
      await creation.create(computers, computer, command('秘书'));
      expect(ids.toSet(), hasLength(2));
    });

    test('电脑明确拒绝后再试算新的请求', () async {
      final creation = DomoCreation();
      final answer = desk.answer!;
      desk.answer = (request) {
        final reply = answer(request);
        return reply == null ? null : refuse(request);
      };
      await expectLater(creation.create(computers, computer, command()), throwsA(isA<RequestFailed>()));
      desk.answer = answer;
      await creation.create(computers, computer, command());
      expect(ids.toSet(), hasLength(2));
    });

    test('建好后长期要求没存成，仍算建好并留作草稿，不重复创建', () async {
      final answer = desk.answer!;
      desk.answer = (request) => request.command is SetSuperAgentSettings ? refuse(request) : answer(request);
      final created = await DomoCreation().create(computers, computer, command(), role: '先核对');
      expect(created!.session.id, 's');
      expect(created.unsaved, isA<RequestFailed>());
      expect(computers.roleDraft(computer, 's')?.text, '先核对');
      expect(ids, hasLength(1));
    });
  });

  group('长期要求', () {
    setUp(() {
      desk.answer = (request) => switch (request.command) {
        SetSuperAgentSettings(:final roleInstructions) => Response(
          requestId: request.requestId,
          result: _domo(role: roleInstructions!.value),
        ),
        _ => null,
      };
    });

    test('别处刚改过时返回已保存的版本，不覆盖', () async {
      desk.sessions = [_domo(role: '其他端修改')];
      final (:session, :conflict) = await saveRole(computer.client, 's', '本机修改', base: '原来的');
      expect(conflict, isTrue);
      expect(session.superAgentSettings!.roleInstructions, '其他端修改');
      expect(sent<SetSuperAgentSettings>(), isEmpty);
    });

    test('别处清空也算改过', () async {
      desk.sessions = [_domo()];
      final (session: _, :conflict) = await saveRole(computer.client, 's', '本机修改', base: '原来的');
      expect(conflict, isTrue);
      expect(sent<SetSuperAgentSettings>(), isEmpty);
    });

    test('没人改过，或别处改成了同样的内容时写入', () async {
      for (final saved in ['原来的', '本机修改']) {
        desk.sessions = [_domo(role: saved)];
        final (:session, :conflict) = await saveRole(computer.client, 's', '本机修改', base: '原来的');
        expect(conflict, isFalse);
        expect(session.superAgentSettings!.roleInstructions, '本机修改');
      }
      expect(sent<SetSuperAgentSettings>(), hasLength(2));
    });
  });

  group('绑定', () {
    /// 手机上看到的还是旧绑定，电脑上已经是 [latest]。
    Future<List<Object?>> save(
      List<SessionPlugin> latest, {
      ProjectChange? project,
      String? plugin,
      bool on = false,
    }) async {
      computer.putSession(_domo());
      desk
        ..sessions = [_domo(plugins: latest)]
        ..answer = (request) =>
            request.command is SetSessionPlugins ? Response(requestId: request.requestId, result: _domo()) : null;
      await saveBindings(
        computer.client,
        's',
        (latest) => changeBindings(latest, latest.plugins!.first, project: project, plugin: plugin, on: on),
      );
      return [for (final binding in sent<SetSessionPlugins>().single.plugins) binding.toJson()];
    }

    const elsewhere = [
      SessionPlugin(pluginId: 'lead', projectIds: ['tmp', 'p', 'new']),
      SessionPlugin(pluginId: 'other'),
    ];

    test('增减项目时保留别处刚加的项目和插件', () async {
      final saved = await save(
        elsewhere,
        project: (latest) =>
            SessionPlugin(pluginId: latest.pluginId, projectIds: [...latest.projectIds!.where((id) => id != 'p'), 'q']),
      );
      expect(saved, [
        {
          'pluginId': 'lead',
          'projectIds': ['new', 'q'],
        },
        {'pluginId': 'other'},
      ]);
    });

    test('开关插件时保留别处刚加的项目和插件', () async {
      final saved = await save(elsewhere, plugin: 'memory', on: true);
      expect(saved, [
        ...elsewhere.map((binding) => binding.toJson()),
        {'pluginId': 'memory'},
      ]);
    });

    test('关闭插件只去掉这一个', () async {
      expect(await save(elsewhere, plugin: 'other'), [elsewhere.first.toJson()]);
    });

    test('别处已经打开同一个插件时不重复绑定', () async {
      final saved = await save(elsewhere, plugin: 'other', on: true);
      expect(saved, [for (final binding in elsewhere) binding.toJson()]);
    });
  });
}
