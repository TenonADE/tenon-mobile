import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/model_config.dart';
import 'package:tenon_mobile/state/new_task.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computers computers;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk
      ..runtimes = [runtime('claude'), runtime('codex')]
      ..answer = (request) => switch (request.command) {
        CreateSession() || UpdateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
  });

  /// 打开新建页，等读到 Agent。
  Future<NewTask> open() async {
    computers = await pairAll([desk]);
    final task = computers.all.single.newTask;
    await task.load();
    return task;
  }

  /// 上次用的 Agent 和配置。
  void remember(String runtimeId, [Map<String, Object?> config = const {}]) {
    final computer = computers.all.single;
    computer.choices.remember(computer.host.id, runtimeId, SessionConfig.fromJson(config));
  }

  Iterable<C> sent<C extends Command>() => desk.commands.whereType<C>();

  Message refuse(Request request, String code) => Error(
    requestId: request.requestId,
    error: CommandError(code: code, message: ''),
  );

  test('发出消息才记住整套选择，下次新建自动填好，换 Agent 用它自己上次的，重启后还在', () async {
    desk.runtimes = [runtime('claude', planMode: true), runtime('codex')];
    final task = await open();
    remember('codex', {'modelId': 'big', 'permissionMode': 'full-access'});
    expect(task.runtime!.id, 'codex');
    expect(task.config.modelId, 'big');

    // 没用过的 Agent 从它的默认模型开始。
    task.pickRuntime('claude');
    expect(task.config.toJson(), {'modelId': 'small'});
    final picked = {
      'modelId': 'deep',
      'options': {'effort': 'max', 'fast': true},
      'permissionMode': 'auto',
      'planMode': true,
    };
    task.configure(SessionConfig.fromJson(picked));
    // 换走又换回来，没发出的不算。
    task
      ..pickRuntime('codex')
      ..pickRuntime('claude');
    expect(task.config.toJson(), {'modelId': 'small'});
    task.configure(SessionConfig.fromJson(picked));

    task.text.text = ' 写周报 ';
    await task.start();
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(sent<CreateSession>().single.toJson(), {
      'type': 'CreateSession',
      'projectId': 'p',
      'runtimeId': 'claude',
      'config': picked,
    });
    expect((sent<SendTurn>().single.sessionId, sent<SendTurn>().single.text), ('new', '写周报'));
    final computer = computers.all.single;
    await until(() => computer.conversation('new').draft.text.isEmpty);
    expect(task.text.text, isEmpty);
    expect(task.runtime!.id, 'claude');
    expect(task.config.toJson(), picked);
    task.pickRuntime('codex');
    expect(task.config.toJson(), {'modelId': 'big', 'permissionMode': 'full-access'});

    final reopened = await Computers.load();
    addTearDown(reopened.dispose);
    expect(reopened.all.single.choices.runtimeOf(computer.host.id), 'claude');
    expect(reopened.all.single.choices.configOf(runtime('claude', planMode: true)).toJson(), picked);
  });

  test('自动批准随新对话带上，只用一次', () async {
    final task = await open();
    task
      ..unattended = true
      ..text.text = '写周报';
    await task.start();
    expect(sent<CreateSession>().single.unattended, isTrue);
    expect(task.unattended, isFalse);
  });

  test('建好后加入指定的分组', () async {
    final task = await open();
    task.text.text = '订酒店';
    await task.start(
      group: const Group(id: 'g', name: '出差'),
    );
    await until(() => sent<UpdateSession>().isNotEmpty);
    expect(sent<UpdateSession>().single.toJson(), {
      'type': 'UpdateSession',
      'sessionId': 'new',
      'group': {'id': 'g', 'name': '出差'},
    });
  });

  test('换模型时保留两边都有的取值，上次的模型或取值已经没有时用默认的', () async {
    final task = await open();
    task.configure(const SessionConfig(modelId: 'wide', options: {'effort': 'max'}));
    expect(task.config.options, {'effort': 'low'});
    task.pickRuntime('codex');
    task.pickRuntime('claude');
    remember('claude', {
      'modelId': 'gone',
      'options': {'effort': 'max'},
      'permissionMode': 'approval-required',
      'planMode': true,
    });
    // 这个 Agent 不支持计划模式。
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'approval-required'});
    remember('claude', {
      'modelId': 'deep',
      'options': {'effort': 'max', 'fast': 'gone', 'other': true},
    });
    expect(task.config.toJson(), {
      'modelId': 'deep',
      'options': {'effort': 'max'},
    });
  });

  test('没选过权限时不代选，由电脑定', () async {
    desk.runtimes = [
      runtime('claude', defaultMode: null),
      runtime('ask', modes: ['approval-required', 'full-access'], defaultMode: 'full-access'),
      runtime('cursor', modes: [], defaultMode: null),
    ];
    final task = await open();
    expect(task.config.permissionMode, isNull);
    task.pickRuntime('ask');
    expect(task.config.permissionMode, isNull);
    expect(modeFor(desk.runtimes.last, null), isNull);
  });

  test('上次用的 Agent 还在检测时等它的结果，不能用的不选', () async {
    void Function()? finish;
    desk
      ..runtimes = [
        runtime('grok', status: 'not-logged-in'),
        runtime('claude'),
        runtime('codex', status: 'discovering'),
      ]
      ..answer = (request) {
        if (request.command case RefreshRuntime(:final runtimeId)) {
          finish = () => desk.send(Response(requestId: request.requestId, result: runtime(runtimeId)));
          return const Pong();
        }
        return null;
      };
    final task = await open();
    expect(task.runtime!.id, 'claude');
    remember('codex');
    expect(task.runtime, isNull);
    await until(() => finish != null);
    expect(sent<RefreshRuntime>().single.runtimeId, 'codex');
    finish!();
    await until(() => task.runtime?.id == 'codex');
  });

  test('建好但没发出去时，文字和照片都留在会话的输入框，再发不会重复建', () async {
    desk.answer = (request) => switch (request.command) {
      CreateSession() => Response(requestId: request.requestId, result: session('new')),
      SendTurn() => refuse(request, 'InternalError'),
      _ => null,
    };
    final task = await open();
    task.text.text = '写周报';
    task.uploads.add(UploadFile('说明.md', pixel));
    await until(() => task.ready);
    await task.start();
    final chat = computers.all.single.conversation('new');
    await until(() => chat.failure != null);
    expect(chat.draft.text, '写周报');
    expect(chat.uploads.files.single.name, '说明.md');
    expect(task.text.text, isEmpty);
    expect(task.uploads.files, isEmpty);
    chat.open();
    await until(() => chat.canSend && chat.live);
    await chat.send();
    expect(sent<SendTurn>(), hasLength(2));
    expect(sent<CreateSession>(), hasLength(1));
  });

  test('没建成时文字还在，不发消息', () async {
    desk.answer = (request) => request.command is CreateSession ? refuse(request, 'RuntimeNotLoggedIn') : null;
    final task = await open();
    task.text.text = '写周报';
    expect(await task.start(), isNull);
    expect(task.failure, isNotNull);
    expect(task.text.text, '写周报');
    expect(sent<SendTurn>(), isEmpty);
  });

  test('新建工作树途中断线，换到基础中继连上后也用同一个请求核对，连点只建一次', () async {
    final ids = <String>[];
    final answer = desk.answer!;
    desk.answer = (request) {
      if (request.command is! CreateSession) return answer(request);
      expect((request.command as CreateSession).worktree?.branchName, 'feat/retry');
      ids.add(request.requestId);
      // 第一次建好了，但回复没送到。
      if (ids.length > 1) return answer(request);
      desk.relayTier = RelayTier.ordinary;
      Future.microtask(desk.host.sockets.last.close);
      return const Pong();
    };
    final task = await open();
    task
      ..pickProject('p', worktree: const SessionWorktreeOptions(branchName: 'feat/retry'))
      ..unattended = true
      ..text.text = '写周报';
    final results = await Future.wait([task.start(), task.start()]);
    expect(results.map((session) => session!.id), ['new', 'new']);
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    expect(sent<SendTurn>(), hasLength(1));
    expect(task.starting, isNull);
  });

  test('工作树只给本次创建，分支名去掉两端空格，改项目后取消', () async {
    final task = await open();
    const options = SessionWorktreeOptions(baseBranch: 'main', branchName: ' feature/login ');
    task.pickProject('p', worktree: options);
    task.pickProject(null);
    expect(task.worktree, isNull);
    task.pickProject('p', worktree: options);
    task.text.text = '登录';
    await task.start();
    expect(sent<CreateSession>().single.worktree?.toJson(), {'baseBranch': 'main', 'branchName': 'feature/login'});
    expect(task.worktree, isNull);
  });

  test('留空会创建游离工作树，失败保留草稿', () async {
    desk.answer = (request) => request.command is CreateSession ? refuse(request, 'WorktreeEmpty') : null;
    final task = await open();
    task.pickProject('p', worktree: const SessionWorktreeOptions(branchName: '  '));
    task.text.text = '测试';
    expect(await task.start(), isNull);
    expect(sent<CreateSession>().single.worktree?.toJson(), isEmpty);
    expect(task.worktree, isNotNull);
    expect(task.text.text, '测试');
    expect(sent<SendTurn>(), isEmpty);
  });

  test('工作树选项不会发给旧后台', () async {
    desk.sessionWorktree = false;
    final task = await open();
    task.pickProject('p', worktree: const SessionWorktreeOptions());
    task.text.text = '需要隔离';
    expect(await task.start(), isNull);
    expect(sent<CreateSession>(), isEmpty);
    expect(task.text.text, '需要隔离');
  });

  test('没有项目时要先选“无项目”才能建', () async {
    desk.projects = [desk.projects.last];
    final task = await open();
    task.text.text = '聊聊';
    expect(task.ready, isFalse);
    task.pickProject(null);
    await task.start();
    expect(sent<CreateSession>().single.projectId, isNull);
  });

  test('第一条消息带上 @ 的搭档，发出后新建页清空', () async {
    final task = await open();
    const partner = PartnerRef(id: 'review', name: '代码审查');
    task.text
      ..partners = const [partner]
      ..text = '@代码审查 看看';
    await task.start();
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(sent<SendTurn>().single.partners!.single.toJson(), partner.toJson());
    expect((task.text.text, task.text.partners.length), ('', 0));
  });
}
