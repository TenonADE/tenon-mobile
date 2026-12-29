import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/model_config.dart';
import '../state/new_task.dart';
import 'choose.dart';
import 'confirm.dart';
import 'model_picker.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 新建或编辑一台电脑上的搭档，[partner] 为 null 时是新建。
class PartnerPage extends StatefulWidget {
  const PartnerPage(this.computers, this.computer, {super.key, this.partner});

  final Computers computers;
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
  late final String _id;
  late final AppLifecycleListener _lifecycle;
  bool _left = false;
  bool _saved = false;
  late final _name = TextEditingController(text: widget.partner?.name);
  late final _description = TextEditingController(text: widget.partner?.description);
  late final _instructions = TextEditingController(text: widget.partner?.instructions);
  String? _runtimeId;
  SessionConfig _picked = const SessionConfig();
  Future<void>? _saving;
  bool get _busy => _saving != null;
  String? _failure;

  /// 刚打开时的内容，用来判断有没有改过。
  late final String _original;

  String get _content => jsonEncode([_name.text, _runtimeId, _picked, _description.text, _instructions.text]);

  Computer get _computer => widget.computer;

  Runtime? get _runtime => switch (_runtimeId) {
    null => null,
    final id => _computer.runtimeById(id),
  };

  bool get _usable => switch (_runtime) {
    null => false,
    final runtime => NewTask.usable(runtime),
  };

  /// 要存的配置，写明模型和思考深度。Agent 暂时不能用时读不到模型，保留原来的。
  SessionConfig get _config => _usable ? completeConfig(_runtime!, _picked) : _picked;

  /// 这台电脑上有另一个同名的搭档，和电脑一样不分大小写。
  bool get _nameTaken {
    final name = _name.text.trim().toLowerCase();
    return _computer.partners?.any((item) => item.id != _id && item.name.toLowerCase() == name) ?? false;
  }

  /// 模型选好了。原来选的已经没有时要重选。
  bool get _modelPicked => _usable ? findModel(_runtime, _config.modelId) != null : _config.modelId != null;

  bool get _ready {
    final name = _name.text.trim();
    return name.isNotEmpty &&
        name.runes.length <= _nameLimit &&
        !_nameTaken &&
        _runtime != null &&
        _modelPicked &&
        _description.text.runes.length <= _descriptionLimit &&
        _instructions.text.runes.length <= _instructionsLimit;
  }

  @override
  void initState() {
    super.initState();
    if (widget.partner case Partner(:final runtimeId, :final config)) {
      _runtimeId = runtimeId;
      _picked = config;
    } else {
      final last = _computer.choices.runtimeOf(_computer.host.id);
      final usable = _computer.runtimes.where(NewTask.usable);
      if (usable.where((item) => item.id == last).firstOrNull ?? usable.firstOrNull case final runtime?) {
        _useRuntime(runtime);
      }
    }
    _original = _content;
    final draft = widget.computers.partnerDraft(_computer, widget.partner?.id);
    _id = draft?.id ?? widget.partner?.id ?? newUuid();
    if (draft != null) {
      _name.text = draft.name;
      _description.text = draft.description ?? '';
      _instructions.text = draft.instructions ?? '';
      _runtimeId = draft.runtimeId.isEmpty ? null : draft.runtimeId;
      _picked = draft.config;
    }
    _lifecycle = AppLifecycleListener(onHide: _keepDraft);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _name.dispose();
    _description.dispose();
    _instructions.dispose();
    super.dispose();
  }

  /// 模型、选项和权限是对着某个 Agent 选的，换 Agent 时重来，先用它上次用的模型和深度。
  void _useRuntime(Runtime runtime) {
    if (runtime.id == _runtimeId) return;
    _runtimeId = runtime.id;
    _picked = _computer.choices.modelOf(runtime);
  }

  void _permit(PermissionMode? mode) => setState(() {
    final SessionConfig(:modelId, :options, :planMode) = _config;
    _picked = SessionConfig(modelId: modelId, options: options, permissionMode: mode, planMode: planMode);
  });

  Future<void> _save() {
    final description = _description.text.trim();
    final instructions = _instructions.text.trim();
    return _submit(
      _computer.savePartner(
        Partner(
          id: _id,
          name: _name.text.trim(),
          runtimeId: _runtimeId!,
          config: _config,
          description: description.isEmpty ? null : description,
          instructions: instructions.isEmpty ? null : instructions,
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final strings = Strings.of(context);
    final confirmed = await showConfirm(
      context,
      title: strings.partnerDeleteTitle(widget.partner!.name),
      body: strings.partnerDeleteBody,
      action: strings.partnerDeleteAction,
      danger: true,
    );
    if (confirmed == true && mounted) await _submit(_computer.removePartner(_id));
  }

  /// 切到后台时也保存。新建时可能还没有可选的 Agent。
  void _keepDraft() {
    if (!_saved && !_left) widget.computers.setPartnerDraft(_computer, widget.partner?.id, _draft);
  }

  /// 没改过时为 null。
  Partner? get _draft => _content == _original
      ? null
      : Partner(
          id: _id,
          name: _name.text,
          runtimeId: _runtimeId ?? '',
          config: _picked,
          description: _description.text,
          instructions: _instructions.text,
        );

  Future<void> _leave() async {
    _keepDraft();
    _left = true;
    final draft = _draft;
    if (_saved || draft == null) return;
    final strings = Strings.of(context);
    final navigator = Navigator.of(context);
    final page = widget;
    final messenger = ScaffoldMessenger.of(context);
    // 保存中退回时，只有没存成才留草稿和提示。这时再新建的是另一个搭档，不能接着用这份的 ID。
    if (_saving case final request?) {
      page.computers.setPartnerDraft(page.computer, page.partner?.id, null);
      try {
        await request;
        return;
      } on Exception {
        if (page.computers.partnerDraft(page.computer, page.partner?.id) == null) {
          page.computers.setPartnerDraft(page.computer, page.partner?.id, draft);
        }
        if (!messenger.mounted) return;
      }
    }
    messenger.showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(strings.partnerLeft), Text(strings.partnerLeftHint)],
        ),
        persist: false,
        action: SnackBarAction(
          label: strings.partnerBack,
          onPressed: () {
            if (page.computers.all.contains(page.computer) &&
                page.computers.partnerDraft(page.computer, page.partner?.id) != null) {
              navigator.push(MaterialPageRoute<void>(builder: (_) => page));
            }
          },
        ),
      ),
    );
  }

  /// 成功后离开，没成功时留下填好的内容和原因。
  Future<void> _submit(Future<void> request) async {
    final strings = Strings.of(context);
    setState(() {
      _saving = request;
      _failure = null;
    });
    try {
      await request;
      _saved = true;
      if (_left || !mounted) return;
      widget.computers.setPartnerDraft(_computer, widget.partner?.id, null);
      Navigator.pop(context);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = null;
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
            onPopInvokedWithResult: (popped, _) {
              if (popped) _leave();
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
    final config = _config;
    final mode = config.permissionMode;
    final labels = [
      strings.name,
      strings.assistant,
      ...modelLabels(strings, runtime, config),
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
        ...modelFields(
          context,
          current: () => switch (_runtime) {
            null => null,
            final runtime => (runtime, _config),
          },
          labels: labels,
          listenable: _computer,
          onChanged: enabled ? (config) => setState(() => _picked = config) : null,
          missing: strings.partnerPick,
          missingHint: strings.partnerPickHint,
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
                onTap: () => _permit(null),
              ),
              ...modeOptions(strings, modes, mode, onPick: _permit),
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
          style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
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
          style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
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
