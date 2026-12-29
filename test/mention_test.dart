import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/ui/partner_row.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

Partner partner(String id, String name, {String? description}) => Partner(
  id: id,
  name: name,
  runtimeId: 'r',
  config: const SessionConfig(modelId: 'big'),
  description: description,
);

void main() {
  final two = [partner('review', '代码审查', description: '只读审查改动'), partner('test', '跑测试')];
  final input = find.byType(TextField);

  Finder row(String name) => find.widgetWithText(PartnerRow, name);
  String text(WidgetTester tester) => tester.widget<TextField>(input).controller!.text;
  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();

  /// 键入 [value]，光标在末尾。
  Future<void> type(WidgetTester tester, String value) async {
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('拼音没选定、列着搭档、断线时按 ⌘Enter 都不发送', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..runtimes = [runtime('r', harness: 'claude')]
      ..partners = two
      ..sessions = [session('s', title: '主对话')]
      ..items['s'] = [agent('a', '开始')];
    final computers = await tester.openChat([desk], find.text('开始'));
    await tester.waitFor(() => computers.all.single.partners != null && desk.credited.contains('s'));
    await tester.pump();
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '改 wan',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 2, end: 5),
      ),
    );
    await tester.pump();
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);

    await type(tester, '@审查');
    expect(row('代码审查'), findsOneWidget);
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);
    expect(text(tester), '@代码审查 ');

    await type(tester, '改完了');
    desk.cut();
    await tester.waitFor(() => computers.all.single.status != ConnectionStatus.open);
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);
    expect(sent<SendTurn>(desk), isEmpty);
    expect(text(tester), '改完了');
  });
}
