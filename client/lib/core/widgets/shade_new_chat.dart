import 'package:flutter/material.dart';
import 'package:shade/core/theme/shade_theme.dart';
import 'package:shade/core/widgets/shade_motion.dart';

/// One visual form for the web shell and the native v2 route.
/// The platform keeps its lookup/trust flow and owns the field controller.
class ShadeNewChatForm extends StatelessWidget {
  const ShadeNewChatForm({
    super.key,
    required this.field,
    required this.busy,
    required this.valid,
    required this.error,
    required this.close,
    required this.onInput,
    required this.onSubmit,
    this.fieldKey = const Key('new-chat-field'),
    this.submitKey = const Key('new-chat-find'),
    this.verificationField,
  });

  final TextEditingController field;
  final bool busy, valid;
  final String error;
  final VoidCallback close, onInput, onSubmit;
  final Key fieldKey, submitKey;
  final Widget? verificationField;

  @override
  Widget build(BuildContext context) {
    final muted = context.shadeColor(ShadeColors.textMuted);
    final secondary = context.shadeColor(ShadeColors.textSecondary);
    final errorColor = Theme.of(context).colorScheme.error;
    final hasInput = field.text.trim().isNotEmpty;
    final submit = valid && !busy ? onSubmit : null;
    return Column(children: [
      Row(children: [
        IconButton(
          tooltip: 'Назад',
          onPressed: close,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        const Expanded(
          child: Text('Новый разговор',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
      ]),
      Expanded(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Найдите своих',
                      style: TextStyle(
                          fontSize: 32,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1)),
                  const SizedBox(height: 10),
                  Text(
                    'Введите точный никнейм друга в Shade. Имена аккаунтов состоят из латинских букв, цифр и _.',
                    style:
                        TextStyle(fontSize: 14, height: 1.5, color: secondary),
                  ),
                  const SizedBox(height: 24),
                  Semantics(
                    label: 'Никнейм собеседника',
                    textField: true,
                    child: TextField(
                      key: fieldKey,
                      controller: field,
                      autofocus: true,
                      enabled: !busy,
                      // Validate the normalized nickname instead of truncating
                      // pasted @ + 32 characters to a different account.
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => onSubmit(),
                      onChanged: (_) => onInput(),
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(
                        hintText: 'Никнейм собеседника',
                        prefixText:
                            field.text.trimLeft().startsWith('@') ? null : '@ ',
                        prefixStyle: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: muted),
                        suffixIcon: !hasInput
                            ? null
                            : IconButton(
                                tooltip: 'Очистить поле',
                                onPressed: busy
                                    ? null
                                    : () {
                                        field.clear();
                                        onInput();
                                      },
                                icon: const Icon(Icons.close_rounded, size: 18),
                              ),
                      ),
                    ),
                  ),
                  if (hasInput && !valid)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                          'От 3 до 32 символов: латинские буквы, цифры и _',
                          style: TextStyle(fontSize: 12, color: muted)),
                    ),
                  if (error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Row(children: [
                          Icon(Icons.error_outline_rounded,
                              size: 16, color: errorColor),
                          const SizedBox(width: 6),
                          Expanded(
                              child: Text(error,
                                  style: TextStyle(
                                      fontSize: 13,
                                      height: 1.4,
                                      color: errorColor))),
                        ]),
                      ),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: submitKey,
                    onPressed: submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 52),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18)),
                    ),
                    child: busy
                        ? Row(mainAxisSize: MainAxisSize.min, children: [
                            SizedBox.square(
                                dimension: 18,
                                child: ShadeLoadingIndicator(color: secondary)),
                            const SizedBox(width: 10),
                            Flexible(
                                child: Text('Ищем…',
                                    style: TextStyle(color: secondary))),
                          ])
                        : const Text('Найти собеседника',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 28),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: context.shadeColor(ShadeColors.surfaceCard),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                            color: context.shadeColor(ShadeColors.greyBorder)),
                      ),
                      child: Icon(Icons.alternate_email_rounded,
                          size: 26, color: secondary),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Одно имя — и вы на связи',
                                style: TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(
                                'Попросите друга поделиться никнеймом. Ваш собственный никнейм есть в профиле.',
                                style: TextStyle(
                                    fontSize: 13, height: 1.5, color: muted)),
                          ]),
                    ),
                  ]),
                  if (verificationField case final verification?) ...[
                    const SizedBox(height: 14),
                    verification,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
