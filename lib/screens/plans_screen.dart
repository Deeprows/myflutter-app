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
  String _manualMethod = 'opay';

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
                Text(
                  premium ? 'You are Premium' : 'Choose your plan',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 24, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 14),
                // The campaign countdown is temporary and only appears
                // while the festive offer is available to non-Premium users.
                // Once it ends, the permanent subscription status remains the
                // source of truth for each user's own Premium expiry.
                if (premium)
                  _activeCard()
                else if (_festiveOfferActive)
                  _festiveCountdownCard(),
                _premiumCard(premium),
                const SizedBox(height: 12),
                if (!premium) ...[
                  _tokenRequestCard(),
                  const SizedBox(height: 12),
                  _continueButton(_startup ? 'Continue with ads' : 'Maybe later'),
                  const SizedBox(height: 14),
                ] else _continueButton('Continue'),
                const SizedBox(height: 14),
                _manualTokenCard(),
                const SizedBox(height: 14),
                _manualCard(),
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

  Widget _activeCard() {
    final expiry = _sub.expiresAt;
    final days = _sub.daysLeft;
    final renewalSoon = days != null && days <= 3;
    final green = const Color(0xFF18C78B);
    final softGreen = const Color(0xFFB5FFE4);
    final decoder = _decoderNumber;
    final formattedDecoder = decoder != null && decoder.length == 10
        ? '${decoder.substring(0, 3)} ${decoder.substring(3, 6)} ${decoder.substring(6)}'
        : 'Not issued yet';

    Widget detail(String label, String value, {bool copyable = false}) {
      return Expanded(
        child: Container(
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .075),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: Colors.white.withValues(alpha: .08)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: softGreen.withValues(alpha: .85), fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: .55)),
            const SizedBox(height: 7),
            Row(children: [
              Expanded(child: SelectableText(value, maxLines: 2,
                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w900))),
              if (copyable && decoder != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                  padding: EdgeInsets.zero,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: decoder));
                    if (mounted) _toast('Decoder number copied');
                  },
                  icon: const Icon(Icons.copy_rounded, size: 15, color: Colors.white70),
                ),
            ]),
          ]),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(25),
          gradient: const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF075C46), Color(0xFF063B31), Color(0xFF092B29)],
          ),
          border: Border.all(color: green.withValues(alpha: .72), width: 1.25),
          boxShadow: [BoxShadow(color: green.withValues(alpha: .10), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('My subscription', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(color: green.withValues(alpha: .24), borderRadius: BorderRadius.circular(99), border: Border.all(color: softGreen.withValues(alpha: .25))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 7, height: 7, decoration: const BoxDecoration(color: Color(0xFFB5FFE4), shape: BoxShape.circle)),
                const SizedBox(width: 7),
                const Text('ACTIVE', style: TextStyle(color: Color(0xFFB5FFE4), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: .5)),
              ]),
            ),
          ]),
          const SizedBox(height: 17),
          Row(children: [
            Container(
              width: 82, height: 82,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: softGreen, width: 4)),
              alignment: Alignment.center,
              child: Text(days?.toString() ?? '✓', style: const TextStyle(color: Colors.white, fontSize: 29, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(width: 15),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(days == null ? 'Premium is active' : '$days days remaining',
                style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900, height: 1.1)),
              const SizedBox(height: 5),
              Text(renewalSoon ? 'Renew soon to avoid interruption' : 'Premium is running smoothly',
                style: TextStyle(color: softGreen.withValues(alpha: .9), fontSize: 13, fontWeight: FontWeight.w600)),
            ])),
          ]),
          const SizedBox(height: 16),
          Row(children: [
            detail('EXPIRY DATE', expiry == null ? 'Unavailable' : _formatExpiry(expiry)),
            const SizedBox(width: 9),
            detail('DECODER NUMBER', formattedDecoder, copyable: true),
          ]),
          const SizedBox(height: 13),
          Text(
            'Your Premium access is checked against the Deeprowss server. Renew before this date to avoid interruption.',
            style: TextStyle(color: softGreen.withValues(alpha: .9), fontSize: 12.5, height: 1.45, fontWeight: FontWeight.w600),
          ),
          if (_sub.isFestivePremium) ...[
            const SizedBox(height: 7),
            const Text('Your complimentary Premium access is included.',
              style: TextStyle(color: Color(0xFFB5FFE4), fontSize: 12, fontWeight: FontWeight.w800)),
          ],
          const SizedBox(height: 13),
          SizedBox(
            width: double.infinity, height: 46,
            child: OutlinedButton(
              onPressed: _refreshingSubscription ? null : _refreshSubscriptionStatus,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white.withValues(alpha: .07),
                side: BorderSide(color: softGreen.withValues(alpha: .28)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _refreshingSubscription
                  ? const SizedBox(width: 19, height: 19, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Refresh subscription status', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _premiumCard(bool premium) {
    Widget feature(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Icon(Icons.check_circle_rounded, size: 18, color: Ui.green),
        const SizedBox(width: 8),
        Expanded(child: Text(t, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
      ]),
    );
    return _box(
      highlight: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 42, height: 42,
            decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Ui.red, Ui.redSoft])),
            child: const Icon(Icons.workspace_premium_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 12),
          const Expanded(child: Text('Premium', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Ui.red.withValues(alpha: .18), borderRadius: BorderRadius.circular(14)),
            child: Text('NO ADS', style: TextStyle(color: Ui.redSoft, fontSize: 11, fontWeight: FontWeight.w900)),
          ),
        ]),
        const SizedBox(height: 14),
        _pricingPicker(),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(_plan.shownPrice, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900))),
          Text(' / ' + _plan.label, style: TextStyle(color: Ui.muted, fontSize: 14)),
        ]),
        if (_plan.localDisplay != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('Actual transfer: ' + _plan.ngnDisplay + ' · Local estimate: ' + _plan.localDisplay!,
              style: TextStyle(color: Ui.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 12),
        feature('No pop-ups'),
        feature('Stream without interruptions'),
        feature('Unlimited movies, series and downloads'),
        feature('Premium Smart Decoder access'),
        feature('Pay securely by card, bank transfer or USSD with Paystack'),
        feature('Manual payment with OPay or USDT (TRC20)'),
        feature('Plans from 7 days up to 365 days'),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _payWithPaystack,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.lock_rounded),
            label: Text(
              _busy
                  ? 'Connecting to Paystack…'
                  : 'Pay securely with Paystack · ${_plan.ngnDisplay}',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: Ui.green,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text('Your selected ${_plan.label} plan is charged in naira. Premium activates only after Paystack confirms the payment.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.35)),
      ]),
    );
  }

  Widget _pricingPicker() {
    final currency = _priced?.currency ?? _currency;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text('Pricing country / currency', style: TextStyle(color: Ui.muted, fontSize: 12.5, fontWeight: FontWeight.w700))),
        if (_loadingPlans) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
      const SizedBox(height: 6),
      DropdownButtonFormField<String>(
        key: ValueKey('premium-country-$_country'),
        initialValue: _country,
        isExpanded: true,
        decoration: const InputDecoration(prefixIcon: Icon(Icons.public_rounded), isDense: true),
        items: [
          const DropdownMenuItem(value: 'auto', child: Text('Automatic (device region)')),
          for (final item in kPricingCountries)
            DropdownMenuItem(value: item[0], child: Text(item[1] + ' (' + currencyForCountry(item[0]) + ')')),
        ],
        onChanged: (value) {
          if (value == null || value == _country) return;
          setState(() => _country = value);
          _loadPlans();
        },
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<int>(
        key: ValueKey('premium-plan-' + currency + '-' + _plans.length.toString() + '-' + _days.toString()),
        initialValue: _plan.days,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Choose Premium duration', prefixIcon: Icon(Icons.timer_outlined), isDense: true),
        items: [
          for (final item in _plans)
            DropdownMenuItem(
              value: item.days,
              child: Row(children: [
                Expanded(child: Text(item.label, style: const TextStyle(fontWeight: FontWeight.w700))),
                Text(
                  item.usdDisplay != null
                      ? item.shownPrice + ' ≈ ' + item.usdDisplay!
                      : item.shownPrice,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ]),
            ),
        ],
        onChanged: (value) { if (value != null) setState(() => _days = value); },
      ),
      if (_priced != null && _priced!.currency != _currency)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text('No live rate for ' + _currency + ' yet. Showing ' + _priced!.currency + '.',
            style: TextStyle(color: Ui.muted, fontSize: 11.5)),
        ),
    ]);
  }

  Widget _tokenRequestCard() {
    final st = _tokenState.state;
    final days = _plan.days;
    Widget body;
    if (_tokenChecking) {
      body = const Center(
        child: Padding(
          padding: EdgeInsets.all(8),
          child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.4)),
        ),
      );
    } else if (st == 'ready' && _tokenState.token != null) {
      body = _tokenReadyBlock();
    } else if (st == 'pending') {
      body = _tokenPendingBlock();
    } else {
      body = _tokenAskBlock(days);
    }
    return _box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Request a token',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          body,
          if (_tokenError != null) ...[
            const SizedBox(height: 10),
            Text(_tokenError!,
                style: TextStyle(color: Ui.redSoft, fontSize: 13, height: 1.3)),
          ],
        ],
      ),
    );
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

  Widget _manualTokenCard() => _box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Already have a token?',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            Text('Paste the Premium token you received and activate your subscription.',
                style: TextStyle(color: Ui.muted, fontSize: 13, height: 1.3)),
            const SizedBox(height: 10),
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
          ],
        ),
      );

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
    Widget choice(String id, String label, IconData icon) {
      final on = _manualMethod == id;
      return Expanded(child: OutlinedButton.icon(
        onPressed: () => setState(() => _manualMethod = id),
        icon: Icon(icon, size: 18),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        style: OutlinedButton.styleFrom(
          foregroundColor: on ? Ui.text : Ui.muted,
          backgroundColor: on ? Ui.red.withValues(alpha: .16) : Ui.bg,
          side: BorderSide(color: on ? Ui.red : Ui.line),
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 7),
        ),
      ));
    }
    return _box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_sub.isPremium ? 'Renew Premium manually' : 'Manual Premium payment', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
        const SizedBox(height: 5),
        Text('Choose OPay or USDT, transfer the amount, then send your receipt on WhatsApp. We confirm your payment and activate Premium.',
          style: TextStyle(color: Ui.muted, fontSize: 13, height: 1.35)),
        const SizedBox(height: 12),
        Row(children: [
          choice('opay', 'OPay', Icons.account_balance_rounded),
          const SizedBox(width: 8),
          choice('crypto', 'USDT · TRC20', Icons.currency_bitcoin_rounded),
        ]),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(color: Ui.bg.withValues(alpha: .55), borderRadius: BorderRadius.circular(15), border: Border.all(color: Ui.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_manualMethod == 'opay') ...[
              detail('Provider', (bank['provider'] ?? bank['name'] ?? 'OPay').toString()),
              detail('Account name', (bank['account_name'] ?? 'Taiwo').toString()),
              detail('Account number', (bank['account_number'] ?? '').toString(), copy: true),
              Text('Transfer ' + _plan.ngnDisplay + ' for ' + _plan.label + local + '.',
                style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.35)),
            ] else ...[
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
            ],
          ]),
        ),
        const SizedBox(height: 12),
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
        const SizedBox(height: 6),
        Center(child: Text('WhatsApp helpline: +234 704 162 9630', style: TextStyle(color: Ui.muted, fontSize: 12))),
      ]),
    );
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
