import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// 有没有看过由会话页按滚动位置、前后台和遮挡判断，只能在界面里测。
void main() {
  /// 一台带着会话 `s` 的电脑。
  Future<FakeDesk> start(WidgetTester tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    return desk..sessions = [session('s', title: '主对话')];
  }

  testWidgets('横图加载后不滑动也会读取新露出的图片，屏外图片不读', (tester) async {
    final desk = await start(tester);
    final bytes = image.encodePng(image.Image(width: 5, height: 1));
    Attachment file(String id) => Attachment(id: id, name: '$id.png', size: bytes.length, mimeType: 'image/png');
    final reads = <String>[];
    desk.answer = (request) {
      if (request.command case ReadAttachment(:final attachmentId)) {
        reads.add(attachmentId);
        return Response(
          requestId: request.requestId,
          result: AttachmentData(attachment: file(attachmentId), offset: 0, data: base64Encode(bytes)),
        );
      }
      return null;
    };
    desk.items['s'] = [
      for (var i = 1; i <= 20; i++)
        UserMessageItem(id: '$i', turnId: '$i', status: 'completed', attachments: [file('$i')], text: ''),
    ];
    await tester.openChat([desk], find.byType(TimelineView));
    // 初始方形占位只能露出三四张，变成横图后能看见倒数第六张。
    await tester.waitFor(() => reads.contains('15'));
    expect(reads, isNot(contains('1')));
    expect(reads.toSet(), hasLength(reads.length));
  });

  group('已读', () {
    var seq = 1;
    setUp(() => seq = 1);

    /// 和电脑一样先推一轮结束的摘要，再补消息流。返回内容到了以后算不算看过。
    Future<bool> finish(WidgetTester tester, FakeDesk desk, Computer computer, int at) async {
      desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: at));
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == at);
      await tester.pump();
      expect(computer.unseen('s'), isTrue, reason: '内容还没到');
      desk.emit(ended(++seq, 't$at', at: at));
      await tester.waitFor(() => computer.conversation('s').timeline!.lastEnd?.turnId == 't$at');
      await tester.pump();
      return !computer.unseen('s');
    }

    testWidgets('看到末尾才算，往上翻时来的回复回到末尾才算', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [for (var i = 0; i < 25; i++) agent('a$i', '第 $i 段')];
      final computers = await tester.openChat([desk], find.text('第 24 段'));
      final computer = computers.all.first;
      await tester.waitFor(() => desk.credited.contains('s'));
      expect(await finish(tester, desk, computer, 1), isTrue);

      await tester.drag(find.byType(TimelineView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      // 分界线靠近第一条时，不能多滚出一屏空白。
      final view = find.byType(TimelineView);
      for (final cards in [true, false]) {
        computers.appearance.replyCards = cards;
        await tester.pumpAndSettle();
        if (!cards) {
          await tester.drag(view, const Offset(0, 300));
          await tester.pumpAndSettle();
        }
        final position = tester
            .state<ScrollableState>(find.descendant(of: view, matching: find.byType(Scrollable)).first)
            .position;
        position.jumpTo(position.minScrollExtent);
        await tester.pumpAndSettle();
        final top = tester.getTopLeft(find.byKey(const ValueKey('a0'))).dy - tester.getTopLeft(view).dy;
        expect(top, closeTo(tester.widget<TimelineView>(view).inset, 0.1));
      }
      expect(await finish(tester, desk, computer, 2), isFalse);
      await tester.tapOn(find.byTooltip('回到底部'));
      expect(computer.unseen('s'), isFalse);

      // 没看到末尾就返回，仍是未读。
      await tester.drag(find.byType(TimelineView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      expect(await finish(tester, desk, computer, 3), isFalse);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SessionPage), findsNothing);
      expect(computer.unseen('s'), isTrue);
    });

    testWidgets('App 在后台、被别的页面盖住、断线时都不算，恢复后才算', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.add(session('other', title: '另一个对话'))
        ..items['s'] = [agent('a', '[去看](tenon://session/other)')];
      final computer = (await tester.openChat([desk], find.text('去看'))).all.first;
      await tester.waitFor(() => desk.credited.contains('s'));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(await finish(tester, desk, computer, 1), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(computer.unseen('s'), isFalse);

      await tester.tapOn(find.text('去看'));
      expect(await finish(tester, desk, computer, 2), isFalse);
      await tester.tapOn(find.byTooltip('返回'));
      expect(computer.unseen('s'), isFalse);

      final restore = desk.cut();
      await tester.waitFor(() => computer.status != ConnectionStatus.open);
      desk
        ..credited.clear()
        ..activities = [activity('s', status: ExecutionStatus.completed, updatedAt: 3)];
      restore();
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == 3 && desk.credited.contains('s'));
      await tester.pump();
      expect(computer.unseen('s'), isTrue);
      desk.emit(ended(++seq, 'n', at: 3));
      await tester.waitFor(() => !computer.unseen('s'));
    });
  });
}
