import '../model/transaction.dart';
import '../money.dart';

/// Bump when parsing changes, so stored payments get re-parsed once.
const parserVersion = 6;

/// Facts pulled out of one bank SMS or payment-app notification.
class Parsed {
  const Parsed({
    required this.direction,
    required this.amountMinor,
    this.counterparty,
    this.vpa,
    this.account,
    this.otherAccount,
    this.ref,
    this.kindHint,
    this.atm = false,
    this.refund = false,
    this.selfHint = false,
  });

  final Direction direction;
  final int amountMinor;
  final String? counterparty;
  final String? vpa;
  final String? account;
  final String? otherAccount;
  final String? ref;
  final CounterpartyKind? kindHint;
  final bool atm;
  final bool refund;

  /// The bank itself called it a self / own-account transfer.
  final bool selfHint;
}

RegExp _re(String pattern) => RegExp(pattern, caseSensitive: false);

final _amount = _re(r'(?:₹|\brs\.?|\binr)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)');

// "debited by 500.0" (SBI style, no currency before the number).
final _bareAmount = _re(r'\b(?:debited|credited)\s+(?:by|with|for)\s+([0-9][0-9,]*(?:\.[0-9]{1,2})?)');

final _debit = _re(
  r'\b(debited|paid|spent|sent|withdrawn|withdrawal|purchase|payment of|txn of|transferred to|trf to|dr\b)',
);
final _credit = _re(r'\b(credited|received|deposited|refund(?:ed)?|reversed|reversal|cr\b)');

/// Never a completed transaction, whatever else the message says.
final _notDone = _re(
  r'\b(one time password|verification code|requested|requesting|'
  r'is due|due on|due date|(?:will|shall|would|to) be (?:auto-?)?(?:debited|deducted|credited|charged|refunded|paid|reversed|auto)|'
  r'if (?:the |your )?(?:amount|money|account)?\s*(?:is |was |has been |gets? )?(?:debited|deducted)|'
  r'(?:payment|transaction|txn) (?:is )?(?:pending|processing|in progress)|'
  r'refund\b.{0,60}\b(?:initiated|in progress|being processed)|'
  r'scheduled|autopay (?:set|registered)|failed|declined|unsuccessful|'
  r'min(?:imum)? amount|total amount due|bill generated|statement (?:is|for|has|of|generated))\b',
);

/// Usually an advert or a reminder. But banks also end real alerts with
/// "raise a request in the app", and shops are called "The Offer Store", so
/// these only count when the message doesn't state a completed payment.
final _maybeNoise = _re(
  r'\b(otp|request|reminder|autopay mandate|e-?mandate|offer|cashback of up to|eligible|pre-?approved|'
  r'loan of|emi of rs|statement)\b',
);

const _money = r'(?:₹|rs\.?|inr)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?';

/// Money has left: "debited", "spent", "Sent Rs.199", "₹60 paid".
final _doneDebit = _re(
  '\\b(?:debited|withdrawn|spent|(?:paid|sent) $_money)\\b|$_money\\s+(?:has been |was |is )?(?:paid|sent)\\b',
);

/// Points and store credit are not money received.
final _storeCredit = _re(
  r'\bcredited (?:to|in|into) (?:your |ur )?(?:[a-z]+ ){0,3}(?:wallet|points|coins|supercoins|rewards?|gift card)\b',
);

/// Someone paid you: "Asha paid you ₹200", "Payment of ₹200 received".
final _toYou = _re(
  '\\b(?:paid|sent|transferred) (?:$_money )?(?:to )?you\\b|'
  '\\bpayment (?:of $_money )?(?:has been |was |is )?received\\b(?!\\s+(?:by|at)\\b)',
);

/// A shop confirming your payment: "We have received your payment of ₹649".
final _fromYou = _re('\\breceived your payment\\b|\\bpayment (?:of $_money )?(?:has been |was |is )?received (?:by|at)\\b');

bool _isNoise(String t) {
  // "Never share your OTP" is a footer, not an OTP.
  final body = t.replaceAll(_re(r"\b(?:never|do not|don'?t)\s+(?:share|disclose)[^.]*"), ' ');
  if (_notDone.hasMatch(body)) return true;
  if (!_maybeNoise.hasMatch(body)) return false;
  if (_doneDebit.hasMatch(body)) return _re(r'\botp (?:is|for)\b|\bis (?:your |the )?otp\b').hasMatch(body);
  // Money in needs your account number next to it: loan adverts have none.
  return !(_credit.hasMatch(body) && _account.hasMatch(body));
}

Direction? _direction(String t) {
  if (_fromYou.hasMatch(t)) return Direction.debit;
  final debitAt = _debit.firstMatch(t)?.start;
  final creditAt = _credit.firstMatch(t)?.start;
  if (_toYou.hasMatch(t) && !_re(r'\bdebited\b').hasMatch(t)) return Direction.credit;
  if (debitAt == null && creditAt == null) return null;
  // Earliest verb wins: "debited from your a/c … credited to VPA x" is a debit.
  return creditAt == null || (debitAt != null && debitAt < creditAt) ? Direction.debit : Direction.credit;
}

final _account = _re(
  r'(?:a/?c|acct|account|card)(?:\s*(?:no\.?|number|ending(?: with)?))?\s*[:.]?\s*(?:[x*•.]+\s*)?(\d{3,6})\b',
);
final _vpa = _re(r'\b([a-z0-9][a-z0-9._-]{1,48}@[a-z][a-z0-9]{1,20})\b');
final _ref = _re(
  r'\b(?:upi\s*ref(?:\s*no)?|ref(?:erence)?\s*(?:no|number|#)?|utr|rrn|txn\s*id|imps\s*ref)[\s.:#-]*([a-z0-9]{6,})',
);

final _p2m = _re(r'\bupi[/-]p2m\b');
final _p2a = _re(r'\bupi[/-]p2[ap]\b');

/// Bank "UPI/P2A/123456/RAHUL SHARMA/..." strings.
final _upiString = _re(r'\bupi[/-]p2[amp][/-]\d+[/-]([a-z][a-z .]*[a-z])');

final _selfWords = _re(r'\b(self[ -]?transfer|to self|own account|between your accounts|to your own)\b');

// Also a date: "To NETFLIX 05/12/26".
const _stop =
    r'(?=\s+\d{1,2}[/-](?:\d{1,2}|[a-z]{3})[/-]\d{2,4}|\s+(?:on|via|using|from|ref|refno|upi|for|with|avl|bal|was|is|has|successful|thru|through|at|dated|txn|info|-)\b|[.,;!\n(]|$)';

final _counterpartyDebit = [
  _re('\\b(?:trf|transfer(?:red)?)\\s+to\\s+([A-Za-z][^.,;!\\n(]*?)$_stop'),
  _re('\\bat\\s+([A-Za-z][^.,;!\\n(]*?)$_stop'),
  _re('\\b(?:paid|sent|payment)\\b[^\\n]*?\\bto\\s+([A-Za-z][^.,;!\\n(]*?)$_stop'),
  _re('\\bto\\s+([A-Za-z][^.,;!\\n(]*?)$_stop'),
  _re(r';\s*([A-Z][A-Z .]{2,40}?)\s+credited\b'),
];

final _counterpartyCredit = [
  _re('(?:^|\\n)\\s*([A-Za-z][^.,;!:\\n(₹]*?)\\s+(?:has )?(?:paid|sent|transferred) (?:$_money )?(?:to )?you\\b'),
  _re('\\b(?:from|by)\\s+([A-Za-z][^.,;!\\n(]*?)$_stop'),
];

final _notAName = _re(
  r'^(?:your|you|a/?c|ac|acct|account|card|vpa|upi|the|self|bank|beneficiary|mobile|net ?banking|imps|neft|rtgs|rs|inr|amount|amt)\b',
);

/// Chat, social and email apps. Whatever they notify about is someone's
/// message, never a payment ("reach us: Chat ... ₹625"). Google Messages is
/// deliberately absent: it's the SMS app, so bank SMS arrive through it.
const messagingPackages = {
  'com.whatsapp',
  'com.whatsapp.w4b',
  'org.telegram.messenger',
  'org.telegram.messenger.web',
  'org.thunderdog.challegram',
  'org.thoughtcrime.securesms',
  'com.facebook.orca',
  'com.facebook.mlite',
  'com.instagram.android',
  'com.snapchat.android',
  'com.discord',
  'com.Slack',
  'com.microsoft.teams',
  'com.google.android.gm',
  'com.microsoft.office.outlook',
  'com.linkedin.android',
  'com.twitter.android',
  'com.facebook.katana',
  'com.viber.voip',
  'jp.naver.line.android',
};

/// A whole line of a real WhatsApp Pay notification ("You paid ₹250 to Ravi").
final _whatsappPayLine = _re(
  r'^(?:you paid (?:₹|rs\.?)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})? to [^\n]+'
  r'|[^\n]+ (?:sent|paid) you (?:₹|rs\.?)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?'
  r'|payment of (?:₹|rs\.?)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})? (?:successful|completed))\s*[.!]?$',
);

/// Whether a notification from [packageName] may be read as a payment.
/// Chat/email apps never count, except real WhatsApp Pay lines; every other
/// app (UPI, banks, the SMS app) is judged by [parseMessage] alone.
bool notificationMayBePayment(String? packageName, String body) {
  if (packageName == null || !messagingPackages.contains(packageName)) return true;
  if (!packageName.startsWith('com.whatsapp')) return false;
  return body.split('\n').any((l) => _whatsappPayLine.hasMatch(l.trim()));
}

/// Parses a bank SMS / payment notification. Null when it isn't a completed
/// debit or credit.
Parsed? parseMessage(String text) {
  // Names end at a line break ("Paid ₹60 to Chai Point / Tap to view");
  // everything else reads the message as one line.
  final lines = text.trim().split('\n').map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim()).join('\n');
  final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (_isNoise(t)) return null;
  final direction = _direction(t);
  if (direction == null) return null;
  if (direction == Direction.credit && _storeCredit.hasMatch(t)) return null;

  final amountText = _amount.firstMatch(t)?.group(1) ?? _bareAmount.firstMatch(t)?.group(1);
  final amount = amountText == null ? null : parseMinor(amountText);
  if (amount == null) return null;

  final accounts = _account.allMatches(t).map((m) => _last4(m.group(1)!)).toSet().toList();
  final vpa = _vpa.firstMatch(t)?.group(1)?.toLowerCase();

  CounterpartyKind? hint;
  if (_p2m.hasMatch(t)) hint = CounterpartyKind.merchant;
  if (_p2a.hasMatch(t)) hint = CounterpartyKind.person;

  return Parsed(
    direction: direction,
    amountMinor: amount,
    counterparty: _counterparty(lines, direction, vpa),
    vpa: vpa,
    account: accounts.firstOrNull,
    otherAccount: accounts.length > 1 ? accounts[1] : null,
    ref: _ref.firstMatch(t)?.group(1),
    kindHint: hint,
    atm: _re(r'\batm\b|cash withdrawal').hasMatch(t),
    refund: isRefundText(t),
    selfHint: _selfWords.hasMatch(t),
  );
}

/// Money coming back from an earlier payment.
bool isRefundText(String text) => _re(r'\b(refund(?:ed)?|reversed|reversal)\b').hasMatch(text);

String _last4(String digits) => digits.length > 4 ? digits.substring(digits.length - 4) : digits;

String? _counterparty(String t, Direction direction, String? vpa) {
  final upi = _upiString.firstMatch(t)?.group(1);
  if (upi != null && _usable(upi)) return tidyName(upi);

  final patterns = direction == Direction.debit ? _counterpartyDebit : _counterpartyCredit;
  for (final p in patterns) {
    // Try every hit: "by NEFT from ACME TECH" skips "NEFT", takes "ACME TECH".
    for (final m in p.allMatches(t)) {
      final raw = m.group(1)!.trim();
      if (!_usable(raw)) continue;
      if (raw.contains('@')) return nameFromVpa(raw);
      return tidyName(raw);
    }
  }
  return vpa == null ? null : nameFromVpa(vpa);
}

/// Whether [name] passes today's payee-name rules (used when re-parsing).
bool isUsableName(String name) => _usable(name);

bool _usable(String raw) =>
    raw.trim().length >= 2 && !_notAName.hasMatch(raw.trim()) && RegExp(r'[A-Za-z]{2}').hasMatch(raw);

/// "swiggy@icici" → "Swiggy", "rahul.sharma@okaxis" → "Rahul Sharma",
/// "9876543210@ybl" → "9876543210".
String nameFromVpa(String vpa) {
  final full = vpa.split('@').first;
  for (final entry in _qrMerchants.entries) {
    if (entry.key.hasMatch(full)) return entry.value;
  }
  final words = full
      .replaceAll(RegExp(r'\d{6,}$'), '')
      .split(RegExp(r'[._-]+'))
      // "blinkit.payu" → "blinkit": drop payment-gateway tags.
      .where((w) => w.isNotEmpty && !_gatewayTags.contains(w))
      .toList();
  if (words.isEmpty) return full;
  return tidyName(words.join(' '));
}

final _qrMerchants = {
  RegExp(r'^paytmqr'): 'Paytm QR merchant',
  RegExp(r'^bharatpe'): 'BharatPe merchant',
  RegExp(r'^gpay-\d'): 'Google Pay merchant',
  RegExp(r'^q\d{6,}$'): 'QR merchant',
};

const _gatewayTags = {
  'payu',
  'rzp',
  'razorpay',
  'cf',
  'cashfree',
  'billdesk',
  'upi',
  'mer',
  'pg',
  'payments',
  'pay',
  'online',
  'ccavenue',
  'juspay',
  'easebuzz',
};

/// "AMAZON PAY INDIA" → "Amazon Pay India"; mixed case kept; trimmed to 40.
String tidyName(String raw) {
  var name = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (name.length > 40) name = name.substring(0, 40).trim();
  final shouty = name == name.toUpperCase() || name == name.toLowerCase();
  if (!shouty) return name;
  return name
      .split(' ')
      .map((w) {
        if (w.length <= 1 || _acronyms.contains(w.toUpperCase())) return w.toUpperCase();
        return w[0].toUpperCase() + w.substring(1).toLowerCase();
      })
      .join(' ');
}

const _acronyms = {
  'ATM',
  'SBI',
  'HDFC',
  'ICICI',
  'PNB',
  'BOB',
  'IDFC',
  'IDBI',
  'UPI',
  'NEFT',
  'IMPS',
  'RTGS',
  'KFC',
  'LIC',
  'IRCTC',
  'BSNL',
  'DTH',
  'HPCL',
  'BPCL',
  'IOCL',
  'PVR',
  'OYO',
  'ACT',
  'EMI',
  'GST',
  'NSE',
  'BSE',
  'SIP',
  'BMTC',
  'BEST',
  'DMRC',
  'IGL',
  'MGL',
  'BBMP',
};
