import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/new_task.dart';
import 'choose.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 新建或编辑一台电脑上的搭档，[partner] 为 null 时是新建。
class PartnerPage extends StatefulWidget {
  const PartnerPage(this.computer, {super.key, this.partner});

  final Computer computer;
  final Partner? partner;

  @override
  State<PartnerPage> createState() => _PartnerPageState();
}

class _PartnerPageState extends State<PartnerPage> {
  /// 上限按 Unicode 码点算，和协议一致。
  static const _nameLimit = 40;
  static const _descriptionLimit = 300;
  static const _instructionsLimit = 4000;

  /// 没存成时再存仍用同一个，不会多出一个搭档。
  late final String _id = widget.partner?.id ?? newUuid();
  late final _name = TextEditingController(text: widget.partner?.name);
  late final _description = TextEditingController(text: widget.partner?.description);
  late final _instructions = TextEditingController(text: widget.partner?.instructions);
  String? _runtimeId;
  SessionConfig _config = const SessionConfig();
  bool _busy = false;
  String? _failure;

  /// 刚打开时的内容，用来判断有没有改过。
  late final String _original;

  String get _content => jsonEncode([_name.text, _runtimeId, _config, _description.text, _instructions.text]);

  Computer get _computer => widget.computer;

  Runtime? get _runtime => switch (_runtimeId) {
    null => null,
    final id => _computer.runtimeById(id),
  };

  RuntimeModel? get _model => _runtime?.models.where((model) => model.id == _config.modelId).firstOrNull;

  /// 这台电脑上有另一个同名的搭档，和电脑一样不分大小写。
  bool get _nameTaken {
    final name = _name.text.trim().toLowerCase();
    return _computer.partners?.any((item) => item.id != _id && item.name.toLowerCase() == name) ?? false;
  }

  /// 模型选好了。Agent 暂时不能用时读不到模型，保留原来的。
  bool get _modelPicked => switch (_runtime) {
    final runtime? when NewTask.usable(runtime) => _model != null,
    _ => _config.modelId != null,
  };

  /// 要存的模型选项。思考深度没改过时，把现在的默认值也写进去。
  Map<String, Object?>? get _options {
    final model = _model;
    if (model == null) return _config.options;
    final options = {
      for (final option in model.optionDescriptors)
        if (isEffort(option))
          option.id: ?switch (option) {
            SelectOptionDescriptor(:final defaultValue) => defaultValue,
            BooleanOptionDescriptor(:final defaultValue) => defaultValue,
          },
      ...?NewTask.fitOptions(_config.options, model),
    };
    return options.isEmpty ? null : options;
  }

  bool get _ready {
    final name = _name.text.trim();
    final options = _options;
    return name.isNotEmpty &&
        name.runes.length <= _nameLimit &&
        !_nameTaken &&
        _runtime != null &&
        _modelPicked &&
        !(_model?.optionDescriptors ?? const []).any((option) => isEffort(option) && options?[option.id] == null) &&
        _description.text.runes.length <= _descriptionLimit &&
        _instructions.text.runes.length <= _instructionsLimit;
  }

  @override
  void initState() {
    super.initState();
    if (widget.partner case Partner(:final runtimeId, :final config)) {
      _runtimeId = runtimeId;
      _config = config;
    } else if (_computer.runtimes.where(NewTask.usable).firstOrNull case final runtime?) {
      _useRuntime(runtime);
    }
    _original = _content;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _instructions.dispose();
    super.dispose();
  }

  /// 模型、选项和权限是对着某个 Agent 选的，换 Agent 时重来，先用它的默认模型。
  void _useRuntime(Runtime runtime) {
    if (runtime.id == _runtimeId) return;
    _runtimeId = runtime.id;
    _config = SessionConfig(modelId: runtime.defaultModelId);
  }

  void _configure({String? modelId, Map<String, Object?>? options, PermissionMode? Function()? permissionMode}) =>
      setState(
        () => _config = SessionConfig(
          modelId: modelId ?? _config.modelId,
          options: options ?? _config.options,
          permissionMode: permissionMode == null ? _config.permissionMode : permissionMode(),
          planMode: _config.planMode,
        ),
      );

  Future<void> _save() {
    final description = _description.text.trim();
    final instructions = _instructions.text.trim();
    return _submit(
      _computer.savePartner(
        Partner(
          id: _id,
          name: _name.text.trim(),
          runtimeId: _runtimeId!,
          config: SessionConfig(
            modelId: _config.modelId,
            options: _options,
            permissionMode: _config.permissionMode,
            planMode: _config.planMode,
          ),
          description: description.isEmpty ? null : description,
          instructions: instructions.isEmpty ? null : instructions,
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final strings = Strings.of(context);
    final confirmed = await _confirm(
      title: strings.partnerDeleteTitle(widget.partner!.name),
      body: strings.partnerDeleteBody,
      keep: MaterialLocalizations.of(context).cancelButtonLabel,
      action: strings.partnerDeleteAction,
    );
    if (confirmed && mounted) await _submit(_computer.removePartner(_id));
  }

  /// 有没保存的内容时，先问要不要丢掉。
  Future<void> _leave() async {
    final strings = Strings.of(context);
    final confirmed = await _confirm(
      title: strings.partnerLeaveTitle,
      body: strings.partnerLeaveBody,
      keep: strings.partnerLeaveKeep,
      action: strings.partnerLeaveAction,
    );
    if (confirmed && mounted) Navigator.pop(context);
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String keep,
    required String action,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(keep)),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: context.colors.error),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  /// 成功后离开，没成功时留下填好的内容和原因。
  Future<void> _submit(Future<void> request) async {
    final strings = Strings.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await request;
      if (mounted) Navigator.pop(context);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failure = switch (error) {
          Disconnected() => strings.changeInterrupted,
          RequestFailed() when error.isCode('PartnerNameTaken') => strings.changeFailed(strings.partnerNameTaken),
          RequestFailed() when error.isCode('PartnerLimitReached') => strings.changeFailed(strings.partnerLimit),
          RequestFailed(error: UnsupportedCapability()) => strings.changeFailed(strings.partnerConfigGone),
          RequestFailed() when error.isCode('InvalidSessionConfig') => strings.changeFailed(strings.partnerConfigGone),
          _ => strings.changeFailed('$error'),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([_computer, _name, _description, _instructions]),
          builder: (context, _) => PopScope(
            canPop: _content == _original,
            onPopInvokedWithResult: (popped, _) {
              if (!popped && !_busy) _leave();
            },
            child: _body(context),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final online = _computer.status == ConnectionStatus.open;
    final enabled = online && !_busy;
    final notice = online ? _failure : strings.editOffline(_computer.host.name);
    return Column(
      children: [
        PageBar(
          widget.partner == null ? strings.partnerNew : strings.partnerEdit,
          trailing: TextButton(onPressed: enabled && _ready ? _save : null, child: Text(strings.save)),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.only(
              top: SpaceTokens.space4,
              bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24,
            ),
            children: [
              if (notice != null)
                Semantics(
                  liveRegion: true,
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: online ? colors.errorSurface : colors.waitingSurface,
                      borderRadius: TenonRadius.lg,
                    ),
                    child: Text(notice, style: context.sizes.meta(colors.textPrimary)),
                  ),
                ),
              Section(divided: true, children: _fields(strings, enabled: enabled)),
              _textSection(
                strings.partnerDescription,
                strings.partnerDescriptionHint,
                _description,
                limit: _descriptionLimit,
                minLines: 2,
                enabled: enabled,
              ),
              _textSection(
                strings.partnerInstructions,
                strings.partnerInstructionsHint,
                _instructions,
                limit: _instructionsLimit,
                minLines: 6,
                enabled: enabled,
              ),
              if (widget.partner != null)
                Section(children: [RemoveRow(strings.partnerDelete, onTap: enabled ? _delete : null)]),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _fields(Strings strings, {required bool enabled}) {
    final runtime = _runtime;
    final options = _options;
    final settings = _model?.optionDescriptors ?? const <ModelOptionDescriptor>[];
    final mode = _config.permissionMode;
    final labels = [
      strings.name,
      strings.assistant,
      strings.model,
      for (final option in settings) optionLabel(strings, option),
      strings.partnerPermission,
    ];
    // [value] 为 null 时还没选，要选好才能保存。
    Widget field(String label, String? value, List<Option> Function() options, {String? detail, bool danger = false}) =>
        ChoiceField(
          label: label,
          labels: labels,
          value: value ?? strings.partnerPick,
          detail: value == null ? strings.partnerPickHint : detail,
          danger: danger,
          onTap: enabled ? () => choose(context, label, options, listenable: _computer) : null,
        );
    return [
      LabelRow(
        label: strings.name,
        labels: labels,
        child: _nameField(strings, enabled: enabled),
      ),
      field(
        strings.assistant,
        runtime == null ? null : runtimeDisplayName(runtime, _computer.runtimes),
        () => [
          for (final item in sortRuntimes(_computer.runtimes))
            runtimeOption(
              strings,
              item,
              selected: item.id == _runtimeId,
              onTap: () => setState(() => _useRuntime(item)),
            ),
        ],
      ),
      if (runtime != null) ...[
        field(
          strings.model,
          _modelPicked ? modelOf(runtime, _config.modelId) : null,
          () => modelOptions(_runtime!, _config.modelId, onPick: (id) => _configure(modelId: id)),
        ),
        for (final option in settings)
          field(
            optionLabel(strings, option),
            isEffort(option) && options?[option.id] == null ? null : optionValue(strings, option, options?[option.id]),
            () => valueOptions(
              strings,
              option,
              _options?[option.id],
              required: isEffort(option),
              onPick: (value) => _configure(options: {...?_options, option.id: value}),
            ),
          ),
        if (runtime.capabilities.permissionModes case final modes when modes.isNotEmpty)
          field(
            strings.partnerPermission,
            mode == null ? strings.partnerPermissionDefault : modeName(strings, mode),
            () => [
              (
                title: strings.partnerPermissionDefault,
                detail: strings.partnerPermissionDefaultHint,
                selected: mode == null,
                danger: false,
                onTap: () => _configure(permissionMode: () => null),
              ),
              ...modeOptions(strings, modes, mode, onPick: (mode) => _configure(permissionMode: () => mode)),
            ],
            detail: mode == null ? strings.partnerPermissionDefaultHint : modeHint(strings, mode),
            danger: mode == PermissionMode.fullAccess,
          ),
      ],
    ];
  }

  Widget _nameField(Strings strings, {required bool enabled}) {
    final colors = context.colors;
    final length = _name.text.trim().runes.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        TextField(
          controller: _name,
          readOnly: !enabled,
          autocorrect: false,
          textInputAction: TextInputAction.done,
          style: context.sizes.ui(colors.textPrimary),
          decoration: InputDecoration.collapsed(
            hintText: strings.partnerNameHint,
            hintStyle: TextStyle(color: colors.textTertiary),
          ),
        ),
        if (length > _nameLimit) Text('$length / $_nameLimit', style: context.sizes.meta(colors.error)),
        if (_nameTaken) Text(strings.partnerNameTaken, style: context.sizes.meta(colors.error)),
      ],
    );
  }

  Widget _textSection(
    String title,
    String hint,
    TextEditingController controller, {
    required int limit,
    required int minLines,
    required bool enabled,
  }) {
    final colors = context.colors;
    final length = controller.text.runes.length;
    return Section(
      title: title,
      trailing: Padding(
        padding: const EdgeInsets.only(right: SpaceTokens.space12),
        child: Text('$length / $limit', style: context.sizes.meta(length > limit ? colors.error : colors.textTertiary)),
      ),
      children: [
        TextField(
          controller: controller,
          readOnly: !enabled,
          minLines: minLines,
          maxLines: minLines * 2,
          style: context.sizes.ui(colors.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
            hintMaxLines: 3,
            hintStyle: TextStyle(color: colors.textTertiary),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          ),
        ),
      ],
    );
  }
}
