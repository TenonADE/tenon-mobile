import 'dart:convert';
import 'dart:math';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as codec;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/picture.dart';
import 'package:tenon_mobile/ui/project_sheet.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_picker.dart';

void main() {
  /// 打开 [project] 的编辑弹层。
  Future<FakeDesk> open(
    WidgetTester tester,
    Project project, {
    bool displaySettings = true,
    bool projectAvatars = true,
  }) async {
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..displaySettings = displaySettings
      ..projectAvatars = projectAvatars
      ..projects = [project];
    tester.usePhone();
    final Computers computers = await tester.pairWith([desk]);
    await tester.pumpWidget(
      MaterialApp(
        theme: tenonTheme(computers.appearance, Brightness.light),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showProjectSheet(context, computers.all.first, project),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.waitFor(() => computers.all.first.sessions != null);
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return desk;
  }

  Iterable<Map<String, Object?>> updates(FakeDesk desk) =>
      desk.commands.whereType<UpdateProject>().map((command) => command.toJson()..remove('type'));

  bool canSave(WidgetTester tester) =>
      tester.widget<TextButton>(find.widgetWithText(TextButton, '保存')).onPressed != null;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
  }

  Future<Map<String, Object?>> save(WidgetTester tester, FakeDesk desk) async {
    await tester.tap(find.text('保存'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('编辑项目'), findsNothing);
    return updates(desk).single;
  }

  const plain = Project(id: 'p', deviceId: 'host', name: 'tenon', path: '/tenon');
  Finder field(String label) => find.widgetWithText(TextField, label);

  testWidgets('只发改过的：名称和文字；文字最多两个字', (tester) async {
    final desk = await open(tester, plain);
    expect(find.textContaining('“Te”'), findsOneWidget);
    await tester.enterText(field('名称'), ' ');
    await tester.pump();
    expect(canSave(tester), isFalse);
    await tester.enterText(field('名称'), 'tenon 手机');
    await tester.enterText(field('头像文字'), '👨‍👩‍👧周报');
    await tester.pump();
    expect(tester.widget<TextField>(field('头像文字')).controller!.text, '👨‍👩‍👧周');
    expect(await save(tester, desk), {
      'projectId': 'p',
      'name': 'tenon 手机',
      'avatar': {'type': 'text', 'text': '👨‍👩‍👧周'},
    });
  });

  testWidgets('没有改动时保存只关闭；换种类不动以前选过的颜色', (tester) async {
    final desk = await open(
      tester,
      const Project(
        id: 'p',
        deviceId: 'host',
        name: 'tenon',
        path: '/tenon',
        color: 'pink',
        avatar: TextAvatar(text: '周'),
      ),
    );
    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('编辑项目'), findsNothing);
    expect(updates(desk), isEmpty);
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tap(tester, find.text('图标'));
    // 第一次打开要读一次清单。
    await tester.pump();
    await tap(tester, find.bySemanticsLabel('火箭'));
    expect(await save(tester, desk), {
      'projectId': 'p',
      'icon': {'type': 'builtin', 'name': 'rocket'},
    });
  });

  testWidgets('图标按类别分组，选中的标出来，每个都够大', (tester) async {
    final desk = await open(
      tester,
      const Project(
        id: 'p',
        deviceId: 'host',
        name: 'tenon',
        path: '/tenon',
        icon: BuiltinIcon(name: 'rocket', color: 'red'),
      ),
    );
    for (final group in ['开发', '文件和办公', '设计和制作', '商业', '影音和娱乐', '生活', '出行', '动物和自然']) {
      expect(find.text(group), findsOneWidget);
    }
    Finder choice(String label) =>
        find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.label == label);
    bool selected(String label) => tester.widget<Semantics>(choice(label)).properties.selected!;
    expect((selected('火箭'), selected('外星人')), (true, false));
    expect(find.byTooltip('外星人'), findsOneWidget);
    final size = tester.getSize(choice('外星人'));
    expect(size.shortestSide, greaterThanOrEqualTo(44));
    await tap(tester, choice('外星人'));
    expect((selected('火箭'), selected('外星人')), (false, true));
    expect(await save(tester, desk), {
      'projectId': 'p',
      'icon': {'type': 'builtin', 'name': 'alien'},
    });
  });

  testWidgets('表情可以用键盘输入，只留最后一个', (tester) async {
    final desk = await open(tester, plain);
    await tap(tester, find.text('表情'));
    await tester.enterText(field('其他表情'), '周报');
    await tester.pump();
    expect(find.text('周报'), findsNothing);
    await tester.enterText(field('其他表情'), 'a🦊🇨🇳');
    await tester.pump();
    expect(await save(tester, desk), {
      'projectId': 'p',
      'icon': {'type': 'emoji', 'emoji': '🇨🇳'},
    });
  });

  testWidgets('恢复默认时图标和头像都清掉，不动以前选过的颜色', (tester) async {
    final desk = await open(
      tester,
      const Project(
        id: 'p',
        deviceId: 'host',
        name: 'tenon',
        path: '/tenon',
        color: 'pink',
        icon: BuiltinIcon(name: 'rocket'),
      ),
    );
    await tap(tester, find.text('恢复默认头像'));
    expect(await save(tester, desk), {'projectId': 'p', 'icon': null, 'avatar': null});
  });

  testWidgets('旧版电脑只能改名称、图标和表情，不发头像', (tester) async {
    final desk = await open(
      tester,
      const Project(
        id: 'p',
        deviceId: 'host',
        name: 'tenon',
        path: '/tenon',
        icon: EmojiIcon(emoji: '🎯'),
      ),
      projectAvatars: false,
    );
    expect(find.textContaining('版本较旧'), findsOneWidget);
    for (final text in ['文字', '图片']) {
      expect(find.text(text), findsNothing);
    }
    await tap(tester, find.text('恢复默认头像'));
    expect(await save(tester, desk), {'projectId': 'p', 'icon': null});
  });

  testWidgets('电脑不支持改名称和头像时打开就锁住，说明原因', (tester) async {
    await open(tester, plain, displaySettings: false);
    expect(find.textContaining('版本太旧'), findsOneWidget);
    expect(canSave(tester), isFalse);
  });

  testWidgets('改到一半断线时锁住，说明原因', (tester) async {
    final desk = await open(tester, plain);
    expect(canSave(tester), isTrue);
    await tester.runAsync(() async {
      await desk.host.close();
      await desk.host.sockets.last.close();
    });
    await tester.waitFor(() => find.textContaining('连上后才能改').evaluate().isNotEmpty);
    expect(canSave(tester), isFalse);
  });

  testWidgets('保存失败时留在弹层里，说明原因', (tester) async {
    final desk = await open(tester, plain);
    desk.answer = (request) => request.command is UpdateProject
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'NotFound', message: '项目已移除'),
          )
        : null;
    await tester.enterText(field('名称'), '周报');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.waitFor(() => find.textContaining('项目已移除').evaluate().isNotEmpty);
    expect(canSave(tester), isTrue);
  });

  testWidgets('选图片：可以拖动和缩放，上传正方形', (tester) async {
    final desk = await open(tester, plain);
    // 左红右蓝。
    final photo = codec.Image(width: 600, height: 300);
    for (final pixel in photo) {
      pixel.setRgb(pixel.x < 300 ? 255 : 0, 0, pixel.x < 300 ? 0 : 255);
    }
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = FakePicker(Uint8List.fromList(const [1, 2, 3]));
    addTearDown(() => FilePickerPlatform.instance = before);
    await tap(tester, find.text('图片'));
    expect(canSave(tester), isFalse);
    await tap(tester, find.text('从相册选择'));
    await tester.waitFor(() => find.textContaining('打不开').evaluate().isNotEmpty);
    FilePickerPlatform.instance = FakePicker(codec.encodePng(photo));
    await tap(tester, find.text('从相册选择'));
    await tester.waitFor(() => canSave(tester));
    expect(find.textContaining('256×256'), findsOneWidget);
    // 往右拖，露出左边的红色。
    await tester.drag(find.byKey(const ValueKey('crop')), const Offset(300, 0));
    await tester.pump();
    await tester.waitFor(() => canSave(tester));
    final update = await save(tester, desk);
    expect(update.keys, ['projectId', 'avatar']);
    final sent = codec.decodeImage(base64Decode((update['avatar']! as Map)['data'] as String))!;
    expect((sent.width, sent.height), (256, 256));
    expect(sent.getPixel(250, 128).r, 255);
  });

  testWidgets('压缩到 64 KB 以内，小图不放大', (tester) async {
    await tester.runAsync(() async {
      final random = Random(1);
      final noise = codec.Image(width: 900, height: 500);
      for (final pixel in noise) {
        pixel.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
      }
      final image = await openPicture(codec.encodePng(noise), longest: 2048);
      final (:bytes, :size) = await encodeAvatar(image, centerOf(image));
      expect(bytes.length, lessThanOrEqualTo(avatarLimit));
      final sent = codec.decodeImage(bytes)!;
      expect((sent.width, sent.height), (size, size));
      final small = await openPicture(codec.encodePng(codec.Image(width: 80, height: 60)), longest: 2048);
      expect((await encodeAvatar(small, centerOf(small))).size, 60);
      final edge = clampCrop(image, (center: const Offset(-50, 9999), zoom: 9));
      expect(edge.zoom, maxZoom);
      expect(cropRect(image, edge).left, 0);
      expect(cropRect(image, edge).bottom, 500);
    });
  });
}
