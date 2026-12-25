import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A text box that says what is wrong when people leave it, and stops as soon
/// as it is right. In a [Form], validating shows it too.
class CheckedField extends StatefulWidget {
  const CheckedField({
    super.key,
    required this.controller,
    this.check,
    this.decoration = const InputDecoration(),
    this.keyboard,
    this.capitals = TextCapitalization.none,
    this.action,
    this.formatters,
    this.autofill,
    this.autocorrect = false,
    this.autofocus = false,
    this.obscure = false,
    this.maxLength,
    this.lines = 1,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// What is wrong with the text, or null.
  final String? Function(String text)? check;

  /// Its error is what the server said. What [check] says goes first.
  final InputDecoration decoration;
  final TextInputType? keyboard;
  final TextCapitalization capitals;
  final TextInputAction? action;
  final List<TextInputFormatter>? formatters;
  final String? autofill;
  final bool autocorrect, autofocus, obscure;
  final int? maxLength;
  final int lines;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;

  @override
  State<CheckedField> createState() => _CheckedFieldState();
}

class _CheckedFieldState extends State<CheckedField> {
  final _field = GlobalKey<FormFieldState<String>>();

  @override
  Widget build(BuildContext context) => TextFormField(
        key: _field,
        controller: widget.controller,
        validator: widget.check == null ? null : (text) => widget.check!(text ?? ''),
        autovalidateMode: AutovalidateMode.onUnfocus,
        decoration: widget.decoration.copyWith(errorMaxLines: 3),
        keyboardType: widget.keyboard,
        textCapitalization: widget.capitals,
        textInputAction: widget.action,
        inputFormatters: widget.formatters,
        autofillHints: widget.autofill == null ? null : [widget.autofill!],
        autocorrect: widget.autocorrect,
        enableSuggestions: !widget.obscure,
        autofocus: widget.autofocus,
        obscureText: widget.obscure,
        maxLength: widget.maxLength,
        minLines: widget.obscure ? null : widget.lines,
        maxLines: widget.lines == 1 ? 1 : 10,
        onChanged: (text) {
          final field = _field.currentState!;
          if (field.hasError) field.validate();
          widget.onChanged?.call(text);
        },
        onFieldSubmitted: widget.onSubmitted == null ? null : (_) => widget.onSubmitted!(),
      );
}
