import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'chat_surfaces.dart';
import 'signal_console_theme.dart';

typedef QuestionKey = ({String session, String run, String id});
typedef _Choice = ({String label, String? description});
typedef _Question = ({String title, List<_Choice> options, bool secret});

class CodexQuestion {
  CodexQuestion._(this.key, this._items);

  final QuestionKey key;
  final List<_Question> _items;
  bool sending = false;
  String? error;

  static CodexQuestion? parse(QuestionKey key, Object? raw) {
    if (raw is! List || raw.isEmpty) return null;
    final items = <_Question>[];
    for (final item in raw) {
      if (item is! Map ||
          item['title'] is! String ||
          item['options'] is! List) {
        return null;
      }
      final title = (item['title'] as String).trim();
      if (title.isEmpty) return null;
      final options = <_Choice>[];
      for (final option in item['options'] as List) {
        if (option case {'label': final String label}) {
          final detail = option['description'];
          options.add((
            label: label,
            description: detail is String ? detail : null,
          ));
        }
      }
      items.add((
        title: title,
        options: options,
        secret: item['isSecret'] == true,
      ));
    }
    return CodexQuestion._(key, items);
  }

  Map<String, dynamic> response(List<String> answers) => {
    'type': 'codex_answer',
    'sessionId': key.session,
    'runId': key.run,
    'questionId': key.id,
    'answers': answers,
  };
}

class CodexQuestionCard extends StatefulWidget {
  const CodexQuestionCard({
    super.key,
    required this.question,
    required this.onAnswer,
    required this.composer,
  });

  final CodexQuestion question;
  final ValueChanged<List<String>>? onAnswer;
  final Widget composer;

  @override
  State<CodexQuestionCard> createState() => CodexQuestionCardState();
}

class CodexQuestionCardState extends State<CodexQuestionCard> {
  late final answers = List.filled(widget.question._items.length, '');
  final input = TextEditingController();
  int index = 0;
  bool collapsed = false;

  void expand() {
    FocusScope.of(context).unfocus();
    if (collapsed) setState(() => collapsed = false);
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void showQuestion(int next) {
    FocusScope.of(context).unfocus();
    input.text =
        widget.question._items[next].options.any(
          (o) => o.label == answers[next],
        )
        ? ''
        : answers[next];
    setState(() => index = next);
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.question;
    final item = request._items[index];
    final palette = AppPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final mark = Image.asset(
      'assets/brands/openai-mark.png',
      width: AppIconSizes.control,
      height: AppIconSizes.control,
      color: palette.ink,
      filterQuality: FilterQuality.high,
      excludeFromSemantics: true,
    );
    if (collapsed) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ChatGlass(
            shape: const StadiumBorder(),
            fillOpacity: AppPalette.pickerGlassOpacity,
            child: TextButton.icon(
              onPressed: expand,
              icon: mark,
              label: Text('回答星铃', style: theme.labelLarge),
            ),
          ),
          const SizedBox(height: 6),
          Flexible(child: widget.composer),
        ],
      );
    }
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ChatGlass(
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(
          top: const Radius.circular(AppRadii.composerFloat),
          bottom: Radius.circular(keyboard ? 0 : AppRadii.composerFloat),
        ),
      ),
      material: ChatGlassMaterial.clearRim,
      fillOpacity: AppPalette.pickerGlassOpacity,
      elevated: !keyboard,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.68,
        ),
        child: LayoutBuilder(
          builder: (context, space) {
            final compact =
                space.maxWidth <
                96 + MediaQuery.textScalerOf(context).scale(14) * 12;
            final short = space.maxHeight < 220;
            final header = _header(mark, compact);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!short) header,
                Flexible(
                  child: SingleChildScrollView(
                    key: ValueKey(index),
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (short) header,
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              item.title,
                              style: theme.titleLarge?.copyWith(
                                height: 1.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                        if (item.options.isNotEmpty)
                          _options(item, palette)
                        else
                          Divider(
                            indent: 20,
                            endIndent: 20,
                            color: palette.messageBorder,
                          ),
                      ],
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: space.maxHeight * 0.55,
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    child: _reply(item, compact, short),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header(Widget mark, bool compact) {
    final theme = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final back = widget.question.sending ? null : () => showQuestion(index - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 6, 0),
      child: Row(
        children: [
          mark,
          const SizedBox(width: 8),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Text(
                    '星铃',
                    style: theme.titleSmall,
                    semanticsLabel: '星铃提问',
                  ),
                  if (answers.length > 1) ...[
                    const SizedBox(width: 10),
                    Text(
                      '${index + 1} / ${answers.length}',
                      style: theme.labelMedium?.copyWith(color: palette.muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (index > 0)
            if (compact)
              IconButton(
                tooltip: '上一题',
                onPressed: back,
                icon: const Icon(
                  LucideIcons.chevronLeft,
                  size: AppIconSizes.control,
                ),
              )
            else
              TextButton(onPressed: back, child: const Text('上一题')),
          IconButton(
            tooltip: '收起提问',
            icon: CircleAvatar(
              radius: 14,
              backgroundColor: palette.composerWellFill,
              child: Icon(
                LucideIcons.chevronDown,
                size: AppIconSizes.inline,
                color: palette.muted,
              ),
            ),
            onPressed: () => setState(() => collapsed = true),
          ),
        ],
      ),
    );
  }

  Widget _reply(_Question item, bool compact, bool short) {
    final request = widget.question;
    final palette = AppPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final last = index == answers.length - 1;
    final label = request.sending
        ? '发送中…'
        : last
        ? '发送回答'
        : '下一题';
    final enabled =
        !request.sending &&
        answers[index].trim().isNotEmpty &&
        (!last || widget.onAnswer != null);
    final action = !enabled
        ? null
        : last
        ? () => widget.onAnswer!(answers)
        : () => showQuestion(index + 1);
    final icon = Icon(
      request.sending
          ? LucideIcons.loader
          : last
          ? LucideIcons.arrowUp
          : LucideIcons.arrowRight,
      size: compact ? AppIconSizes.control : AppIconSizes.inline,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (request.error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                request.error!,
                style: theme.labelMedium?.copyWith(color: palette.danger),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: input,
                  enabled: !request.sending,
                  obscureText: item.secret,
                  enableSuggestions: !item.secret,
                  autocorrect: !item.secret,
                  maxLines: item.secret || short ? 1 : 3,
                  minLines: 1,
                  style: theme.bodyMedium,
                  decoration: InputDecoration(
                    hintText: item.options.isEmpty ? '输入回答' : '输入其他回答',
                    prefixIcon: Icon(
                      item.secret
                          ? LucideIcons.lockKeyhole
                          : LucideIcons.penLine,
                      size: AppIconSizes.inline,
                      color: palette.muted,
                    ),
                    prefixIconConstraints: const BoxConstraints(minWidth: 28),
                    filled: false,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onChanged: (text) => setState(() => answers[index] = text),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                  textStyle: theme.labelLarge,
                  minimumSize: const Size.square(40),
                  padding: compact
                      ? EdgeInsets.zero
                      : const EdgeInsets.symmetric(horizontal: 16),
                ),
                onPressed: action,
                child: compact
                    ? Tooltip(message: label, child: icon)
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label),
                          if (!request.sending) ...[
                            const SizedBox(width: 6),
                            icon,
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _options(_Question item, AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Material(
        color: palette.composerControlRest,
        borderRadius: BorderRadius.circular(AppRadii.surface),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (i, option) in item.options.indexed) ...[
              if (i > 0)
                Divider(
                  indent: 14,
                  endIndent: 14,
                  color: palette.messageBorder,
                  thickness: 0.5,
                ),
              _option(option, palette),
            ],
          ],
        ),
      ),
    );
  }

  Widget _option(_Choice option, AppPalette palette) {
    final selected = answers[index] == option.label;
    final theme = Theme.of(context).textTheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.fast;
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        highlightColor: palette.composerControlRest,
        onTap: widget.question.sending
            ? null
            : () {
                FocusScope.of(context).unfocus();
                input.clear();
                setState(() => answers[index] = option.label);
              },
        child: AnimatedContainer(
          duration: duration,
          curve: AppMotion.enter,
          color: selected
              ? palette.navigatorAccent.withValues(alpha: 0.09)
              : Colors.transparent,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      option.label,
                      style: theme.titleMedium?.copyWith(
                        color: selected ? palette.composerPlanInk : palette.ink,
                        fontWeight: selected
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                    ),
                    if (option.description != null)
                      Text(
                        option.description!,
                        style: theme.labelMedium?.copyWith(
                          color: palette.messageMuted,
                          fontWeight: FontWeight.w400,
                          height: 1.5,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: duration,
                curve: AppMotion.enter,
                width: AppIconSizes.control,
                height: AppIconSizes.control,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? palette.navigatorAccent
                      : Colors.transparent,
                  border: Border.all(
                    color: selected
                        ? palette.navigatorAccent
                        : palette.inactive,
                    width: 1.2,
                  ),
                ),
                child: selected
                    ? Icon(
                        LucideIcons.check,
                        size: AppIconSizes.inline,
                        color: palette.onCta,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
