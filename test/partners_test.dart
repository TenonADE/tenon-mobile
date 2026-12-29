import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/partner_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';

const review = Partner(
  id: 'review',
  name: '代码审查',
  runtimeId: 'codex',
  config: SessionConfig(modelId: 'deep', options: {'effort': 'high'}, permissionMode: PermissionMode.approvalRequired),
  description: '只读审查改动',
  instructions: '只看不改',
);

void main() {
  /// 打开一台电脑的设置页。
  Future<(FakeDesk, Computers)> open(WidgetTester tester, {List<Partner>? partners = const []}) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..runtimes = [runtime('claude'), runtime('codex')]
      ..partners = partners;
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    final computer = computers.all.single;
    await tester.waitFor(() => computer.runtimes.isNotEmpty && (partners == null || computer.partners != null));
    await tester.tapOn(find.byTooltip('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    return (desk, computers);
  }

  /// 在编辑页点开一项，选其中一个。
  Future<void> pick(WidgetTester tester, String label, String value) async {
    await tester.tapOn(find.text(label));
    await tester.tapOn(find.descendant(of: find.byType(BottomSheet), matching: find.text(value)));
  }

  Finder saveButton() => find.widgetWithText(TextButton, '保存');
  bool savable(WidgetTester tester) => tester.widget<TextButton>(saveButton()).onPressed != null;
  Finder input(int index) => find.byType(TextField).at(index);
  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();

  testWidgets('列出名字、适合做什么和模型，别处改了随即更新', (tester) async {
    final (desk, _) = await open(tester, partners: [review]);
    expect(find.text('搭档'), findsOneWidget);
    expect(find.text('代码审查'), findsOneWidget);
    expect(find.text('只读审查改动'), findsOneWidget);
    expect(find.text('DEEP · High'), findsOneWidget);
    expect(tester.getTopLeft(find.text('搭档')).dy, lessThan(tester.getTopLeft(find.text('Claude')).dy));

    desk.host.push(
      const PartnersUpdated(
        partners: [
          Partner(
            id: 'test',
            name: '跑测试',
            runtimeId: 'claude',
            config: SessionConfig(modelId: 'big'),
          ),
        ],
      ),
    );
    await tester.show(find.text('跑测试'));
    expect(find.text('BIG'), findsOneWidget);
    expect(find.text('代码审查'), findsNothing);
  });

  testWidgets('电脑不支持搭档时不显示这一组', (tester) async {
    final (desk, _) = await open(tester, partners: null);
    await tester.show(find.text('Claude'));
    expect(find.text('搭档'), findsNothing);
    expect(find.text('新建搭档'), findsNothing);
    expect(sent<ListPartners>(desk), isEmpty);
  });

  testWidgets('新建时一开始就选好具体的模型和深度，都写进配置', (tester) async {
    final (desk, _) = await open(tester);
    expect(find.textContaining('给一个 Agent 预设好专做的事'), findsOneWidget);
    await tester.tapOn(find.text('新建搭档'));
    // 先用 Agent 的默认模型。
    expect(find.text('SMALL'), findsOneWidget);
    expect(find.text('按委派规则'), findsOneWidget);
    expect(savable(tester), isFalse);
    await tester.enterText(input(0), ' 代码审查 ');
    await tester.pump();
    expect(savable(tester), isTrue);

    await pick(tester, 'Agent', 'Codex');
    await pick(tester, '模型', 'DEEP');
    // 这个模型没说默认的深度，先用第一档。
    expect(find.text('Low'), findsOneWidget);
    expect(savable(tester), isTrue);
    await tester.tapOn(find.byType(Slider));
    expect(find.text('High'), findsOneWidget);

    // 换模型后深度还支持就保留。
    await pick(tester, '模型', 'WIDE');
    expect(find.text('High'), findsOneWidget);
    await pick(tester, '权限', '编辑前询问');
    await tester.enterText(input(1), '只读审查改动');
    await tester.pump();
    await tester.tapOn(saveButton());
    await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);
    await tester.show(find.text('代码审查'));

    final partner = sent<SavePartner>(desk).single.partner;
    expect(partner.id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-a[0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(partner.toJson()..remove('id'), {
      'name': '代码审查',
      'runtimeId': 'codex',
      'config': {
        'modelId': 'wide',
        'options': {'effort': 'high'},
        'permissionMode': 'approval-required',
      },
      'description': '只读审查改动',
    });
  });

  testWidgets('编辑时带出原来的内容，没改的原样存回', (tester) async {
    final (desk, _) = await open(tester, partners: [review]);
    await tester.tapOn(find.text('代码审查'));
    expect(find.text('High'), findsOneWidget);
    expect(find.text('只看不改'), findsOneWidget);
    await tester.enterText(input(0), '审查');
    await tester.pump();
    await tester.tapOn(saveButton());
    await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);
    expect(sent<SavePartner>(desk).single.partner.toJson(), {...review.toJson(), 'name': '审查'});
  });

  testWidgets('和其他搭档重名时在名称下提示，不能保存，自己的名字不算', (tester) async {
    final (desk, _) = await open(
      tester,
      partners: [
        review,
        const Partner(
          id: 'test',
          name: 'Tester',
          runtimeId: 'claude',
          config: SessionConfig(modelId: 'big'),
        ),
      ],
    );
    await tester.tapOn(find.text('代码审查'));
    expect(find.text('已有同名的搭档'), findsNothing);
    expect(savable(tester), isTrue);

    await tester.enterText(input(0), ' tESTER ');
    await tester.pump();
    expect(find.text('已有同名的搭档'), findsOneWidget);
    expect(savable(tester), isFalse);

    // 那一个在别处删掉后，随即可以用。
    desk.host.push(const PartnersUpdated(partners: [review]));
    await tester.waitFor(() => find.text('已有同名的搭档').evaluate().isEmpty);
    expect(savable(tester), isTrue);
  });

  testWidgets('没存成时显示原因，填好的内容还在，再存用同一个 ID', (tester) async {
    final (desk, _) = await open(tester, partners: [review]);
    desk.answer = (request) => switch (request.command) {
      SavePartner(:final partner) when partner.name == '跑测试' => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'InvalidSessionConfig', message: 'Model is no longer available'),
      ),
      _ => null,
    };
    await tester.tapOn(find.text('新建搭档'));
    await tester.enterText(input(0), '跑测试');
    await tester.enterText(input(2), '按严重程度列出');
    await tester.pump();
    await tester.tapOn(saveButton());
    await tester.show(find.text('修改失败：选的模型、思考深度或权限已经不能用，重新选一次'));
    expect(find.text('跑测试'), findsOneWidget);
    expect(find.text('按严重程度列出'), findsOneWidget);

    await tester.enterText(input(0), '审查二号');
    await tester.pump();
    await tester.tapOn(saveButton());
    await tester.show(find.text('审查二号'));
    expect(sent<SavePartner>(desk).map((command) => command.partner.id).toSet(), hasLength(1));
  });

  testWidgets('字数按码点算，超出时不能保存', (tester) async {
    await open(tester);
    await tester.tapOn(find.text('新建搭档'));
    await tester.enterText(input(0), '搭档');
    await tester.enterText(input(2), '😀' * 4000);
    await tester.pump();
    expect(find.text('4000 / 4000'), findsOneWidget);
    expect(savable(tester), isTrue);
    await tester.enterText(input(2), '😀' * 4001);
    await tester.pump();
    expect(find.text('4001 / 4000'), findsOneWidget);
    expect(savable(tester), isFalse);
    await tester.enterText(input(2), '');
    await tester.enterText(input(1), '字' * 301);
    await tester.pump();
    expect(find.text('301 / 300'), findsOneWidget);
    expect(savable(tester), isFalse);
    await tester.enterText(input(1), '');
    await tester.enterText(input(0), '字' * 41);
    await tester.pump();
    expect(find.text('41 / 40'), findsOneWidget);
    expect(savable(tester), isFalse);
  });

  testWidgets('改过没保存时直接返回，提示能回去，保存后草稿清空', (tester) async {
    final (desk, _) = await open(tester, partners: [review]);
    final back = find.byTooltip('返回');
    await tester.tapOn(find.text('代码审查'));
    await tester.tapOn(back);
    await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);

    await tester.tapOn(find.text('代码审查'));
    await tester.enterText(input(2), '写到一半');
    await tester.pump();
    await tester.tapOn(back);
    await tester.show(find.text('搭档还没保存'));
    expect(sent<SavePartner>(desk), isEmpty);
    await tester.tapOn(find.text('回去'));
    expect(find.text('写到一半'), findsOneWidget);
    await tester.tapOn(saveButton());
    await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);
    expect(sent<SavePartner>(desk).single.partner.instructions, '写到一半');
    await tester.tapOn(find.text('代码审查'));
    await tester.tapOn(back);
    expect(find.text('搭档还没保存'), findsNothing);
  });

  testWidgets('新建草稿和已有搭档分开，下次进入能接着改', (tester) async {
    final (_, computers) = await open(tester, partners: [review]);
    await tester.tapOn(find.text('新建搭档'));
    await tester.enterText(input(0), '未完成');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final saved = await computers.vault.partnerDrafts();
    expect(Partner.fromJson(saved[computers.all.single.host.id]!['']).name, '未完成');
    await tester.tapOn(find.text('代码审查'));
    expect(find.text('未完成'), findsNothing);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.text('新建搭档'));
    expect(find.text('未完成'), findsOneWidget);
  });

  for (final fails in [false, true]) {
    testWidgets('保存中离开后再新建，用新的 ID；${fails ? '没存成时留下草稿' : '存成后不影响正在写的'}', (tester) async {
      final (desk, computers) = await open(tester);
      final held = <Request>[];
      desk.answer = (request) {
        if (request.command is! SavePartner) return null;
        held.add(request);
        return const Pong();
      };
      await tester.tapOn(find.text('新建搭档'));
      await tester.enterText(input(0), '第一个');
      await tester.pump();
      await tester.tap(saveButton());
      await tester.waitFor(() => held.isNotEmpty);
      await tester.binding.handlePopRoute();
      await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);
      final first = (held.single.command as SavePartner).partner;
      final id = held.single.requestId;
      if (fails) {
        desk.send(
          Error(
            requestId: id,
            error: const CommandError(code: 'PartnerNameTaken', message: ''),
          ),
        );
        await tester.show(find.text('搭档还没保存'));
        expect(computers.partnerDraft(computers.all.single, null)?.name, '第一个');
        return;
      }
      await tester.tapOn(find.text('新建搭档'));
      expect(find.text('第一个'), findsNothing);
      await tester.enterText(input(0), '第二个');
      await tester.pump();
      desk.send(
        Response(
          requestId: id,
          result: const PartnerList(partners: []),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      await tester.tap(saveButton());
      await tester.waitFor(() => held.length == 2);
      final second = (held.last.command as SavePartner).partner;
      expect(second.name, '第二个');
      expect(second.id, isNot(first.id));
      desk.send(
        Response(
          requestId: held.last.requestId,
          result: const PartnerList(partners: []),
        ),
      );
      await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);
    });
  }

  testWidgets('删除前先确认，写明已经派出的活不受影响', (tester) async {
    final (desk, _) = await open(tester, partners: [review]);
    await tester.tapOn(find.text('代码审查'));
    Future<void> remove() async {
      await tester.scrollUntilVisible(find.text('删除搭档'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tapOn(find.text('删除搭档'));
    }

    await remove();
    expect(find.text('删除搭档“代码审查”？'), findsOneWidget);
    expect(find.text('已经委派的任务不受影响。'), findsOneWidget);
    await tester.tapOn(find.text('取消'));
    expect(sent<RemovePartner>(desk), isEmpty);

    await remove();
    await tester.tapOn(find.text('删除'));
    await tester.waitFor(() => find.byType(PartnerPage).evaluate().isEmpty);
    expect(sent<RemovePartner>(desk).single.partnerId, 'review');
    await tester.show(find.textContaining('给一个 Agent 预设好专做的事'));
    expect(find.text('代码审查'), findsNothing);
  });

  testWidgets('断线时不能保存，填好的内容还在', (tester) async {
    final (desk, computers) = await open(tester, partners: [review]);
    await tester.tapOn(find.text('代码审查'));
    await tester.enterText(input(0), '审查');
    await tester.runAsync(() async => desk.cut());
    await tester.waitFor(() => computers.all.single.status != ConnectionStatus.open);
    await tester.show(find.text('没连上 书房的 Mac，连上后才能改。'));
    expect(savable(tester), isFalse);
    expect(find.text('审查'), findsOneWidget);
  });
}
