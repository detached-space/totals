import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';

/// The look of the sheets about one account: "Add Account", and the one that
/// asks for the full account number.
class AccountSheet extends StatelessWidget {
  const AccountSheet({
    super.key,
    required this.title,
    required this.onClose,
    required this.children,
  });

  final String title;
  final VoidCallback onClose;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      decoration: BoxDecoration(
        color: AppColors.background(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(
          bottom:
              20 + math.max(media.viewInsets.bottom, media.viewPadding.bottom),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 16),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.slate400,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3, bottom: 12),
                    child: Text(
                      title,
                      style: TextStyle(
                        color: AppColors.textPrimary(context),
                        fontSize: 20,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: context.l10nText('Close'),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onClose,
                    child: Padding(
                      // A bigger target than it looks.
                      padding: const EdgeInsets.only(left: 14, bottom: 12),
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.mutedFill(context),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          AppIcons.close,
                          color: AppColors.textSecondary(context),
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// One box to type in, with room for a line under it.
class AccountField extends StatelessWidget {
  const AccountField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.note,
    this.error,
    this.isNumber = false,
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;

  /// Under the box.
  final String? note;

  /// Takes the place of [note].
  final String? error;
  final bool isNumber;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final hintColor = Theme.of(context).colorScheme.onSurfaceVariant;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color),
        );
    const under = TextStyle(fontSize: 12.5, height: 1.35);
    // The app's red is too light to read in small letters on a light sheet.
    final red =
        AppColors.isDark(context) ? AppColors.red : const Color(0xFFDC2626);
    return TextField(
      controller: controller,
      keyboardType: isNumber ? TextInputType.number : null,
      autofocus: autofocus,
      onSubmitted: onSubmitted,
      style: TextStyle(color: AppColors.textPrimary(context), fontSize: 15),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: TextStyle(color: hintColor),
        labelStyle: TextStyle(color: hintColor),
        floatingLabelStyle: TextStyle(
          color: hintColor,
          fontWeight: FontWeight.w500,
        ),
        helperText: note,
        helperMaxLines: 4,
        helperStyle: under.copyWith(color: AppColors.textSecondary(context)),
        errorText: error,
        errorMaxLines: 4,
        errorStyle: under.copyWith(color: red),
        filled: true,
        fillColor: AppColors.surfaceColor(context),
        border: border(AppColors.borderColor(context)),
        enabledBorder: border(AppColors.borderColor(context)),
        focusedBorder: border(AppColors.accent(context)),
        errorBorder: border(red),
        focusedErrorBorder: border(red),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }
}

/// The big button of an [AccountSheet]. It shows that it is busy in place of
/// its [label].
class AccountSheetButton extends StatelessWidget {
  const AccountSheetButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isBusy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: isBusy ? null : onPressed,
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),
        backgroundColor: AppColors.accentFill(context),
        foregroundColor: AppColors.onAccent(context),
        elevation: 0,
        disabledBackgroundColor: AppColors.mutedFill(context),
        disabledForegroundColor: AppColors.textTertiary(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      child: isBusy
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.textSecondary(context),
              ),
            )
          : Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
    );
  }
}
