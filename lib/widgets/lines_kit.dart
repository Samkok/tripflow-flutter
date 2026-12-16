import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/haptics.dart';
import '../core/lines.dart';

/// The Lines frame every small sheet shares (board App-05/07 style): a
/// handle, the eyebrow in blue with a close X, the title in capitals, then
/// the sheet's own content. Rises above the keyboard and scrolls when the
/// content is taller than the room left.
class LinesSheet extends StatelessWidget {
  const LinesSheet({
    super.key,
    this.eyebrow,
    required this.title,
    required this.child,
    this.titleSize = 34,
  });

  /// Small blue capitals over the title: what the sheet is about.
  final String? eyebrow;

  /// Shown in capitals (the caller's text is upper-cased here).
  final String title;
  final Widget child;
  final double titleSize;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: p.rule, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        eyebrow?.toUpperCase() ?? '',
                        key: const Key('lines-sheet-eyebrow'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LinesType.eyebrow(p.actionText, size: 12),
                      ),
                    ),
                    IconButton(
                      key: const Key('lines-sheet-close'),
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: Icon(Icons.close_rounded, color: p.ink),
                    ),
                  ],
                ),
                Text(
                  title.toUpperCase(),
                  key: const Key('lines-sheet-title'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: LinesType.title(p.ink, size: titleSize)
                      .copyWith(height: 0.95),
                ),
                const SizedBox(height: 16),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens [builder]'s content in a [LinesSheet]. Returns what the sheet
/// pops with (null when closed).
Future<T?> showLinesSheet<T>(
  BuildContext context, {
  String? eyebrow,
  required String title,
  double titleSize = 34,
  required WidgetBuilder builder,
}) {
  AppHaptics.tick();
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => LinesSheet(
      eyebrow: eyebrow,
      title: title,
      titleSize: titleSize,
      child: builder(ctx),
    ),
  );
}

/// A full-width square button in capitals: filled blue, or red when
/// [destructive]; outlined in ink when [outlined].
class LinesButton extends StatelessWidget {
  const LinesButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.outlined = false,
    this.destructive = false,
    this.height = 50,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool outlined;
  final bool destructive;
  final double height;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    final text =
        Text(label.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis);
    final size = Size.fromHeight(height);
    if (outlined) {
      final style = OutlinedButton.styleFrom(
        minimumSize: size,
        foregroundColor: destructive ? p.error : p.ink,
        side: BorderSide(
            color: onPressed == null ? p.rule : (destructive ? p.error : p.ink),
            width: 2),
        textStyle: LinesType.button(p.ink, size: 16),
      );
      return icon == null
          ? OutlinedButton(style: style, onPressed: onPressed, child: text)
          : OutlinedButton.icon(
              style: style,
              onPressed: onPressed,
              icon: Icon(icon, size: 18),
              label: text);
    }
    final style = FilledButton.styleFrom(
      minimumSize: size,
      backgroundColor: destructive ? p.error : p.action,
      foregroundColor: destructive ? Colors.white : p.onAction,
      textStyle: LinesType.button(p.onAction, size: 17),
    );
    return icon == null
        ? FilledButton(style: style, onPressed: onPressed, child: text)
        : FilledButton.icon(
            style: style,
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: text);
  }
}

/// Small grey capitals over a group of controls ("TAG", "ACCOMMODATION").
class LinesSectionLabel extends StatelessWidget {
  const LinesSectionLabel(this.text, {super.key, this.trailing});

  final String text;

  /// A quiet note on the same line ("Suggested: Nature").
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Row(
      children: [
        Text(text.toUpperCase(), style: LinesType.eyebrow(p.quiet, size: 12)),
        if (trailing != null) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Text(trailing!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LinesType.body(p.quiet, size: 13)),
          ),
        ],
      ],
    );
  }
}

/// One choice among a few, as square cells joined in one outlined strip
/// (the hold strip's look): the picked one filled blue.
class LinesSegmented<T> extends StatelessWidget {
  const LinesSegmented({
    super.key,
    required this.values,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.height = 44,
    this.keyPrefix,
  });

  final List<T> values;
  final List<String> labels;
  final T selected;
  final ValueChanged<T>? onChanged;
  final double height;

  /// Cell keys are `<keyPrefix>-<value>` when set.
  final String? keyPrefix;

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: p.ink, width: 1.5),
        borderRadius: BorderRadius.circular(4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (var i = 0; i < values.length; i++)
            Expanded(
              child: Semantics(
                selected: values[i] == selected,
                button: true,
                child: InkWell(
                  key:
                      keyPrefix == null ? null : Key('$keyPrefix-${values[i]}'),
                  onTap: onChanged == null
                      ? null
                      : () {
                          AppHaptics.tick();
                          onChanged!(values[i]);
                        },
                  child: Container(
                    height: height,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: values[i] == selected ? p.action : p.surface,
                      border: i == values.length - 1
                          ? null
                          : Border(right: BorderSide(color: p.ink, width: 1.5)),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          style: LinesType.button(
                              values[i] == selected ? p.onAction : p.ink,
                              size: 15),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for one line of text in a [LinesSheet]: a square field, then the
/// confirm button. Returns the trimmed text, or null when closed or left
/// empty. [validate] returns an error to show under the field, or null.
Future<String?> showLinesTextPrompt(
  BuildContext context, {
  String? eyebrow,
  required String title,
  String initial = '',
  String? hint,
  String? suffix,
  String? note,
  String confirmLabel = 'Save',
  int? maxLength,
  TextInputType? keyboardType,
  List<TextInputFormatter>? inputFormatters,
  String? Function(String text)? validate,
}) {
  return showLinesSheet<String>(
    context,
    eyebrow: eyebrow,
    title: title,
    builder: (_) => _LinesTextPromptBody(
      initial: initial,
      hint: hint,
      suffix: suffix,
      note: note,
      confirmLabel: confirmLabel,
      maxLength: maxLength,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      validate: validate,
    ),
  );
}

/// Owns its text controller: the sheet still builds while it animates out,
/// so the controller must live until the sheet itself is gone.
class _LinesTextPromptBody extends StatefulWidget {
  const _LinesTextPromptBody({
    required this.initial,
    required this.hint,
    required this.suffix,
    required this.note,
    required this.confirmLabel,
    required this.maxLength,
    required this.keyboardType,
    required this.inputFormatters,
    required this.validate,
  });

  final String initial;
  final String? hint;
  final String? suffix;
  final String? note;
  final String confirmLabel;
  final int? maxLength;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final String? Function(String text)? validate;

  @override
  State<_LinesTextPromptBody> createState() => _LinesTextPromptBodyState();
}

class _LinesTextPromptBodyState extends State<_LinesTextPromptBody> {
  late final _controller = TextEditingController(text: widget.initial)
    ..selection =
        TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final error = widget.validate?.call(text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final p = LinesPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('lines-prompt-field'),
          controller: _controller,
          autofocus: true,
          cursorOpacityAnimates: false,
          maxLength: widget.maxLength,
          keyboardType: widget.keyboardType,
          inputFormatters: widget.inputFormatters,
          textInputAction: TextInputAction.done,
          style: LinesType.body(p.ink, size: 18),
          decoration: InputDecoration(
            hintText: widget.hint,
            suffixText: widget.suffix,
            counterText: '',
            errorText: _error,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
        if (widget.note != null) ...[
          const SizedBox(height: 8),
          Text(widget.note!,
              style:
                  LinesType.body(p.quiet, size: 13).copyWith(height: 18 / 13)),
        ],
        const SizedBox(height: 16),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (_, value, __) => LinesButton(
            key: const Key('lines-prompt-confirm'),
            label: widget.confirmLabel,
            onPressed: value.text.trim().isEmpty ? null : _submit,
          ),
        ),
      ],
    );
  }
}

/// A yes-or-no question in a [LinesSheet]: the message, then the confirm
/// button (red when [destructive]) and a quiet KEEP IT / Cancel under it.
/// True only when confirmed.
Future<bool> showLinesConfirm(
  BuildContext context, {
  String? eyebrow,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final ok = await showLinesSheet<bool>(
    context,
    eyebrow: eyebrow,
    title: title,
    titleSize: 30,
    builder: (ctx) {
      final p = LinesPalette.of(ctx);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(message,
              style: LinesType.body(p.ink, size: 15).copyWith(height: 21 / 15)),
          const SizedBox(height: 20),
          LinesButton(
            key: const Key('lines-confirm-yes'),
            label: confirmLabel,
            destructive: destructive,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
          const SizedBox(height: 10),
          LinesButton(
            key: const Key('lines-confirm-no'),
            label: cancelLabel,
            outlined: true,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
        ],
      );
    },
  );
  return ok ?? false;
}
