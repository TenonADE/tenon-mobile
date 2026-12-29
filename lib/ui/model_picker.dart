import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/model_config.dart';
import 'choose.dart';
import 'fold.dart';
import 'harness_mark.dart';
import 'segments.dart';
import 'theme.dart';

/// 不设上限的一档，不在滑杆上，单独一个按钮。
const _endless = 'persistent';

/// 模型多到要翻找时才给搜索框。
const searchModelsFrom = 9;

/// 取值不超过这么多时一排放下。
const _segmentsTo = 4;

/// 选模型的几行：模型、思考深度和其他选项。新建对话和搭档共用。
///
/// 选择列表打开后仍按最新的 [current] 显示，[listenable] 变化时刷新。[onChanged] 为 null 时不能改。
List<Widget> modelFields(
  BuildContext context, {
  required (Runtime, SessionConfig)? Function() current,
  required List<String> labels,
  required Listenable listenable,
  required ValueChanged<SessionConfig>? onChanged,
  String? missing,
  String? missingHint,
}) {
  final strings = Strings.of(context);
  final (runtime, config) = current()!;
  final model = modelOf(runtime, config.modelId);
  return [
    ChoiceField(
      label: strings.model,
      labels: labels,
      value: model ?? missing ?? strings.defaultModel,
      detail: model == null ? missingHint : null,
      onTap: onChanged == null
          ? null
          : () => chooseModel(context, current: current, listenable: listenable, onChanged: onChanged),
    ),
    ..._optionFields(context, current: current, labels: labels, listenable: listenable, onChanged: onChanged),
  ];
}

/// 模型的各个选项，都在原处改，不再弹一层。取值多的除外。行首的标签见 [modelLabels]。
List<Widget> _optionFields(
  BuildContext context, {
  required (Runtime, SessionConfig)? Function() current,
  required List<String> labels,
  required Listenable listenable,
  required ValueChanged<SessionConfig>? onChanged,
}) {
  final strings = Strings.of(context);
  final (runtime, config) = current()!;
  Widget field(ModelOptionDescriptor option) {
    final label = optionLabel(strings, option);
    final value = config.options?[option.id];
    final set = onChanged == null ? null : (Object next) => onChanged(withOption(config, option.id, next));
    return switch (option) {
      SelectOptionDescriptor() when isEffort(option) => _EffortField(
        option,
        value as String?,
        labels: labels,
        onChanged: set,
      ),
      SelectOptionDescriptor(:final options, :final defaultValue) when options.length <= _segmentsTo => LabelRow(
        label: label,
        labels: labels,
        child: Segments<Object?>(
          {for (final choice in options) choice.id: choice.label},
          selected: value ?? defaultValue,
          onChanged: set == null ? null : (next) => set(next!),
        ),
      ),
      SelectOptionDescriptor() => ChoiceField(
        label: label,
        labels: labels,
        value: optionValue(strings, option, value),
        onTap: onChanged == null
            ? null
            : () => choose(context, label, () {
                final (_, config) = current()!;
                return valueOptions(
                  option,
                  config.options?[option.id],
                  onPick: (value) => onChanged(withOption(config, option.id, value)),
                );
              }, listenable: listenable),
      ),
      BooleanOptionDescriptor(:final defaultValue) => MergeSemantics(
        child: LabelRow(
          label: label,
          labels: labels,
          child: Align(
            alignment: Alignment.centerRight,
            child: Switch(value: (value ?? defaultValue) == true, onChanged: set),
          ),
        ),
      ),
    };
  }

  return [
    for (final option in findModel(runtime, config.modelId)?.optionDescriptors ?? const <ModelOptionDescriptor>[])
      field(option),
  ];
}

/// 选中的模型和它各选项的标签，用来对齐。
List<String> modelLabels(Strings strings, Runtime? runtime, SessionConfig config) => [
  strings.model,
  for (final option in findModel(runtime, config.modelId)?.optionDescriptors ?? const <ModelOptionDescriptor>[])
    optionLabel(strings, option),
];

/// 从底部选模型。勾过常用的排在前面，其余收进“其他模型”。[options] 为 true 时选完不收起，下方
/// 接着调它的选项。[note] 显示在标题右边。给了 [onAgent] 时点标题换 Agent。
Future<void> chooseModel(
  BuildContext context, {
  required (Runtime, SessionConfig)? Function() current,
  required Listenable listenable,
  required ValueChanged<SessionConfig> onChanged,
  bool options = false,
  String? note,
  VoidCallback? onAgent,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * (_short(context) ? 0.9 : 0.7)),
        child: ListenableBuilder(
          listenable: listenable,
          builder: (context, _) =>
              _ModelSheet(current, listenable, onChanged, options: options, note: note, onAgent: onAgent),
        ),
      ),
    ),
  ),
);

/// 横屏手机、小屏或字号很大时，选项固定在下面会把模型挤没，改为跟着列表一起滚动。
bool _short(BuildContext context) => MediaQuery.sizeOf(context).height < MediaQuery.textScalerOf(context).scale(600);

class _ModelSheet extends StatefulWidget {
  const _ModelSheet(
    this.current,
    this.listenable,
    this.onChanged, {
    required this.options,
    required this.note,
    required this.onAgent,
  });

  final (Runtime, SessionConfig)? Function() current;
  final Listenable listenable;
  final ValueChanged<SessionConfig> onChanged;
  final bool options;
  final String? note;
  final VoidCallback? onAgent;

  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  String _query = '';
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final current = widget.current();
    // Agent 刚好不能用了。
    if (current == null) {
      return TextButton(
        onPressed: widget.onAgent ?? () => Navigator.pop(context),
        child: Text(widget.onAgent == null ? Strings.of(context).remoteMissing : Strings.of(context).changeAssistant),
      );
    }
    final strings = Strings.of(context);
    final colors = context.colors;
    final (runtime, config) = current;
    final models = listedModels(runtime, config.modelId);
    final favorites = runtime.favoriteModelIds ?? const <String>[];
    final picky = models.any((model) => favorites.contains(model.id));
    final needle = _query.trim().toLowerCase();
    // 正在用的始终看得到，搜索时全部参与。
    bool outside(RuntimeModel model) => !picky || favorites.contains(model.id) || model.id == config.modelId;
    final matched = [
      for (final model in models)
        if ('${model.label}\n${model.id}'.toLowerCase().contains(needle)) model,
    ];
    final others = needle.isEmpty ? [...matched.where((model) => !outside(model))] : const <RuntimeModel>[];
    Widget row(RuntimeModel model) => OptionRow((
      title: model.label,
      // 重名时才要靠 ID 区分。
      detail: models.any((other) => other.id != model.id && other.label == model.label) ? model.id : null,
      selected: model.id == config.modelId,
      danger: false,
      onTap: () => widget.onChanged(withModel(runtime, config, model.id)),
    ), close: !widget.options);
    final fields = widget.options && MediaQuery.viewInsetsOf(context).bottom == 0
        ? _optionFields(
            context,
            current: widget.current,
            labels: modelLabels(strings, runtime, config).skip(1).toList(),
            listenable: widget.listenable,
            onChanged: widget.onChanged,
          )
        : const <Widget>[];
    final panel = [
      if (fields.isNotEmpty) ...[
        Divider(height: 1, thickness: 1, indent: 20, endIndent: 20, color: colors.borderSubtle),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: fields),
        ),
      ],
    ];
    final short = _short(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: widget.onAgent != null,
          child: InkWell(
            onTap: widget.onAgent,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                spacing: 8,
                children: [
                  HarnessMark(runtime.harness),
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          capitalize(runtime.harness),
                          style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                        ),
                        if (widget.note case final note?) Text(note, style: context.sizes.meta(colors.textTertiary)),
                        if (widget.onAgent != null) Text(strings.changeAssistant, style: context.sizes.ui(colors.link)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (models.length >= searchModelsFrom) ModelSearch(onChanged: (value) => setState(() => _query = value)),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              for (final model in matched)
                if (!others.contains(model)) row(model),
              if (others.isNotEmpty) ...[
                Semantics(
                  expanded: _expanded,
                  button: true,
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              strings.otherModels(others.length),
                              style: context.sizes.ui(colors.textSecondary),
                            ),
                          ),
                          FoldCaret(_expanded, size: 16, color: colors.textTertiary),
                        ],
                      ),
                    ),
                  ),
                ),
                Fold(
                  open: _expanded,
                  builder: (_) =>
                      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: others.map(row).toList()),
                ),
              ],
              if (matched.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Text(strings.noModelMatches, style: context.sizes.meta(colors.textSecondary)),
                ),
              if (short) ...panel,
            ],
          ),
        ),
        if (!short) ...panel,
      ],
    );
  }
}

/// 按名称找模型。
class ModelSearch extends StatelessWidget {
  const ModelSearch({required this.onChanged, super.key});

  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        onChanged: onChanged,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
        decoration: InputDecoration(
          hintText: Strings.of(context).findModel,
          hintStyle: TextStyle(color: colors.textTertiary),
          filled: true,
          fillColor: colors.field,
          isDense: true,
          border: const OutlineInputBorder(borderRadius: TenonRadius.full, borderSide: BorderSide.none),
        ),
      ),
    );
  }
}

/// 思考深度：标签和现在的一档在上，滑杆占满下一行，拖动或点按选一档。
class _EffortField extends StatelessWidget {
  const _EffortField(this.option, this.value, {required this.labels, required this.onChanged});

  final SelectOptionDescriptor option;
  final String? value;
  final List<String> labels;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final steps = [
      for (final choice in option.options)
        if (choice.id != _endless) choice,
    ];
    final endless = value == _endless;
    final last = steps.length - 1;
    final at = endless ? last : steps.indexWhere((choice) => choice.id == value).clamp(0, last < 0 ? 0 : last);
    final label = optionLabel(strings, option);
    final name = optionValue(strings, option, value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LabelRow(
          label: label,
          labels: labels,
          child: Text(name, style: context.sizes.ui(colors.textPrimary)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            spacing: 12,
            children: [
              if (last > 0)
                Expanded(
                  child: Opacity(
                    opacity: endless ? 0.5 : 1,
                    child: SizedBox(
                      height: 44,
                      child: SliderTheme(
                        data: SliderThemeData(
                          padding: EdgeInsets.zero,
                          trackHeight: 28,
                          activeTrackColor: colors.accent,
                          inactiveTrackColor: colors.field,
                          activeTickMarkColor: colors.accentText.withValues(alpha: 0.6),
                          inactiveTickMarkColor: colors.textTertiary,
                          tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 2),
                          thumbColor: Colors.white,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 1),
                          overlayShape: SliderComponentShape.noOverlay,
                        ),
                        child: Slider(
                          max: last.toDouble(),
                          divisions: last,
                          value: at.toDouble(),
                          onChanged: onChanged == null
                              ? null
                              : (next) {
                                  final id = steps[next.round()].id;
                                  if (id != value) onChanged!(id);
                                },
                          semanticFormatterCallback: (_) => '$label $name',
                        ),
                      ),
                    ),
                  ),
                ),
              if (option.options.any((choice) => choice.id == _endless))
                IconButton(
                  tooltip: strings.optionEndless,
                  isSelected: endless,
                  constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                  style: IconButton.styleFrom(backgroundColor: endless ? colors.accent : colors.field),
                  onPressed: onChanged == null
                      ? null
                      : () => onChanged!(endless ? option.defaultValue ?? steps.lastOrNull?.id ?? _endless : _endless),
                  icon: Text(
                    '∞',
                    textScaler: TextScaler.noScaling,
                    style: context.sizes.body(endless ? colors.accentText : colors.textSecondary),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
