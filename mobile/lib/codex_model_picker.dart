import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_icons/phosphor_icons.dart';

import 'conversation_option_sheet.dart';
import 'data/remote_models.dart';
import 'model_preference.dart';

class CodexModelOption {
  const CodexModelOption({
    required this.model,
    required this.displayName,
    this.description = '',
    this.isDefault = false,
  });

  final String model;
  final String displayName;
  final String description;
  final bool isDefault;

  static List<CodexModelOption> fromWire(Object? value) {
    if (value is! List) throw const FormatException('invalid_model_catalog');
    final models = <String, CodexModelOption>{};
    for (final item in value) {
      if (item is! Map || item['model'] is! String) continue;
      final model = normalizeCodexModel(item['model'] as String);
      if (model == null) continue;
      models[model] = CodexModelOption(
        model: model,
        displayName: item['displayName'] is String
            ? item['displayName'] as String
            : model,
        description: item['description'] is String
            ? item['description'] as String
            : '',
        isDefault: item['isDefault'] == true,
      );
    }
    return models.values.toList(growable: false);
  }
}

class CodexModelPicker extends StatefulWidget {
  const CodexModelPicker({
    super.key,
    required this.selected,
    required this.loadModels,
    this.speed = CodexSpeedPreference.followComputer,
    this.onSpeedSelected,
  });

  final String? selected;
  final Future<List<CodexModelOption>> Function() loadModels;
  final CodexSpeedPreference speed;
  final Future<void> Function(CodexSpeedPreference)? onSpeedSelected;

  @override
  State<CodexModelPicker> createState() => _CodexModelPickerState();
}

class _CodexModelPickerState extends State<CodexModelPicker> {
  List<CodexModelOption> models = const [];
  bool loading = true;
  bool failed = false;
  late CodexSpeedPreference speed = widget.speed;
  bool savingSpeed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      failed = false;
    });
    List<CodexModelOption>? next;
    try {
      next = await Future.sync(widget.loadModels);
    } catch (_) {
      next = null;
    }
    if (!mounted) return;
    final ready = await _waitForEntrance();
    if (!mounted || !ready) return;
    setState(() {
      if (next != null) models = next;
      failed = next == null;
      loading = false;
    });
  }

  Future<bool> _waitForEntrance() async {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null) return true;
    if (animation.status == AnimationStatus.forward) {
      final entrance = Completer<void>();
      void onStatus(AnimationStatus status) {
        if (status == AnimationStatus.forward) return;
        animation.removeStatusListener(onStatus);
        entrance.complete();
      }

      animation.addStatusListener(onStatus);
      await entrance.future;
      if (animation.isCompleted) await WidgetsBinding.instance.endOfFrame;
    }
    return animation.isCompleted;
  }

  Future<void> selectSpeed(CodexSpeedPreference next) async {
    if (next == speed || savingSpeed) return;
    setState(() => savingSpeed = true);
    try {
      await widget.onSpeedSelected!(next);
      if (mounted) setState(() => speed = next);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('速度设置保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => savingSpeed = false);
    }
  }

  @override
  Widget build(BuildContext context) => ConversationOptionSheet<String>(
    title: '选择 Codex 模型',
    detail: '作用于后续消息',
    selected: widget.selected ?? '',
    headerAction: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onSpeedSelected != null)
          PopupMenuButton<CodexSpeedPreference>(
            tooltip: 'Codex 速度 · ${speed.label}',
            icon: Icon(
              speed == CodexSpeedPreference.fast
                  ? PhosphorIconsFill.lightning
                  : PhosphorIconsRegular.lightning,
              size: 18,
            ),
            enabled: !savingSpeed,
            onSelected: selectSpeed,
            itemBuilder: (_) => [
              for (final option in CodexSpeedPreference.values)
                CheckedPopupMenuItem(
                  value: option,
                  checked: option == speed,
                  child: Text(option.label),
                ),
            ],
          ),
        ConversationPickerIconButton(
          tooltip: '刷新模型',
          onPressed: loading ? null : load,
          icon: PhosphorIconsRegular.arrowsClockwise,
        ),
      ],
    ),
    status: loading
        ? '正在同步'
        : failed
        ? '同步失败'
        : models.isEmpty
        ? '无可选模型'
        : '${models.length} 个模型',
    statusIsError: failed,
    footer: failed ? '模型获取失败，点击刷新重试' : '作用于后续消息',
    options: [
      const ConversationPickerOption(
        value: '',
        id: 'codex-model-option-follow',
        title: '跟随电脑配置',
        description: '使用电脑端或 Codex 的默认配置',
        separate: true,
      ),
      if (widget.selected?.isNotEmpty == true &&
          !models.any((item) => item.model == widget.selected))
        ConversationPickerOption(
          value: widget.selected!,
          id: 'codex-model-option-${widget.selected}',
          title: formatModelName(widget.selected!),
          description: loading ? '当前保存的模型' : '当前保存的模型，尚未在目录中找到',
        ),
      for (final model in models)
        ConversationPickerOption(
          value: model.model,
          id: 'codex-model-option-${model.model}',
          title: formatModelName(
            model.displayName.trim().isEmpty ? model.model : model.displayName,
          ),
          description: model.description,
          isDefault: model.isDefault,
        ),
    ],
  );
}
