import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_arrival.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_list_widgets.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/bank_name_search.dart';

/// "Which bank is “DB SuperApp”?", for a sender whose name doesn't say it. One
/// tap on a bank is the answer; one that isn't listed gets a name.
///
/// Pops with the [Bank], or null when the user doesn't say.
class WhichBankSheet extends StatefulWidget {
  const WhichBankSheet({
    super.key,
    required this.address,
    this.messages = const <InboxSms>[],
  });

  /// The sender.
  final String address;

  /// Its messages, newest first. A bank they name comes first in the list.
  final List<InboxSms> messages;

  @override
  State<WhichBankSheet> createState() => _WhichBankSheetState();
}

class _WhichBankSheetState extends State<WhichBankSheet> {
  final CustomPatternService _service = CustomPatternService.instance;
  final TextEditingController _search = TextEditingController();
  final TextEditingController _name = TextEditingController();

  /// Null while they are being read.
  List<Bank>? _banks;

  /// Whether the user is typing the name of a bank that isn't listed.
  bool _isNaming = false;

  /// A listed bank has this name, and the user said theirs is another one.
  String? _keptName;
  bool _isAnswered = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final catalog = await _service.catalogBanks()
      ..sort((a, b) => a.id.compareTo(b.id));
    if (!mounted) return;
    // M-Pesa is in there twice; the first is the one Totals can read. What
    // the user named stays, whatever the name.
    final names = <String>{};
    final banks = [
      for (final bank in catalog)
        if (CustomPatternConstants.isCustomBankId(bank.id) ||
            names.add(bankSearchKey(bank.name)))
          bank,
    ]..sort(
        (a, b) => context
            .l10nTextRead(a.name)
            .toLowerCase()
            .compareTo(context.l10nTextRead(b.name).toLowerCase()),
      );
    final suggested =
        CustomPatternService.suggestedBank(widget.address, banks) ??
            CustomPatternService.bankNamedIn(widget.messages, banks);
    if (suggested != null) {
      banks
        ..remove(suggested)
        ..insert(0, suggested);
    }
    setState(() => _banks = banks);
  }

  void _pick(Bank bank) {
    // The sheet takes a moment to close.
    if (_isAnswered) return;
    _isAnswered = true;
    Navigator.of(context).pop(bank);
  }

  /// The bank isn't listed: what the user looked for is its name, or else
  /// perhaps the sender's.
  void _startNaming() {
    final looked = _search.text.trim();
    final name = looked.isNotEmpty && _found.isEmpty
        ? looked
        : isNumberSender(widget.address)
            ? ''
            : widget.address;
    _name.value = TextEditingValue(
      text: name,
      // The first letter typed takes the place of all of it.
      selection: TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    setState(() => _isNaming = true);
  }

  void _backToList() {
    FocusScope.of(context).unfocus();
    setState(() {
      _isNaming = false;
      _keptName = null;
    });
  }

  Future<void> _useName() async {
    final name = _name.text.trim();
    if (name.isEmpty || _isAnswered) return;
    setState(() => _isAnswered = true);
    final bank =
        await _service.newCustomBank(name: name, address: widget.address);
    if (mounted) Navigator.of(context).pop(bank);
  }

  List<Bank> get _found => [
        for (final bank in _banks ?? const <Bank>[])
          if (bankMatchesSearch(bank, _search.text)) bank,
      ];

  /// The listed bank that already has the typed name.
  Bank? get _listed {
    final name = _name.text.trim();
    return name == _keptName ? null : bankCalled(name, _banks ?? const []);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // The same height for every search, so the list doesn't jump about under
    // the finger.
    final height = math.min(
      media.size.height * 0.88,
      media.size.height - media.viewInsets.bottom - media.viewPadding.top - 12,
    );
    return PopScope(
      canPop: !_isNaming,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backToList();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: AppColors.background(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            // Behind the keyboard there is no bar to keep clear of.
            12 + (media.viewInsets.bottom > 0 ? 0 : media.viewPadding.bottom),
          ),
          child: Column(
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
                children: [
                  if (_isNaming)
                    IconButton(
                      tooltip: context.l10nText('Back'),
                      onPressed: _backToList,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.only(right: 12),
                      constraints: const BoxConstraints(minHeight: 40),
                      icon: Icon(
                        AppIcons.arrow_back_rounded,
                        color: AppColors.textPrimary(context),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      context.l10nFilled(
                        'Which bank is “{sender}”?',
                        {'sender': widget.address},
                      ),
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _isNaming
                    ? context.l10nText('Type the name of your bank.')
                    : context.l10nText(
                        'Its payments will be saved under the bank you pick.',
                      ),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: AppColors.textSecondary(context),
                ),
              ),
              const SizedBox(height: 14),
              if (_isNaming) ..._buildNaming() else ..._buildList(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildList() {
    final found = _found;
    return [
      TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: _boxDecoration().copyWith(
          hintText: context.l10nText('Search banks'),
          prefixIcon: const Icon(AppIcons.search, size: 18),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: context.l10nText('Clear'),
                  onPressed: () => setState(_search.clear),
                  icon: Icon(
                    AppIcons.close_rounded,
                    size: 18,
                    color: AppColors.textSecondary(context),
                  ),
                ),
        ),
      ),
      const SizedBox(height: 6),
      Expanded(
        child: _banks == null
            ? const TeachLateSpinner()
            // The tap that opened the sheet can come twice, and one tap on a
            // bank is the answer.
            : TeachArrival(
                after: TeachArrival.pageSlide,
                child: found.isEmpty
                    ? Center(
                        child: Text(
                          context.l10nText('No banks match your search.'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            color: AppColors.textSecondary(context),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: found.length,
                        itemBuilder: (_, index) => _buildBank(found[index]),
                      ),
              ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: _startNaming,
          style: teachSecondaryButtonStyle(context),
          child: Text(
            context.l10nText("My bank isn't in the list"),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ];
  }

  Widget _buildBank(Bank bank) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => _pick(bank),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          child: Row(
            children: [
              TeachBankAvatar(bank: bank, label: bank.name, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.l10nText(bank.name),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildNaming() {
    final listed = _listed;
    return [
      Expanded(
        // The buttons stand at the bottom, and with large text over a keyboard
        // there's room for them all the same.
        child: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                children: [
                  // Room for the label, which sits on the edge of the box.
                  const SizedBox(height: 6),
                  TextField(
                    controller: _name,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      if (_listed == null) _useName();
                    },
                    decoration: _boxDecoration().copyWith(
                      labelText: context.l10nText('Bank name'),
                    ),
                  ),
                  if (listed != null) ...[
                    const SizedBox(height: 12),
                    _buildListed(listed),
                  ],
                  const Spacer(),
                  const SizedBox(height: 10),
                  // Under the finger that has just tapped "My bank isn't in
                  // the list".
                  TeachArrival(
                    key: ValueKey(listed?.id),
                    child: _buildNameButtons(listed),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _buildListed(Bank listed) => TeachCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            TeachBankAvatar(bank: listed, label: listed.name, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.l10nFilled(
                  '{bank} is in the list. Use it?',
                  {'bank': context.l10nText(listed.name)},
                ),
                style: TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary(context),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _buildNameButtons(Bank? listed) {
    final canContinue = _name.text.trim().isNotEmpty && !_isAnswered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton(
          onPressed: listed != null
              ? () => _pick(listed)
              : canContinue
                  ? _useName
                  : null,
          style: teachPrimaryButtonStyle(context),
          child: Text(
            listed == null
                ? context.l10nText('Continue')
                : context.l10nFilled(
                    'Use {bank}',
                    {'bank': context.l10nText(listed.name)},
                  ),
            textAlign: TextAlign.center,
          ),
        ),
        if (listed != null)
          TextButton(
            onPressed: () => setState(() => _keptName = _name.text.trim()),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.textSecondary(context),
            ),
            child: Text(context.l10nText("No, it's another bank")),
          ),
      ],
    );
  }

  InputDecoration _boxDecoration() {
    OutlineInputBorder border(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color),
        );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: AppColors.surfaceColor(context),
      border: border(AppColors.borderColor(context)),
      enabledBorder: border(AppColors.borderColor(context)),
      focusedBorder: border(AppColors.accent(context)),
    );
  }
}
