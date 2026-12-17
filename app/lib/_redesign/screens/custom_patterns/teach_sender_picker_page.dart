import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/custom_patterns_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';

/// The Teach a Bank tool: banks and senders in the inbox that Totals can't
/// read yet, ready to teach, then the banks the user taught and the ones
/// Totals already reads.
class TeachSenderPickerPage extends StatefulWidget {
  const TeachSenderPickerPage({super.key, this.returnBankOnFinish = false});

  /// Pop with the taught bank's id, for the Add Account sheet. Otherwise the
  /// page offers to add an account itself.
  final bool returnBankOnFinish;

  @override
  State<TeachSenderPickerPage> createState() => _TeachSenderPickerPageState();
}

class _TeachSenderPickerPageState extends State<TeachSenderPickerPage> {
  final CustomPatternService _service = CustomPatternService.instance;
  late Future<_HubData> _future;
  bool _showSupported = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_HubData> _load({bool force = false}) async {
    final sources = await _service.loadSources(force: force);
    final taughtByBank = <int, int>{};
    for (final pattern in await _service.customPatterns()) {
      taughtByBank[pattern.bankId] = (taughtByBank[pattern.bankId] ?? 0) + 1;
    }
    return _HubData(sources: sources, taughtByBank: taughtByBank);
  }

  Future<void> _reload({bool force = true}) async {
    final future = _load(force: force);
    // A block, not an arrow: an arrow would hand setState the future, which
    // it refuses in debug builds, and the list would stay as it was.
    setState(() {
      _future = future;
    });
    await future;
  }

  Future<void> _openSource(TeachSource source) async {
    var bank = source.bank;
    if (bank == null) {
      bank = await showModalBottomSheet<Bank>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => IdentifyBankSheet(address: source.address),
      );
      if (bank == null || !mounted) return;
    }
    final chosen = bank;

    final bankId = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => TeachKindsPage(
          source: source,
          bank: chosen,
          finishLabel: widget.returnBankOnFinish ? 'Continue' : null,
        ),
      ),
    );
    if (!mounted) return;
    if (bankId == null) {
      await _reload(force: false);
      return;
    }

    if (widget.returnBankOnFinish) {
      Navigator.of(context).pop(bankId);
      return;
    }
    if (!await _service.hasAccountForBank(bankId) && mounted) {
      await showRedesignAddAccountSheet(
        context,
        initialBankId: bankId,
        initialBank: chosen,
        accountHolderNameSuggestion:
            CustomPatternService.suggestHolderName(source),
      );
    }
    if (mounted) await _reload(force: false);
  }

  Future<void> _openTaught() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const CustomPatternsPage()),
    );
    if (mounted) await _reload(force: false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background(context),
      appBar: teachAppBar(context, context.l10nText('Teach a bank')),
      body: FutureBuilder<_HubData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return TeachMessageState(
              icon: AppIcons.sms_outlined,
              title: context.l10nText("Couldn't read your SMS"),
              message: context.l10nText(
                'Make sure Totals is allowed to read SMS, then try again.',
              ),
              actionLabel: context.l10nText('Try again'),
              onAction: _reload,
            );
          }
          return _buildList(snapshot.data ?? const _HubData());
        },
      ),
    );
  }

  Widget _buildList(_HubData data) {
    final ready = <TeachSource>[];
    final taught = <TeachSource>[];
    final supported = <TeachSource>[];
    for (final source in data.sources) {
      final bank = source.bank;
      if (bank != null && data.taughtByBank.containsKey(bank.id)) {
        taught.add(source);
      } else if (bank == null || source.patternCount == 0) {
        ready.add(source);
      } else {
        supported.add(source);
      }
    }

    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          _buildHero(),
          if (data.sources.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: TeachMessageState(
                icon: AppIcons.sms_outlined,
                title: context.l10nText('No bank messages found'),
                message: context.l10nText(
                  'Totals looks for senders whose messages mention amounts, balances or transfers.',
                ),
              ),
            ),
          if (ready.isNotEmpty) ...[
            TeachSectionLabel(context.l10nText("Banks Totals can't read yet")),
            for (final source in ready) _buildReadyTile(source),
          ],
          if (taught.isNotEmpty) ...[
            TeachSectionLabel(context.l10nText('Taught by you')),
            for (final source in taught)
              _buildTaughtTile(source, data.taughtByBank[source.bank!.id]!),
          ],
          if (supported.isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildSupportedToggle(supported.length),
            if (_showSupported)
              for (final source in supported) _buildSupportedTile(source),
          ],
          if (data.taughtByBank.isNotEmpty) ...[
            const SizedBox(height: 8),
            Center(
              child: TextButton.icon(
                onPressed: _openTaught,
                icon: const Icon(AppIcons.tune, size: 16),
                label: Text(context.l10nText("Manage what you've taught")),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHero() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.heroFill(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.onHero(context).withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  AppIcons.school_rounded,
                  size: 24,
                  color: AppColors.onHero(context),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.l10nText('Teach Totals a new bank'),
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.onHero(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            context.l10nText(
              "Totals reads your bank's SMS to track your money. If it can't read one of your banks yet, show it how in a few taps. Your messages never leave this phone.",
            ),
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: AppColors.onHero(context).withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReadyTile(TeachSource source) {
    final bank = source.bank;
    final transactions = source.transactionLikeCount;
    return _SourceTile(
      bank: bank,
      label: bank?.shortName ?? source.address,
      title: bank == null ? source.address : context.l10nText(bank.name),
      subtitle: [
        if (bank == null) context.l10nText('New sender'),
        '$transactions ${context.l10nText(transactions == 1 ? 'payment message' : 'payment messages')}',
      ].join(' · '),
      subtitleColor: AppColors.textSecondary(context),
      trailing: TeachPill(
        label: context.l10nText('Teach'),
        onTap: () => _openSource(source),
      ),
      onTap: () => _openSource(source),
    );
  }

  Widget _buildTaughtTile(TeachSource source, int types) {
    final bank = source.bank!;
    return _SourceTile(
      bank: bank,
      label: bank.shortName,
      title: context.l10nText(bank.name),
      subtitle:
          '$types ${context.l10nText(types == 1 ? 'message type taught' : 'message types taught')}',
      subtitleColor: AppColors.incomeSuccess,
      trailing: TeachPill(
        label: context.l10nText('Teach more'),
        filled: false,
        onTap: () => _openSource(source),
      ),
      onTap: () => _openSource(source),
    );
  }

  Widget _buildSupportedToggle(int count) {
    return TeachCard(
      onTap: () => setState(() => _showSupported = !_showSupported),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          const Icon(
            AppIcons.check_circle_rounded,
            size: 18,
            color: AppColors.incomeSuccess,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${context.l10nText('Totals already reads')} $count '
              '${context.l10nText(count == 1 ? 'of your banks' : 'of your banks')}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary(context),
              ),
            ),
          ),
          Icon(
            _showSupported
                ? AppIcons.keyboard_arrow_up
                : AppIcons.keyboard_arrow_down,
            size: 18,
            color: AppColors.textTertiary(context),
          ),
        ],
      ),
    );
  }

  Widget _buildSupportedTile(TeachSource source) {
    final bank = source.bank!;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: _SourceTile(
        bank: bank,
        label: bank.shortName,
        title: context.l10nText(bank.name),
        subtitle: context.l10nText('Teach a message it misses'),
        subtitleColor: AppColors.textSecondary(context),
        trailing: Icon(
          AppIcons.chevron_right_rounded,
          size: 18,
          color: AppColors.textTertiary(context),
        ),
        onTap: () => _openSource(source),
      ),
    );
  }
}

class _HubData {
  const _HubData({
    this.sources = const <TeachSource>[],
    this.taughtByBank = const <int, int>{},
  });

  final List<TeachSource> sources;

  /// Message types the user taught, by bank id.
  final Map<int, int> taughtByBank;
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.bank,
    required this.label,
    required this.title,
    required this.subtitle,
    required this.subtitleColor,
    required this.trailing,
    required this.onTap,
  });

  final Bank? bank;
  final String label;
  final String title;
  final String subtitle;
  final Color subtitleColor;
  final Widget trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TeachCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            TeachBankAvatar(bank: bank, label: label, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: subtitleColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Asks which bank an unknown sender belongs to, so its logo and name show
/// up. Pops with the [Bank] to save patterns under.
class IdentifyBankSheet extends StatefulWidget {
  const IdentifyBankSheet({super.key, required this.address});

  final String address;

  @override
  State<IdentifyBankSheet> createState() => _IdentifyBankSheetState();
}

class _IdentifyBankSheetState extends State<IdentifyBankSheet> {
  final CustomPatternService _service = CustomPatternService.instance;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();

  List<Bank> _catalog = const [];
  Bank? _selected;

  /// The bank the sender's name points to. Listed first, but the user picks.
  int? _bestMatchId;
  bool _notListed = false;
  bool _loading = true;
  bool _continuing = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.address;
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final catalog = await _service.catalogBanks();
    final guess = CustomPatternService.guessBank(widget.address, catalog);
    if (!mounted) return;
    setState(() {
      _catalog = guess == null
          ? catalog
          : [guess, ...catalog.where((bank) => bank.id != guess.id)];
      _bestMatchId = guess?.id;
      _loading = false;
    });
  }

  List<Bank> get _filtered {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _catalog;
    return _catalog
        .where(
          (bank) =>
              bank.name.toLowerCase().contains(query) ||
              bank.shortName.toLowerCase().contains(query),
        )
        .toList();
  }

  bool get _canContinue =>
      !_continuing &&
      (_notListed ? _nameController.text.trim().isNotEmpty : _selected != null);

  Future<void> _continue() async {
    setState(() => _continuing = true);
    final Bank bank;
    if (_notListed) {
      bank = await _service.newCustomBank(
        name: _nameController.text,
        address: widget.address,
      );
    } else {
      final picked = _selected!;
      bank = Bank(
        id: picked.id,
        name: picked.name,
        shortName: picked.shortName,
        codes: [widget.address],
        image: picked.image,
        maskPattern: picked.maskPattern,
        uniformMasking: picked.uniformMasking,
        simBased: picked.simBased,
        colors: picked.colors,
      );
    }
    if (mounted) Navigator.of(context).pop(bank);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final inputDecoration = InputDecoration(
      isDense: true,
      filled: true,
      fillColor: AppColors.surfaceColor(context),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.borderColor(context)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.borderColor(context)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.accent(context)),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.88),
        decoration: BoxDecoration(
          color: AppColors.background(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + media.viewPadding.bottom),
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
            Text(
              '${context.l10nText('Which bank sends')} “${widget.address}”?',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary(context),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10nText(
                "Pick it so its name and logo show up. If it isn't listed, name it yourself.",
              ),
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: AppColors.textSecondary(context),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              decoration: inputDecoration.copyWith(
                hintText: context.l10nText('Search banks'),
                prefixIcon: const Icon(AppIcons.search, size: 18),
              ),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final bank in _filtered)
                          _buildOption(
                            selected: !_notListed && _selected?.id == bank.id,
                            leading: TeachBankAvatar(
                              bank: bank,
                              label: bank.shortName,
                              size: 34,
                            ),
                            title: context.l10nText(bank.shortName),
                            subtitle: bank.id == _bestMatchId
                                ? '${context.l10nText('Best match')} · '
                                    '${context.l10nText(bank.name)}'
                                : context.l10nText(bank.name),
                            onTap: () => setState(() {
                              _selected = bank;
                              _notListed = false;
                            }),
                          ),
                        _buildOption(
                          selected: _notListed,
                          leading: const TeachBankAvatar(
                            bank: null,
                            label: '+',
                            size: 34,
                          ),
                          title: context.l10nText('Not in the list'),
                          subtitle: context.l10nText('Name the bank yourself'),
                          onTap: () => setState(() => _notListed = true),
                        ),
                      ],
                    ),
            ),
            if (_notListed) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: inputDecoration.copyWith(
                  labelText: context.l10nText('Bank name'),
                ),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _canContinue ? _continue : null,
                style: teachPrimaryButtonStyle(context),
                child: Text(context.l10nText('Continue')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOption({
    required bool selected,
    required Widget leading,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary(context),
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary(context),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? AppIcons.check_circle_rounded
                  : AppIcons.add_circle_outline,
              size: 20,
              color: selected
                  ? AppColors.accent(context)
                  : AppColors.textTertiary(context),
            ),
          ],
        ),
      ),
    );
  }
}
