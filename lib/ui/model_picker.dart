import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/model_config.dart';
import 'choose.dart';
import 'line_icon.dart';
import 'theme.dart';

/// 不设上限的一档，不在滑杆上，单独一个按钮。
const _endless = 'persistent';

/// 模型多到要翻找时才给搜索框。
const searchModelsFrom = 9;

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

/// 模型的各个选项，行首的标签见 [modelLabels]。
List<Widget> _optionFields(
  BuildContext context, {
  required (Runtime, SessionConfig)? Function() current,
  required List<String> labels,
  required Listenable listenable,
  required ValueChanged<SessionConfig>? onChanged,
}) {
  final strings = Strings.of(context);
  final (runtime, config) = current()!;
  return [
    for (final option in findModel(runtime, config.modelId)?.optionDescriptors ?? const <ModelOptionDescriptor>[])
      if (option is SelectOptionDescriptor && isEffort(option))
        LabelRow(
          label: optionLabel(strings, option),
          labels: labels,
          child: _EffortSlider(
            option,
            config.options?[option.id] as String?,
            onChanged: onChanged == null ? null : (value) => onChanged(withOption(config, option.id, value)),
          ),
        )
      else
        ChoiceField(
          label: optionLabel(strings, option),
          labels: labels,
          value: optionValue(strings, option, config.options?[option.id]),
          onTap: onChanged == null
              ? null
              : () => choose(context, optionLabel(strings, option), () {
                  final (_, config) = current()!;
                  return valueOptions(
                    strings,
                    option,
                    config.options?[option.id],
                    onPick: (value) => onChanged(withOption(config, option.id, value)),
                  );
                }, listenable: listenable),
        ),
  ];
}

/// 选中的模型和它各选项的标签，用来对齐。
List<String> modelLabels(Strings strings, Runtime? runtime, SessionConfig config) => [
  strings.model,
  for (final option in findModel(runtime, config.modelId)?.optionDescriptors ?? const <ModelOptionDescriptor>[])
    optionLabel(strings, option),
];

/// 从底部选模型。勾过常用的排在前面，其余收进“其他模型”。[options] 为 true 时下方还能调选中模型的选项。
Future<void> chooseModel(
  BuildContext context, {
  required (Runtime, SessionConfig)? Function() current,
  required Listenable listenable,
  required ValueChanged<SessionConfig> onChanged,
  bool options = false,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListenableBuilder(
          listenable: listenable,
          builder: (context, _) => _ModelSheet(current, listenable, onChanged, options: options),
        ),
      ),
    ),
  ),
);

class _ModelSheet extends StatefulWidget {
  const _ModelSheet(this.current, this.listenable, this.onChanged, {required this.options});

  final (Runtime, SessionConfig)? Function() current;
  final Listenable listenable;
  final ValueChanged<SessionConfig> onChanged;
  final bool options;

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
    if (current == null) return const SizedBox.shrink();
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
      detail: model.id == model.label ? null : model.id,
      selected: model.id == config.modelId,
      danger: false,
      onTap: () => widget.onChanged(withModel(runtime, config, model.id)),
    ));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Text(strings.model, style: context.sizes.meta(colors.textTertiary, weight: FontWeight.w600)),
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
                          LineIcon(
                            _expanded ? LineIcons.caretDown : LineIcons.caretRight,
                            size: 16,
                            color: colors.textTertiary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_expanded) ...others.map(row),
              ],
              if (matched.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Text(strings.noModelMatches, style: context.sizes.meta(colors.textSecondary)),
                ),
            ],
          ),
        ),
        if (widget.options)
          ..._optionFields(
            context,
            current: widget.current,
            labels: modelLabels(strings, runtime, config).skip(1).toList(),
            listenable: widget.listenable,
            onChanged: widget.onChanged,
          ),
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
        style: context.sizes.ui(colors.textPrimary),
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

/// 思考深度：拖动或点按选一档。
class _EffortSlider extends StatelessWidget {
  const _EffortSlider(this.option, this.value, {required this.onChanged});

  final SelectOptionDescriptor option;
  final String? value;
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
    final name = optionValue(strings, option, value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: context.sizes.ui(colors.textPrimary)),
        Row(
          spacing: 8,
          children: [
            if (last > 0)
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 6,
                    activeTrackColor: colors.link,
                    inactiveTrackColor: colors.field,
                    thumbColor: colors.link,
                    overlayColor: colors.hover,
                    // 两端和文字对齐。
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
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
                    semanticFormatterCallback: (_) => '${optionLabel(strings, option)} $name',
                  ),
                ),
              ),
            if (option.options.any((choice) => choice.id == _endless))
              IconButton(
                tooltip: strings.optionEndless,
                isSelected: endless,
                style: IconButton.styleFrom(backgroundColor: endless ? colors.accent : colors.field),
                onPressed: onChanged == null
                    ? null
                    : () => onChanged!(endless ? option.defaultValue ?? steps.lastOrNull?.id ?? _endless : _endless),
                icon: Text('∞', style: context.sizes.body(endless ? colors.accentText : colors.textSecondary)),
              ),
          ],
        ),
      ],
    );
  }
}
