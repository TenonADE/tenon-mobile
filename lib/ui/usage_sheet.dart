import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/timeline.dart';
import '../state/usage.dart';
import 'choose.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'quota_bar.dart';
import 'requests_page.dart';
import 'runtime_info.dart';
import 'theme.dart';
import 'tokens.gen.dart';

const _tabular = [FontFeature.tabularFigures()];

TextStyle _meta(BuildContext context, Color color, {FontWeight? weight}) =>
    context.sizes.meta(color, weight: weight).copyWith(fontFeatures: _tabular);

/// 用量明细：先给上下文和额度的结论，再是 token 合计和最近的请求。Agent 没有报告的数据不显示。
class UsageSheet extends StatefulWidget {
  const UsageSheet(this.computer, this.conversation, this.session, {super.key});

  final Computer computer;
  final Conversation conversation;
  final Session session;

  static Future<void> show(BuildContext context, Computer computer, Conversation conversation, Session session) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        builder: (_) => UsageSheet(computer, conversation, session),
      );

  @override
  State<UsageSheet> createState() => _UsageSheetState();
}

class _UsageSheetState extends State<UsageSheet> {
  late final _history = widget.computer.usageOf(widget.session.id);
  late final _changes = Listenable.merge([widget.conversation, ...widget.computer.all()]);
  Object? _loaded;

  /// 旧版电脑没有请求历史，只显示上下文和额度。
  bool get _supported => widget.computer.client.supports((features) => features.usageHistory);

  /// 对话用的 Agent。镜像对话的 Agent 在另一台电脑上。
  Runtime? get _runtime {
    final Computer(:sessions, :peer) = widget.computer;
    final Session(:remote, :runtimeId) =
        sessions?.where((item) => item.id == widget.session.id).firstOrNull ?? widget.session;
    return (remote == null ? widget.computer : peer(remote.peerId))?.runtimeById(runtimeId);
  }

  @override
  void initState() {
    super.initState();
    _changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _changes.removeListener(_load);
    super.dispose();
  }

  /// 打开、重连、有新用量、一轮开始或结束时读取。
  void _load() {
    final Conversation(:live, :timeline) = widget.conversation;
    final now = (live && _supported, timeline?.usage, timeline?.activeTurnId);
    if (now == _loaded) return;
    _loaded = now;
    if (now.$1) unawaited(_history.load());
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 小屏或大字号时，表格换成放得下的排法。
          final em = MediaQuery.textScalerOf(context).scale(context.sizes.meta(Colors.black).fontSize!);
          final roomy = constraints.maxWidth >= em * 24;
          return ListenableBuilder(
            listenable: Listenable.merge([_changes, _history]),
            builder: (context, _) {
              final timeline = widget.conversation.timeline;
              final runtime = _runtime;
              final windows = runtime?.quota?.windows ?? const [];
              final records = _supported ? _history.records : const <UsageRecord>[];
              final cost = _supported ? timeline?.usage?.costUsd : null;
              final showContext = _supported || timeline?.context != null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showContext) _Context(widget.computer, widget.session.id, timeline, details: _supported),
                  if (windows.isNotEmpty)
                    _Quota(capitalize(runtime!.harness), windows, first: !showContext, roomy: roomy),
                  if (records.isNotEmpty || cost != null)
                    _Tokens(records, timeline, cost: cost, harness: runtime?.harness, roomy: roomy),
                  if (records.isNotEmpty)
                    _Requests(records, (record) => openRequests(context, widget.computer, widget.session, record)),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

/// [aside] 写在标题右边。
class _Section extends StatelessWidget {
  const _Section(this.title, {this.aside, this.first = false, required this.children});

  final String title;
  final Widget? aside;
  final bool first;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      margin: EdgeInsets.only(top: first ? 0 : SpaceTokens.space16),
      padding: EdgeInsets.only(top: first ? 0 : SpaceTokens.space16),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: colors.borderSubtle)),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: SpaceTokens.space12,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
              ),
              ?aside,
            ],
          ),
          const SizedBox(height: SpaceTokens.space4),
          ...children,
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: SpaceTokens.space4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpaceTokens.space12,
      children: [
        Expanded(child: Text(label, style: _meta(context, context.colors.textSecondary))),
        Text(value, style: _meta(context, context.colors.textPrimary)),
      ],
    ),
  );
}

/// 点标题展开或收起，默认收起。
class _Disclosure extends StatefulWidget {
  const _Disclosure(this.title, {required this.builder});

  final String title;
  final WidgetBuilder builder;

  @override
  State<_Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<_Disclosure> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.textSecondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            borderRadius: TenonRadius.sm,
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                spacing: SpaceTokens.space4,
                children: [
                  LineIcon(_open ? LineIcons.caretDown : LineIcons.caretRight, size: 16, color: color),
                  Expanded(child: Text(widget.title, style: _meta(context, color))),
                ],
              ),
            ),
          ),
        ),
        if (_open) Padding(padding: const EdgeInsets.only(left: 20), child: widget.builder(context)),
      ],
    );
  }
}

class _Context extends StatelessWidget {
  const _Context(this.computer, this.sessionId, this.timeline, {required this.details});

  final Computer computer;
  final String sessionId;
  final Timeline? timeline;
  final bool details;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final usage = timeline?.usage;
    return _Section(
      strings.contextUsage,
      first: true,
      children: [
        if (timeline?.context case final occupied?) ...[
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: formatPercent(occupied.ratio),
                  // 占用正常时用正文的颜色，偏高和接近用尽才改色。
                  style: context.sizes
                      .page(occupied.ratio > 0.7 ? quotaColor(colors, occupied.ratio) : colors.textPrimary)
                      .copyWith(fontFeatures: _tabular),
                ),
                TextSpan(
                  text: ' \u00a0${compactTokens(occupied.used)}\u00a0/\u00a0${compactTokens(occupied.limit)}',
                  style: _meta(context, colors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: SpaceTokens.space4),
          QuotaBar(ratio: occupied.ratio),
        ],
        if (details)
          _Disclosure(
            strings.usageDetails,
            builder: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Claude 返回的分类名是英文，不认识的保留原文。
                for (final ContextCategory(:name, :tokens) in usage?.context ?? const <ContextCategory>[])
                  _Line(strings.usagePart(name.replaceAll(' ', ''), name), compactTokens(tokens)),
                if (usage case UsageUpdated(:final cacheTtlSeconds?, :final lastRequestAt?))
                  _CacheExpiry(DateTime.fromMillisecondsSinceEpoch(lastRequestAt + cacheTtlSeconds * 1000)),
                _Disclosure(strings.injectedTitle, builder: (_) => Injected(computer, sessionId)),
              ],
            ),
          ),
      ],
    );
  }
}

class _CacheExpiry extends StatefulWidget {
  const _CacheExpiry(this.at);

  final DateTime at;

  @override
  State<_CacheExpiry> createState() => _CacheExpiryState();
}

class _CacheExpiryState extends State<_CacheExpiry> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final left = widget.at.difference(DateTime.now());
    return _Line(
      strings.usageCache,
      left > Duration.zero ? strings.usageCacheLeft(elapsedText(strings, left)) : strings.usageCacheExpired,
    );
  }
}

/// Tenon 发给 Agent 的工具和说明占了多少上下文。展开时才读取，按用途合并。
class Injected extends StatefulWidget {
  const Injected(this.computer, this.sessionId, {super.key});

  final Computer computer;
  final String sessionId;

  @override
  State<Injected> createState() => InjectedState();
}

class InjectedState extends State<Injected> {
  late Future<SessionInjections> _result = _read();
  bool _disconnected = false;

  @override
  void initState() {
    super.initState();
    widget.computer.addListener(_retry);
  }

  @override
  void dispose() {
    widget.computer.removeListener(_retry);
    super.dispose();
  }

  Future<SessionInjections> _read() async {
    try {
      return await widget.computer.client.request(GetSessionInjections(sessionId: widget.sessionId));
    } on Disconnected {
      _disconnected = true;
      rethrow;
    }
  }

  /// 断线时没读到的，重连后再读。
  void _retry() {
    if (!_disconnected || widget.computer.status != ConnectionStatus.open) return;
    _disconnected = false;
    setState(() {
      _result = _read();
    });
  }

  String _purpose(Strings strings, Injection item) {
    if (item.name == 'roleInstructions') return strings.injectedRole;
    if (item.source.startsWith('plugin:')) {
      final id = item.source.substring('plugin:'.length);
      return widget.computer.pluginName(id, strings.localeName) ?? id;
    }
    if (item.name == 'handoff') return strings.injectedHandoff;
    return item.kind == 'mcpTool' ? strings.injectedTools : strings.injectedGuide;
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return FutureBuilder(
      future: _result,
      builder: (context, result) {
        final sums = <String, int>{};
        for (final item in result.data?.items ?? const <Injection>[]) {
          sums.update(
            _purpose(strings, item),
            (sum) => sum + item.estimatedTokens,
            ifAbsent: () => item.estimatedTokens,
          );
        }
        final sorted = sums.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (result.error case final error?)
              Text(
                strings.injectedFailed(error is Disconnected ? strings.stateReconnecting : '$error'),
                style: _meta(context, colors.error),
              )
            else if (result.data case final data?) ...[
              for (final MapEntry(key: label, value: tokens) in sorted) _Line(label, compactTokens(tokens)),
              if (sorted.length != 1) _Line(strings.injectedTotal, compactTokens(data.totalEstimatedTokens)),
            ] else
              Text(strings.injectedLoading, style: _meta(context, colors.textSecondary)),
            const SizedBox(height: SpaceTokens.space4),
            Text(strings.injectedNote, style: _meta(context, colors.textTertiary)),
          ],
        );
      },
    );
  }
}

/// 电脑给的额度名称是英文，前面可能带额度池，例如 `codex · 5 hours`。逐段翻译，不认识的保留原文。
String _quotaLabel(Strings strings, String label) => label
    .split(' · ')
    .map(
      (part) =>
          strings.quotaLabel(part.replaceAll(RegExp('[^A-Za-z]'), ''), '${int.tryParse(part.split(' ').first)}', part),
    )
    .join(' · ');

class _Quota extends StatelessWidget {
  const _Quota(this.name, this.windows, {required this.first, required this.roomy});

  final String name;
  final List<QuotaWindow> windows;
  final bool first;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    String? rest(QuotaWindow window) {
      final parts = [
        if (window case QuotaWindow(usedRatio: null, :final remaining?))
          strings.quotaRemaining(formatQuotaAmount(remaining, window.unit)),
        if (window.resetsAt case final at?) strings.quotaResetsAt(formatQuotaTime(strings, at)),
      ];
      return parts.isEmpty ? null : parts.join(' · ');
    }

    Widget cell(Widget? child, {double left = SpaceTokens.space8}) => Padding(
      padding: EdgeInsets.only(top: SpaceTokens.space4, left: left),
      child: child,
    );
    return _Section(
      strings.usageQuotaOf(name),
      first: first,
      aside: Text(
        strings.usageUpdatedAt(formatQuotaTime(strings, windows.map((window) => window.updatedAt).reduce(min))),
        style: _meta(context, colors.textTertiary),
      ),
      children: [
        Table(
          columnWidths: const {0: FlexColumnWidth()},
          defaultColumnWidth: const IntrinsicColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            for (final window in windows)
              TableRow(
                children: [
                  cell(
                    left: 0,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_quotaLabel(strings, window.label), style: _meta(context, colors.textPrimary)),
                        if (!roomy)
                          if (rest(window) case final rest?) Text(rest, style: _meta(context, colors.textTertiary)),
                      ],
                    ),
                  ),
                  cell(switch (window.usedRatio) {
                    null => null,
                    final ratio => QuotaBar(ratio: ratio, width: SpaceTokens.space32),
                  }),
                  cell(switch (window.usedRatio) {
                    null => null,
                    final ratio => Text(
                      formatPercent(ratio),
                      textAlign: TextAlign.end,
                      style: _meta(context, quotaColor(colors, ratio), weight: FontWeight.w600),
                    ),
                  }),
                  if (roomy)
                    cell(
                      Text(rest(window) ?? '', textAlign: TextAlign.end, style: _meta(context, colors.textTertiary)),
                    ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _Tokens extends StatelessWidget {
  const _Tokens(this.records, this.timeline, {required this.cost, required this.harness, required this.roomy});

  final List<UsageRecord> records;
  final Timeline? timeline;
  final num? cost;
  final String? harness;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final total = UsageTotal(records);
    final turnId = timeline?.activeTurnId ?? timeline?.lastEnd?.turnId;
    final latest = records.where((record) => record.turnId == turnId).toList();
    final turn = latest.isEmpty ? null : UsageTotal(latest);
    final metrics = <(String, String? Function(UsageTotal))>[
      (strings.usageInput, (sum) => compactTokens(sum.input)),
      if (total.output != null) (strings.usageOutput, (sum) => sum.output == null ? null : compactTokens(sum.output!)),
      if (total.hitRate != null)
        (strings.usageCached, (sum) => sum.hitRate == null ? null : formatPercent(sum.hitRate!)),
      if (total.speed != null) (strings.usageSpeedUnit, (sum) => sum.speed == null ? null : formatSpeed(sum.speed!)),
    ];
    final sums = [(strings.usageTurn, turn), (strings.usageTask, total)];
    Widget head(String text, {bool top = false}) => Text(
      text,
      textAlign: top ? TextAlign.end : TextAlign.start,
      style: _meta(context, top ? colors.textTertiary : colors.textSecondary),
    );
    Widget value((String, UsageTotal?) sum, (String, String? Function(UsageTotal)) metric) {
      final text = (sum.$2 == null ? null : metric.$2(sum.$2!)) ?? '–';
      return Text(
        text,
        semanticsLabel: '${sum.$1} ${metric.$1} $text',
        textAlign: TextAlign.end,
        style: _meta(context, colors.textPrimary),
      );
    }

    final rows = [
      if (roomy) ...[
        [const SizedBox(), for (final metric in metrics) head(metric.$1, top: true)],
        for (final sum in sums) [head(sum.$1), for (final metric in metrics) value(sum, metric)],
      ] else ...[
        [const SizedBox(), for (final sum in sums) head(sum.$1, top: true)],
        for (final metric in metrics) [head(metric.$1), for (final sum in sums) value(sum, metric)],
      ],
    ];
    return _Section(
      strings.usageTokens,
      children: [
        if (records.isNotEmpty)
          Table(
            columnWidths: const {0: FlexColumnWidth(1.3)},
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              for (final row in rows)
                TableRow(
                  children: [
                    for (final cell in row)
                      Padding(
                        padding: const EdgeInsets.only(top: SpaceTokens.space4),
                        child: cell,
                      ),
                  ],
                ),
            ],
          ),
        // 费用算到哪里为止：Pi 每次启动都从零累计，其他 Agent 整理对话或换 Agent 后重新计算。
        if (cost case final cost?)
          _Line(
            harness == 'pi'
                ? strings.usageCostRun
                : timeline!.refreshed
                ? strings.usageCostSince
                : strings.usageCost,
            formatCost(cost),
          ),
        for (final note in [
          if (total.partialOutput && total.output != null) strings.usagePartialOutput,
          if (records.length >= keptRequests) strings.usageKept(keptRequests),
        ])
          Padding(
            padding: const EdgeInsets.only(top: SpaceTokens.space4),
            child: Text(note, style: _meta(context, colors.textTertiary)),
          ),
      ],
    );
  }
}

/// 一次请求的两行说明，缺的项不写。
(List<String> timing, List<String> tokens) _describe(Strings strings, UsageRecord record) {
  final request = record.request;
  final hitRate = UsageTotal([record]).hitRate;
  final input = compactTokens(request.totalInput);
  String seconds(int ms) => ms < 60000
      ? strings.usageSeconds((ms / 1000).toStringAsFixed(1))
      : elapsedText(strings, Duration(milliseconds: ms));
  return (
    [
      formatQuotaTime(strings, request.at),
      if (request.speed case final speed?) strings.usageTokenSpeed(formatSpeed(speed)),
      if (request.firstTokenMs case final ms?) strings.usageFirstToken(seconds(ms)),
      if (request.subagent == true) strings.usageSubagent,
      if (request.calls case final calls? when calls > 0) strings.usageCalls(calls),
      ?request.model,
    ],
    [
      hitRate == null ? strings.usageInputOnly(input) : strings.usageInputHit(input, formatPercent(hitRate)),
      if (request.outputTokens case final output?) strings.usageOutputOnly(output),
      if (request.durationMs case final ms?) strings.usageTook(seconds(ms)),
    ],
  );
}

/// 最近的请求，从旧到新，每列上面是速度，下面是输入。点选或左右滑动逐次看，默认是最新一次。
class _Requests extends StatefulWidget {
  const _Requests(this.records, this.open);

  final ValueChanged<UsageRecord?> open;

  /// 从新到旧，至少一条。
  final List<UsageRecord> records;

  @override
  State<_Requests> createState() => _RequestsState();
}

class _RequestsState extends State<_Requests> {
  /// 图里最多画这么多次请求。
  static const _most = 24;
  static const _speedHeight = 32.0;
  static const _inputHeight = 40.0;

  /// 用户正在看的那次，没选过时跟着最新一次。
  UsageRecord? _picked;

  /// 图里没画的较新请求数。新请求多到要把 [_picked] 挤出去时，图停在它那里。
  int _skip = 0;

  /// 滑动时图不动，松手后再尽量回到最新。
  void _pick(UsageRecord record, {bool sliding = false}) => setState(() {
    _picked = record;
    if (!sliding) _skip = 0;
  });

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final records = widget.records;
    final pickedAt = switch (_picked) {
      null => 0,
      final picked => max(0, records.indexWhere((record) => sameRecord(record, picked))),
    };
    _skip = pickedAt == 0 ? 0 : max(_skip, pickedAt - _most + 1);
    final shown = records.skip(_skip).take(_most).toList().reversed.toList();
    // 选中的那次请求，下面的说明和打开完整内容都用它。
    final current = records[pickedAt];
    final at = shown.indexOf(current);
    final highest = shown.map((record) => record.request.totalInput).reduce(max);
    final fastest = shown.map((record) => record.request.speed ?? 0).reduce(max);
    final texts = [for (final record in shown) _describe(strings, record)];

    // 放不下时在各项之间换行。
    Widget line(List<String> parts, Color color) => Wrap(
      spacing: SpaceTokens.space4,
      children: [
        for (final (index, part) in parts.indexed)
          Text(index == parts.length - 1 ? part : '$part ·', style: _meta(context, color)),
      ],
    );

    Widget label(String text, double height) => SizedBox(
      height: height,
      child: Align(
        alignment: Alignment.bottomLeft,
        widthFactor: 1,
        child: Text(text, style: _meta(context, colors.textTertiary)),
      ),
    );

    Widget column(int index) {
      final request = shown[index].request;
      final speed = fastest == 0 ? 0.0 : (request.speed ?? 0) / fastest * _speedHeight;
      final input = highest == 0 ? 0.0 : request.totalInput / highest * _inputHeight;
      final fresh = request.totalInput == 0 ? 0.0 : input * request.freshInput / request.totalInput;
      final (timing, tokens) = texts[index];
      return Semantics(
        button: true,
        selected: index == at,
        label: [...timing, ...tokens].join(' · '),
        onTap: () => _pick(shown[index]),
        child: Container(
          padding: const EdgeInsets.fromLTRB(2, SpaceTokens.space4, 2, 0),
          decoration: BoxDecoration(color: index == at ? colors.selected : null, borderRadius: TenonRadius.sm),
          child: Column(
            spacing: SpaceTokens.space4,
            children: [
              if (fastest > 0) _Bar(_speedHeight, [(speed, colors.textTertiary)]),
              // 新输入很少时也留一条看得见的边。
              _Bar(_inputHeight, [
                (max(2, fresh), colors.running),
                (max(0, input - max(2, fresh)), colors['text.disabled']),
              ]),
            ],
          ),
        ),
      );
    }

    Widget action(String label, UsageRecord? record) => TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: () => widget.open(record),
      child: Text(label, style: context.sizes.ui(colors.link)),
    );

    return _Section(
      strings.usageRequests,
      aside: action(strings.requestsAll, null),
      children: [
        Text(strings.usageInputHint, style: _meta(context, colors.textTertiary)),
        const SizedBox(height: SpaceTokens.space8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: SpaceTokens.space8,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpaceTokens.space4,
              children: [
                if (fastest > 0) label(strings.usageSpeed, _speedHeight),
                label(strings.usageInput, _inputHeight),
              ],
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = min(44.0, constraints.maxWidth / shown.length);
                  UsageRecord hit(Offset point) => shown[(point.dx / width).floor().clamp(0, shown.length - 1)];
                  // 柱子很窄，整块图都能点，按最近的一列算，点偏了可以接着滑。
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      dragStartBehavior: DragStartBehavior.down,
                      onTapUp: (details) => _pick(hit(details.localPosition)),
                      onHorizontalDragStart: (details) => _pick(hit(details.localPosition), sliding: true),
                      onHorizontalDragUpdate: (details) => _pick(hit(details.localPosition), sliding: true),
                      onHorizontalDragEnd: (_) => setState(() => _skip = 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var index = 0; index < shown.length; index++)
                            SizedBox(width: width, child: column(index)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: SpaceTokens.space8),
        // 按最长的一条留高度，换着看时抽屉不跳动。读屏从上面各列读到同样的内容。
        ExcludeSemantics(
          child: IndexedStack(
            index: at,
            children: [
              for (final (timing, tokens) in texts)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [line(timing, colors.textSecondary), line(tokens, colors.textPrimary)],
                ),
            ],
          ),
        ),
        Align(alignment: Alignment.centerRight, child: action(strings.requestContent, current)),
      ],
    );
  }
}

/// 高 [height] 的一格里靠下的一根柱子，[parts] 从上到下是各段的高度和颜色。
class _Bar extends StatelessWidget {
  const _Bar(this.height, this.parts);

  final double height;
  final List<(double, Color)> parts;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    constraints: const BoxConstraints(maxWidth: SpaceTokens.space16),
    alignment: Alignment.bottomCenter,
    child: ClipRRect(
      borderRadius: BorderRadius.vertical(top: TenonRadius.sm.topLeft),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final (height, color) in parts) Container(height: height, color: color)],
      ),
    ),
  );
}
