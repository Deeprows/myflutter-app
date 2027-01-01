import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../services/ad_scheduler.dart';
import '../services/install_id.dart';
import '../services/subscription_service.dart';
import '../theme/app_theme.dart';
import '../utils/currency_map.dart';
import 'browser_screen.dart' show openExternally;
import 'paystack_checkout_screen.dart';

/// Builds the WhatsApp link for people who pay manually. The person's ID is
/// added to the message so the new subscription can be switched on for the
/// right phone. Returns null while no WhatsApp address is set.
Uri? buildWhatsappUri(String baseUrl, String message, String installId) {
  final base = baseUrl.trim();
  if (base.isEmpty) return null;
  final uri = Uri.tryParse(base);
  if (uri == null) return null;
  return uri.replace(queryParameters: {
    ...uri.queryParameters,
    'text': '$message\n\nMy ID: $installId',
  });
}

/// Free or Premium. Used as the start page ([onContinue] set) and, from the
/// menu or the ad page, as a normal page that closes with the back button.
class PlansScreen extends StatefulWidget {
  final VoidCallback? onContinue;
  const PlansScreen({super.key, this.onContinue});

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  final _sub = SubscriptionService.instance;
  Map<String, dynamic> _paymentConfig = {};
  String _manualMethod = ''; // '' = both alternatives closed
  bool? _tokenOpen;

  AdPlans? _priced;
  String _installId = '';
  String _country = 'auto';
  int _days = 30;
  bool _loadingPlans = true;
  bool _busy = false;
  bool _refreshingSubscription = false;
  String? _decoderNumber;

  // "Request a token" card (replaces the old Free card).
  final _contact = TextEditingController();
  final _manualToken = TextEditingController();
  TokenState _tokenState = const TokenState('unknown');
  bool _tokenChecking = true;
  String? _tokenError;
  String? _manualTokenError;
  Timer? _poll;

  bool get _startup => widget.onContinue != null;

  @override
  void initState() {
    super.initState();
    AdScheduler.instance.hold(); // no ad pop-up while choosing / paying
    _sub.addListener(_changed);
    unawaited(_loadPaymentAccounts());
    _load();
    // While a request is waiting, check frequently so a new token appears promptly.
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted &&
          _tokenState.state == 'pending' &&
          !_busy &&
          !_tokenChecking) {
        _checkToken();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _contact.dispose();
    _manualToken.dispose();
    _sub.removeListener(_changed);
    AdScheduler.instance.release();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    // The ID shown to the admin (manual payments) is the Gmail account's.
    final id = _sub.accountId ?? await InstallId.get();
    if (!mounted) return;
    setState(() => _installId = id);
    unawaited(_refreshSubscriptionStatus());
    unawaited(_checkToken());
    await _loadPlans();
  }

  Future<void> _refreshSubscriptionStatus() async {
    if (_refreshingSubscription) return;
    if (mounted) setState(() => _refreshingSubscription = true);
    await _sub.refresh(force: true);
    String? decoder;
    if (_sub.isPremium) {
      decoder = await _sub.issueDecoderNumber();
    }
    if (!mounted) return;
    setState(() {
      _decoderNumber = decoder;
      _refreshingSubscription = false;
    });
  }

  String _formatExpiry(DateTime value) {
    final d = value.toLocal();
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final minute = d.minute.toString().padLeft(2, '0');
    final second = d.second.toString().padLeft(2, '0');
    final period = d.hour >= 12 ? 'PM' : 'AM';
    return '${d.month}/${d.day}/${d.year}, $hour:$minute:$second $period';
  }

  // ------------------------------------------------------ token request

  Future<void> _checkToken() async {
    try {
      final st = await _sub.tokenStatus();
      if (!mounted) return;
      setState(() {
        _tokenState = st;
        _tokenChecking = false;
      });
    } catch (_) {
      if (mounted) setState(() => _tokenChecking = false);
    }
  }

  Future<void> _requestToken() async {
    if (_busy) return;
    final number = _contact.text.trim();
    final digits = number.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7 || digits.length > 15) {
      setState(() => _tokenError =
          'Enter your WhatsApp number with country code, e.g. +234 801 234 5678');
      return;
    }
    if (_sub.accountId == null) {
      setState(() =>
          _tokenError = 'Please sign in with Google before requesting a token.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _tokenError = null;
    });
    final err = await _sub.requestToken(
      contact: number,
      days: _plan.days,
      currency: _priced?.currency ?? _currency,
    );
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _tokenError = err;
      });
      return;
    }
    await _checkToken();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!_sub.isPremium) _toast('Request sent ✅');
  }

  Future<void> _redeemToken(String token) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _manualTokenError = null;
    });
    final err = await _sub.redeemToken(token);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _manualTokenError = err;
    });
    if (err == null) {
      _manualToken.clear();
      await _checkToken();
      _toast('Premium activated. Thank you! 💗');
    }
  }

  Future<void> _messageOnWhatsapp() async {
    final uri = buildWhatsappUri(
      AppConfig.whatsappUrl,
      AppConfig.tokenRequestMessage,
      _installId,
    );
    final link = uri?.toString() ?? AppConfig.joinUrl;
    if (link.isEmpty) {
      _toast('The chat link is not set up yet');
      return;
    }
    if (!await openExternally(link) && mounted) {
      _toast('Could not open WhatsApp');
    }
  }

  Future<void> _payWithPaystack() async {
    if (_busy) return;
    if (_sub.accountId == null) {
      _toast('Please sign in with Google before paying with Paystack.');
      return;
    }
    final email = (await _sub.savedEmail()).trim();
    if (email.isEmpty) {
      _toast('Your Google account must have a valid e-mail address.');
      return;
    }

    setState(() => _busy = true);
    try {
      final checkout = await _sub.startCheckout(
        email: email,
        recurring: false,
        days: _plan.days,
      );
      if (!mounted) return;
      final doneUrl = Uri.parse(AppConfig.feedBase)
          .resolve('/sub/done')
          .toString();
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => PaystackCheckoutScreen(
            url: checkout.url,
            doneUrlPrefix: doneUrl,
          ),
        ),
      );
      if (!mounted) return;

      // Verify even when the checkout window was closed: the customer may
      // have completed a transfer before closing the page.
      final result = await _sub.confirm(checkout.reference);
      if (!mounted) return;
      if (result == PaymentResult.active) {
        await _refreshSubscriptionStatus();
        if (mounted) _toast('Payment confirmed. Deeprowss Premium is active!');
      } else if (result == PaymentResult.pending) {
        _toast('Payment is still processing. Refresh your subscription status shortly.');
      } else {
        _toast('Payment was not completed. No Premium access was added.');
      }
    } catch (e) {
      if (mounted) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _continue() {
    if (_startup) {
      widget.onContinue!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // ------------------------------------------------------------- actions

  Future<void> _loadPaymentAccounts() async {
    // Prefer the hosted payment_accounts.json so changes to OPay / USDT details
    // reach existing app installs; fall back to the bundled copy when offline.
    try {
      final response = await http.get(Uri.parse(AppConfig.paymentAccountsUrl))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['accounts'] is List && mounted) {
          setState(() => _paymentConfig = data);
          return;
        }
      }
    } catch (_) {}
    try {
      final raw = await rootBundle.loadString('assets/data/payment_accounts.json');
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic> && mounted) setState(() => _paymentConfig = data);
    } catch (_) {}
  }

  Map<String, dynamic>? _paymentAccount(String id) {
    final rows = _paymentConfig['accounts'];
    if (rows is! List) return null;
    for (final row in rows) {
      if (row is Map && row['id'] == id && row['enabled'] != false) {
        return Map<String, dynamic>.from(row);
      }
    }
    return null;
  }

  Future<void> _copyPayment(String value, String label) async {
    if (value.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) _toast('$label copied');
  }

  Future<void> _sendManualReceipt() async {
    if (_sub.accountId == null) {
      _toast('Please sign in with Google in the Deeprowss App before making a Premium payment.');
      return;
    }
    final account = _manualMethod == 'opay' ? _paymentAccount('opay') : _paymentAccount('wallet');
    final network = (account?['network'] ?? 'TRC20').toString();
    final method = _manualMethod == 'opay' ? 'OPay transfer' : 'USDT ' + network + ' wallet';
    final days = _plan.days;
    final local = _plan.localDisplay == null ? '' : ' (local estimate: ' + _plan.localDisplay! + ')';
    final usd = _plan.usdDisplay ?? (_priced?.currency == 'USD' ? _plan.localDisplay : null);
    final cryptoLine = _manualMethod == 'crypto' && usd != null ? 'USDT estimate: ' + usd + '\n' : '';
    final message = 'Hello Deeprowss, I have made a manual Premium payment.\n'
        'Plan: ' + _plan.label + ' (' + days.toString() + ' days)\n'
        'Payment method: ' + method + '\n'
        'Amount: ' + _plan.ngnDisplay + local + '\n'
        + cryptoLine +
        'Please confirm my payment and activate Premium. I will attach my receipt.';
    final whatsapp = (_paymentConfig['receipt_whatsapp'] ?? AppConfig.receiptWhatsappUrl).toString();
    final uri = buildWhatsappUri(whatsapp, message, _installId);
    if (uri == null || !await openExternally(uri.toString())) {
      if (mounted) _toast('Could not open WhatsApp');
    }
  }

  Future<void> _checkManualActivation() async {
    if (_sub.accountId == null) {
      _toast('Please sign in with Google to check your Premium account.');
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    await _sub.refresh(force: true);
    final active = _sub.isPremium;
    final decoder = active ? await _sub.issueDecoderNumber() : null;
    if (!mounted) return;
    setState(() => _busy = false);
    if (!active) {
      _toast('Payment is not confirmed yet. Please send your receipt on WhatsApp first.');
      return;
    }
    final display = decoder == null ? '' : decoder.substring(0,3) + ' ' + decoder.substring(3,6) + ' ' + decoder.substring(6);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ui.panel,
        title: const Text('Premium activated 🎉'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your Premium is active. Use this Decoder number on the EXE and Android TV:'),
            const SizedBox(height: 10),
            if (display.isNotEmpty) SelectableText(display, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 2))
            else const Text('Open Smart Decoder to retrieve your Decoder number.'),
          ],
        ),
        actions: [
          if (decoder != null) TextButton(
            onPressed: () async { await Clipboard.setData(ClipboardData(text: decoder)); if (ctx.mounted) Navigator.pop(ctx); if (mounted) _toast('Decoder number copied'); },
            child: const Text('Copy Decoder number'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
        ],
      ),
    );
  }

  String get _effectiveCountry => _country == 'auto' ? (_sub.deviceCountry ?? '') : _country;
  String get _currency => currencyForCountry(_effectiveCountry);
  List<AdPlan> get _plans => _priced?.plans ?? AdPlan.fallback();
  AdPlan get _plan => _plans.firstWhere((p) => p.days == _days, orElse: () => _plans.first);
  String get _shownPrice => _plan.shownPrice;

  Future<void> _loadPlans() async {
    final wanted = _currency;
    if (mounted) setState(() => _loadingPlans = true);
    final got = await _sub.loadAdPlans(currency: wanted);
    if (!mounted || wanted != _currency) return;
    setState(() {
      _priced = got;
      _loadingPlans = false;
      if (!got.plans.any((p) => p.days == _days)) _days = got.plans.first.days;
    });
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final premium = _sub.isPremium;
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: _startup
          ? null
          : AppBar(
              backgroundColor: Ui.bg,
              title: const Text('Plans',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
              children: [
                if (_startup) ...[
                  Image.asset('assets/splash/splash.png',
                      height: 84, fit: BoxFit.contain),
                  const SizedBox(height: 6),
                ],
                _heading(premium ? 'You are Premium' : 'Go Premium', 25),
                const SizedBox(height: 4),
                _note(premium
                    ? 'Renew any time below.'
                    : 'No ads, unlimited movies and downloads, and Premium Smart Decoder access.'),
                const SizedBox(height: 16),
                if (premium)
                  _activeCard()
                else if (_festiveOfferActive)
                  _festiveCountdownCard(),
                _checkoutCard(premium),
                const SizedBox(height: 22),
                _heading('Other ways to pay', 16),
                const SizedBox(height: 8),
                _manualCard(),
                const SizedBox(height: 12),
                _tokenCard(premium),
                const SizedBox(height: 14),
                _continueButton(premium
                    ? 'Continue'
                    : (_startup ? 'Continue with ads' : 'Maybe later')),
                const SizedBox(height: 12),
                _note('WhatsApp helpline: +234 704 162 9630', center: true),
                _idLine(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _box({required Widget child, bool highlight = false}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Ui.panel,
          gradient: highlight
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Ui.red.withValues(alpha: .16), Ui.panel, Ui.panel],
                  stops: const [0, .55, 1],
                )
              : null,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
              color: highlight ? Ui.red.withValues(alpha: .5) : Ui.line,
              width: highlight ? 1.3 : 1),
        ),
        child: child,
      );

  bool get _festiveOfferActive =>
      DateTime.now().isBefore(DateTime(2027, 1, 11));

  Widget _festiveCountdownCard() {
    final seconds = DateTime(2027, 1, 11)
        .difference(DateTime.now())
        .inSeconds;
    final days = seconds <= 0 ? 0 : (seconds / Duration.secondsPerDay).ceil();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _box(
        highlight: true,
        child: Row(children: [
          Container(
            width: 46, height: 46,
            decoration: BoxDecoration(
              color: const Color(0xFFFFD889).withValues(alpha: .15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFD889), size: 25),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('FESTIVE PREMIUM GIFT',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: .7, color: Color(0xFFFFD889))),
            const SizedBox(height: 3),
            Text('$days days to go',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            const SizedBox(height: 2),
            Text('Register before the offer ends to claim your 15 days of Premium at no cost.',
              style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.35)),
          ])),
        ]),
      ),
    );
  }

  Widget _heading(String t, double size) => Text(t,
      style: TextStyle(fontSize: size, fontWeight: FontWeight.w900));

  Widget _note(String t, {bool center = false}) => Text(t,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: TextStyle(color: Ui.muted, fontSize: 12.5, height: 1.4));

  Widget _activeCard() {
    final expiry = _sub.expiresAt;
    final days = _sub.daysLeft;
    final soon = days != null && days <= 3;
    final accent = soon ? const Color(0xFFFFD27A) : const Color(0xFFB5FFE4);
    final decoder = _decoderNumber;
    final shown = decoder != null && decoder.length == 10
        ? '${decoder.substring(0, 3)} ${decoder.substring(3, 6)} ${decoder.substring(6)}'
        : 'Not issued yet';
    const white = TextStyle(color: Colors.white, fontWeight: FontWeight.w800);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF075C46), Color(0xFF082C28)],
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('My subscription', style: white)),
          Icon(Icons.circle, size: 8, color: accent),
          const SizedBox(width: 6),
          Text(soon ? 'Ends soon' : 'Active',
              style: white.copyWith(color: accent, fontSize: 12.5)),
        ]),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(days?.toString() ?? '✓',
                  style: white.copyWith(fontSize: 72, height: 1.05, color: accent)),
              const SizedBox(width: 10),
              Text(
                  days == null
                      ? 'Premium is active'
                      : (days == 1 ? 'day remaining' : 'days remaining'),
                  style: white.copyWith(fontSize: 18)),
            ],
          ),
        ),
        Text(
            expiry == null ? 'Expiry date unavailable' : 'Expires ${_formatExpiry(expiry)}',
            style: white.copyWith(color: Colors.white70, fontSize: 12.5)),
        if (_sub.isFestivePremium)
          Text('Your complimentary Premium access is included.',
              style: white.copyWith(color: accent, fontSize: 12)),
        const Divider(color: Colors.white24, height: 28),
        Text('Decoder number',
            style: white.copyWith(color: Colors.white70, fontSize: 12)),
        Row(children: [
          Expanded(
              child: SelectableText(shown,
                  style: white.copyWith(fontSize: 21, letterSpacing: 1.5))),
          if (decoder != null)
            IconButton(
              tooltip: 'Copy Decoder number',
              onPressed: () => _copyPayment(decoder, 'Decoder number'),
              icon: const Icon(Icons.copy_rounded, size: 19, color: Colors.white),
            ),
          IconButton(
            tooltip: 'Refresh subscription status',
            onPressed: _refreshingSubscription ? null : _refreshSubscriptionStatus,
            icon: _refreshingSubscription
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.refresh_rounded, color: Colors.white),
          ),
        ]),
      ]),
    );
  }

  Widget _checkoutCard(bool premium) {
    return _box(
      highlight: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: _heading(premium ? 'Renew Premium' : 'Choose your duration', 18)),
          if (_loadingPlans)
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: 12),
        _planGrid(),
        const SizedBox(height: 12),
        _countryPicker(),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _busy ? null : _payWithPaystack,
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.lock_rounded),
          label: Text(
            _busy ? 'Please wait…' : 'Pay ${_plan.ngnDisplay} with Paystack',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0BA4DB),
            foregroundColor: const Color(0xFF011B33),
            padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        const SizedBox(height: 9),
        _note('Card, bank transfer or USSD. Charged in naira, and Premium activates once Paystack confirms.',
            center: true),
      ]),
    );
  }

  Widget _planGrid() => LayoutBuilder(builder: (context, box) {
        final width = (box.maxWidth - 8) / 2;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final item in _plans)
            SizedBox(
              width: width,
              child: Semantics(
                button: true,
                selected: item.days == _plan.days,
                child: Material(
                  color: item.days == _plan.days ? Ui.red.withValues(alpha: .16) : Ui.bg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                        color: item.days == _plan.days ? Ui.red : Ui.line,
                        width: item.days == _plan.days ? 2 : 1),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => _days = item.days),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _note(item.label),
                        const SizedBox(height: 3),
                        _heading(item.shownPrice, 17),
                        if (item.usdDisplay != null) _note('≈ ${item.usdDisplay}'),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]);
      });

  Widget _countryPicker() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
        key: ValueKey('premium-country-$_country'),
        initialValue: _country,
        isExpanded: true,
        decoration: const InputDecoration(
            labelText: 'Show prices for', prefixIcon: Icon(Icons.public_rounded), isDense: true),
        items: [
          const DropdownMenuItem(value: 'auto', child: Text('My region')),
          for (final item in kPricingCountries)
            DropdownMenuItem(
                value: item[0],
                child: Text('${item[1]} (${currencyForCountry(item[0])})',
                    overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (value) {
          if (value == null || value == _country) return;
          setState(() => _country = value);
          _loadPlans();
        },
      ),
      if (_priced != null && _priced!.currency != _currency)
        _note('No live rate for $_currency yet. Showing ${_priced!.currency}.'),
    ]);
  }

  Widget _option({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool open,
    required VoidCallback onTap,
    required List<Widget> children,
  }) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          onTap: onTap,
          leading: Icon(icon, color: Ui.redSoft),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: _note(subtitle),
          trailing: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
      ]);

  Widget _panel(Widget child) => Material(
        color: Ui.panel,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20), side: BorderSide(color: Ui.line)),
        child: child,
      );

  Widget _tokenCard(bool premium) {
    final st = _tokenState.state;
    final open = _tokenOpen ?? (!premium && (st == 'ready' || st == 'pending'));
    return _panel(_option(
      icon: Icons.key_rounded,
      title: premium ? 'Redeem a token' : 'Use or request a token',
      subtitle: !premium && st == 'ready'
          ? 'Your token is ready'
          : (!premium && st == 'pending' ? 'Your request is waiting' : 'Activate Premium with a code'),
      open: open,
      onTap: () => setState(() => _tokenOpen = !open),
      children: [
        ..._redeemFields(),
        if (!premium) ...[
          const Divider(height: 28),
          if (_tokenChecking)
            const Center(child: CircularProgressIndicator(strokeWidth: 2.4))
          else if (st == 'ready' && _tokenState.token != null)
            _tokenReadyBlock()
          else if (st == 'pending')
            _tokenPendingBlock()
          else
            _tokenAskBlock(_plan.days),
          if (_tokenError != null)
            Text(_tokenError!, style: TextStyle(color: Ui.redSoft, fontSize: 13)),
        ],
      ],
    ));
  }

  Widget _tokenAskBlock(int days) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Enter your WhatsApp number with country code. We will send your token there after payment details are confirmed.',
            style: TextStyle(color: Ui.muted, fontSize: 13.5, height: 1.3),
          ),
          const SizedBox(height: 12),
          Text('Token request amount: ${_plan.shownPrice}',
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          TextField(
            controller: _contact,
            maxLength: 20,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+\- ()]')),
            ],
            onChanged: (_) {
              if (_tokenError != null) setState(() => _tokenError = null);
            },
            onSubmitted: (_) => _requestToken(),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.chat_rounded),
              hintText: 'WhatsApp number, e.g. +234 801 234 5678',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _requestToken,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF22B25D),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24)),
              ),
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: Colors.white))
                  : Text('Request $days-day token',
                      style: const TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _messageOnWhatsapp,
              child: Text('Or message us on WhatsApp',
                  style: TextStyle(
                      color: Ui.redSoft,
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      );

  Widget _tokenPendingBlock() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(Icons.hourglass_top_rounded, color: Ui.muted, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Request sent. Your token will appear here by itself once your payment is confirmed.',
                style: TextStyle(color: Ui.muted, fontSize: 13.5, height: 1.3),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      await _checkToken();
                      if (mounted) setState(() => _busy = false);
                    },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Check now'),
            ),
          ),
          TextButton(
            onPressed: _messageOnWhatsapp,
            child: Text('Need help? Chat on WhatsApp',
                style: TextStyle(color: Ui.redSoft)),
          ),
        ],
      );

  Widget _tokenReadyBlock() {
    final t = _tokenState.token!;
    final d = _tokenState.days;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(d > 0 ? 'Your token is ready ($d days)' : 'Your token is ready',
            style: TextStyle(color: Ui.green, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: Ui.bg.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Ui.line),
          ),
          child: SelectableText(t,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 2)),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : () => _redeemToken(t),
            icon: const Icon(Icons.check_circle_rounded),
            label: const Text('Activate now'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF22B25D),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _continueButton(String label) => SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: _busy ? null : _continue,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
            side: BorderSide(color: Ui.line),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          ),
          child: Text(label,
              style: const TextStyle(
                  fontSize: 15.5, fontWeight: FontWeight.w800)),
        ),
      );

  List<Widget> _redeemFields() => [
            TextField(
              controller: _manualToken,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 24,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')),
                TextInputFormatter.withFunction((oldValue, newValue) => newValue.copyWith(
                  text: newValue.text.toUpperCase(),
                  selection: newValue.selection,
                )),
              ],
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.key_rounded),
                hintText: 'Paste your token',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : () => _redeemToken(_manualToken.text),
              icon: const Icon(Icons.verified_rounded),
              label: const Text('Activate Subscription'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF22B25D),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24)),
              ),
            ),
            if (_manualTokenError != null) ...[
              const SizedBox(height: 10),
              Text(_manualTokenError!,
                  style: TextStyle(color: Ui.redSoft, fontSize: 13, height: 1.3)),
            ],
          ];

  Widget _manualCard() {
    final bank = _paymentAccount('opay') ?? {
      'provider': AppConfig.payBankProvider,
      'account_name': AppConfig.payBankAccountName,
      'account_number': AppConfig.payBankAccountNumber,
    };
    final wallet = _paymentAccount('wallet') ?? {
      'provider': AppConfig.payCryptoProvider,
      'network': AppConfig.payCryptoNetwork,
      'wallet_name': AppConfig.payCryptoAccountName,
      'wallet_address': AppConfig.payCryptoAddress,
    };
    final local = _plan.localDisplay == null ? '' : ' · approximately ' + _plan.localDisplay! + ' in your currency';
    Widget detail(String label, String value, {bool copy = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 105, child: Text(label, style: TextStyle(color: Ui.muted, fontSize: 12))),
        Expanded(child: SelectableText(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13))),
        if (copy) IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => _copyPayment(value, label),
          icon: Icon(Icons.copy_rounded, size: 18, color: Ui.redSoft),
        ),
      ]),
    );
    final actions = <Widget>[
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: (_busy || _sub.accountId == null) ? null : _sendManualReceipt,
          icon: const Icon(Icons.chat_rounded),
          label: const Text('Send payment receipt on WhatsApp'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 13)),
        )),
        const SizedBox(height: 6),
        Text(_sub.accountId == null
            ? 'Sign in with Google before paying so your Premium can be linked to your account.'
            : 'Attach your payment screenshot in WhatsApp. Your account ID is included automatically: $_installId',
          style: TextStyle(color: Ui.dim, fontSize: 11.5, height: 1.3)),
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: (_busy || _sub.accountId == null) ? null : _checkManualActivation,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.verified_user_outlined),
          label: const Text("I've paid — check Premium activation"),
        )),
    ];
    Widget method(String id, IconData icon, String title, String subtitle, List<Widget> info) =>
        _option(
          icon: icon,
          title: title,
          subtitle: subtitle,
          open: _manualMethod == id,
          onTap: () => setState(() => _manualMethod = _manualMethod == id ? '' : id),
          children: [...info, ...actions],
        );
    return _panel(Column(children: [
      method('opay', Icons.account_balance_rounded, 'OPay transfer', 'Send your receipt on WhatsApp', [
              detail('Provider', (bank['provider'] ?? bank['name'] ?? 'OPay').toString()),
              detail('Account name', (bank['account_name'] ?? 'Taiwo').toString()),
              detail('Account number', (bank['account_number'] ?? '').toString(), copy: true),
              Text('Transfer ' + _plan.ngnDisplay + ' for ' + _plan.label + local + '.',
                style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.35)),
      ]),
      const Divider(height: 1),
      method('crypto', Icons.currency_bitcoin_rounded, 'USDT (TRC20)', 'Send your receipt on WhatsApp', [
              detail('Wallet', (wallet['provider'] ?? wallet['name'] ?? 'USDT').toString()),
              detail('Network', (wallet['network'] ?? 'TRC20').toString()),
              detail('Wallet name', (wallet['wallet_name'] ?? wallet['account_name'] ?? 'Taiwo').toString()),
              detail('Address', (wallet['wallet_address'] ?? wallet['address'] ?? '').toString(), copy: true),
              Text(
                ((_plan.usdDisplay ?? (_priced?.currency == 'USD' ? _plan.localDisplay : null)) != null
                    ? 'Send approximately ' + (_plan.usdDisplay ?? _plan.localDisplay!) + ' worth of USDT'
                    : 'Send the USDT equivalent of ' + _plan.ngnDisplay) +
                    ' for ' + _plan.label + ' (naira price: ' + _plan.ngnDisplay + local + '). Use TRC20 only.',
                style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.35)),
      ]),
    ]));
  }

  Widget _idLine() {
    if (_installId.isEmpty) return const SizedBox.shrink();
    return Center(
      child: InkWell(
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: _installId));
          if (mounted) _toast('ID copied');
        },
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Text(
              'Your ID: ${_installId.length > 8 ? _installId.substring(0, 8) : _installId}…  (tap to copy)',
              style: TextStyle(color: Ui.dim, fontSize: 11.5)),
        ),
      ),
    );
  }
}
