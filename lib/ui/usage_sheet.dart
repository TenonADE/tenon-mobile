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
import 'fold.dart';
import 'item_rows.dart';
import 'quota_bar.dart';
import 'requests_page.dart';
import 'runtime_info.dart';
import 'theme.dart';
import 'tokens.gen.dart';

const _tabular = [FontFeature.tabularFigures()];

TextStyle _meta(BuildContext context, Color color, {FontWeight? weight}) =>
    context.sizes.meta(color, weight: weight).copyWith(fontFeatures: _tabular);

/// 镜像对话的额度由运行 Agent 的那台电脑提供。
Runtime? usageRuntime(Computer computer, Session session) {
  final remote = session.remote;
  return (remote == null ? computer : computer.peer(remote.peerId))?.runtimeById(session.runtimeId);
}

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
              final runtime = usageRuntime(widget.computer, widget.conversation.session ?? widget.session);
              final windows = runtime?.quota?.windows ?? const [];
              final records = _supported ? _history.records : const <UsageRecord>[];
              final overview = _supported ? _history.overview : null;
              final turnId = timeline?.activeTurnId ?? timeline?.lastEnd?.turnId;
              final turn = turnId == null || overview?.turnId == turnId ? overview?.turn : null;
              final cost = _supported ? timeline?.usage?.costUsd : null;
              final showContext = timeline?.context != null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showContext) _Context(timeline, details: _supported),
                  if (windows.isNotEmpty)
                    _Quota(capitalize(runtime!.harness), windows, first: !showContext, roomy: roomy),
                  if (records.isNotEmpty || overview?.total != null || _history.incomplete)
                    _Requests(records, turn, () => openRequests(context, widget.computer, widget.session)),
                  if (overview?.total != null || cost != null)
                    _Tokens(overview, turn, timeline, cost: cost, harness: runtime?.harness, roomy: roomy),
                  if (_history.incomplete)
                    Text(Strings.of(context).usageOld, style: _meta(context, context.colors.textTertiary)),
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
                  FoldCaret(_open, size: 16, color: color),
                  Expanded(child: Text(widget.title, style: _meta(context, color))),
                ],
              ),
            ),
          ),
        ),
        Fold(
          open: _open,
          builder: (context) => Padding(padding: const EdgeInsets.only(left: 20), child: widget.builder(context)),
        ),
      ],
    );
  }
}

class _Context extends StatelessWidget {
  const _Context(this.timeline, {required this.details});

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
        if (details &&
            ((usage?.context?.isNotEmpty ?? false) ||
                usage?.contextAutoCompactTokens != null ||
                usage?.contextReserveTokens != null ||
                usage?.cacheTtlSeconds != null && usage?.lastRequestAt != null))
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
                if (usage?.contextReserveTokens case final reserved?)
                  _Line(strings.usageReserve, compactTokens(reserved)),
                if (usage?.contextAutoCompactTokens case final at?) _Line(strings.usageCompactAt, compactTokens(at)),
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
String quotaLabel(Strings strings, String label) => label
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
                        Text(quotaLabel(strings, window.label), style: _meta(context, colors.textPrimary)),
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
  const _Tokens(
    this.overview,
    this.turn,
    this.timeline, {
    required this.cost,
    required this.harness,
    required this.roomy,
  });

  final SessionUsageOverview? overview;
  final UsageMetrics? turn;
  final Timeline? timeline;
  final num? cost;
  final String? harness;
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final total = overview?.total;
    final metrics = <(String, String? Function(UsageMetrics))>[
      (strings.usageInput, (sum) => compactTokens(sum.input)),
      if (total?.output != null) (strings.usageOutput, (sum) => sum.output == null ? null : compactTokens(sum.output!)),
      if (total?.hitRate != null)
        (strings.usageCached, (sum) => sum.hitRate == null ? null : formatPercent(sum.hitRate!)),
    ];
    final sums = [
      if (turn != null) (strings.usageTurn, turn),
      if (turn?.requests != total?.requests) (strings.usageTask, total),
    ];
    Widget head(String text, {bool top = false}) => Text(
      text,
      textAlign: top ? TextAlign.end : TextAlign.start,
      style: _meta(context, top ? colors.textTertiary : colors.textSecondary),
    );
    Widget value((String, UsageMetrics?) sum, (String, String? Function(UsageMetrics)) metric) {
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
        if (total != null)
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
          if (turn case final current?)
            [
              strings.usageTurnCalls(current.requests),
              if ((current.subagentRequests ?? 0) > 0) strings.usageChildCalls(current.subagentRequests!),
            ].join(' · '),
          if (total != null && total.partialOutput && total.output != null) strings.usagePartialOutput,
          if (overview?.limited == true) strings.usageKept(keptRequests),
        ])
          Padding(
            padding: const EdgeInsets.only(top: SpaceTokens.space4),
            child: Text(note, style: _meta(context, colors.textTertiary)),
          ),
      ],
    );
  }
}

String _timingText(Strings strings, num ms) {
  if (ms < 100) return '${ms.round()} ms';
  if (ms < 60000) return strings.usageSeconds((ms / 1000).toStringAsFixed(1));
  return elapsedText(strings, Duration(milliseconds: ms.round()));
}

/// 一次请求的两行说明，缺的项不写。
(List<String> timing, List<String> tokens) _describe(Strings strings, UsageRecord record) {
  final request = record.request;
  final hitRate = request.cacheReadTokens != null && request.totalInput > 0
      ? request.cacheReadTokens! / request.totalInput
      : null;
  final input = compactTokens(request.totalInput);
  String seconds(int ms) => _timingText(strings, ms);
  return (
    [
      formatQuotaTime(strings, request.at),
      if (request.speed case final speed?) strings.usageTokenSpeed(formatSpeed(speed)) else strings.usageNotMeasured,
      if (request.firstTokenMs case final ms?) strings.usageFirstToken(seconds(ms)),
      if (request.subagent == true) strings.usageSubagent,
      if (request.calls case final calls? when calls > 0) strings.usageCalls(calls),
      ?request.model,
    ],
    [
      hitRate == null ? strings.usageInputOnly(input) : strings.usageInputHit(input, formatPercent(hitRate)),
      if (request.outputTokens case final output?) strings.usageOutputOnly(output),
      if (request.durationMs case final ms? when ms >= 50) strings.usageTook(seconds(ms)),
    ],
  );
}

/// 同一列对应同一次请求，生成速度向上、首字等待向下。点选或滑动只改变读数。
class _Requests extends StatefulWidget {
  const _Requests(this.records, this.turn, this.open);

  final List<UsageRecord> records;
  final UsageMetrics? turn;
  final VoidCallback open;

  @override
  State<_Requests> createState() => _RequestsState();
}

class _RequestsState extends State<_Requests> {
  UsageRecord? _picked;
  static const _height = 36.0;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final shown = widget.records.reversed.toList();
    final turn = widget.turn;
    final n = (turn?.requests ?? 0) - (turn?.subagentRequests ?? 0);
    final selected = _picked == null ? -1 : shown.indexWhere((r) => sameRecord(r, _picked!));
    // 新记录挤出已选请求时，保留该列直到用户重新点选。
    if (_picked != null && selected < 0 && shown.isNotEmpty) shown[0] = _picked!;
    final at = _picked == null ? shown.length - 1 : max(0, selected);
    final fastest = shown.fold(0.0, (v, r) => max(v, r.request.speed ?? 0));
    final longest = shown.fold(1, (v, r) => max(v, r.request.waitMs ?? 0));
    final texts = [for (final record in shown) _describe(strings, record)];

    Widget line(List<String> parts, Color color) => Wrap(
      spacing: SpaceTokens.space4,
      children: [
        for (final (index, part) in parts.indexed)
          Text(index == parts.length - 1 ? part : '$part ·', style: _meta(context, color)),
      ],
    );
    Widget stat(String label, Color color, int? measured, String? value) => Row(
      spacing: SpaceTokens.space8,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: const SizedBox.square(dimension: SpaceTokens.space8),
        ),
        Expanded(child: Text(label, style: _meta(context, colors.textSecondary))),
        if (measured != null && measured != n)
          Text(strings.usageMeasured(measured), style: _meta(context, colors.textTertiary)),
        if (value != null)
          Text(value, style: _meta(context, colors.textPrimary, weight: FontWeight.w600))
        else
          Text("–", style: _meta(context, colors.textTertiary)),
      ],
    );
    Widget bar(double? ratio, bool up, Color color) => Container(
      height: _height,
      alignment: up ? Alignment.bottomCenter : Alignment.topCenter,
      child: Container(
        height: ratio == null ? SpaceTokens.space4 : max(2.0, ratio * _height),
        width: ratio == null ? SpaceTokens.space4 : double.infinity,
        decoration: BoxDecoration(
          color: ratio == null ? colors.textTertiary : color,
          borderRadius: BorderRadius.vertical(
            top: up ? TenonRadius.sm.topLeft : Radius.zero,
            bottom: up ? Radius.zero : TenonRadius.sm.bottomLeft,
          ),
        ),
      ),
    );
    void pick(int index) => setState(() => _picked = shown[index]);
    Widget column(int index) {
      final request = shown[index].request;
      final (timing, tokens) = texts[index];
      return Semantics(
        button: true,
        selected: index == at,
        label: [...timing, ...tokens].join(' · '),
        onTap: () => pick(index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: SpaceTokens.space4),
          decoration: BoxDecoration(color: index == at ? colors.selected : null, borderRadius: TenonRadius.sm),
          child: Column(
            spacing: 2,
            children: [
              bar(request.speed == null || fastest == 0 ? null : request.speed! / fastest, true, colors.running),
              bar(request.waitMs == null ? null : request.waitMs! / longest, false, colors.textTertiary),
            ],
          ),
        ),
      );
    }

    return _Section(
      strings.usagePerformance,
      aside: TextButton(
        style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
        onPressed: widget.open,
        child: Text(strings.requestAnalysis, style: context.sizes.ui(colors.link)),
      ),
      children: [
        if (shown.isEmpty)
          Text(strings.usageNoTiming, style: _meta(context, colors.textTertiary))
        else ...[
          stat(
            strings.usageSpeed,
            colors.running,
            turn?.timedRequests,
            turn?.speed == null ? null : strings.usageTokenSpeed(formatSpeed(turn!.speed!)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: SpaceTokens.space4),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = min(40.0, constraints.maxWidth / shown.length);
                void touch(Offset point) => pick((point.dx / width).floor().clamp(0, shown.length - 1));
                return Align(
                  alignment: Alignment.centerLeft,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    dragStartBehavior: DragStartBehavior.down,
                    onTapUp: (details) => touch(details.localPosition),
                    onHorizontalDragStart: (details) => touch(details.localPosition),
                    onHorizontalDragUpdate: (details) => touch(details.localPosition),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [for (var i = 0; i < shown.length; i++) SizedBox(width: width, child: column(i))],
                    ),
                  ),
                );
              },
            ),
          ),
          stat(
            strings.usageLatency,
            colors.textTertiary,
            turn?.waitRequests,
            turn?.firstTokenMs == null ? null : _timingText(strings, turn!.firstTokenMs!),
          ),
          Text(strings.usageRecentMain(shown.length), style: _meta(context, colors.textTertiary)),
          const SizedBox(height: SpaceTokens.space8),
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
        ],
      ],
    );
  }
}
