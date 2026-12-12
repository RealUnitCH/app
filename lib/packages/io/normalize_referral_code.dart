import 'dart:convert';

import 'package:realunit_wallet/packages/io/referral_link_rule.dart';

/// Format characters messengers inject around copied URLs (ZWSP, LRM/RLM,
/// bidi embeddings/isolates, BOM, soft hyphen).
final invisibleReferralChars = RegExp(
  r'[\u00AD\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]',
);

String stripInvisibleReferralChars(String value) => value.replaceAll(invisibleReferralChars, '');

/// Yahoo search redirects put the landing URL in a path `RU=` segment.
String? _codeFromYahooRu(String value) {
  final match = RegExp(
    r'RU=(https?(?::|%3A)(?:/|%2F){2}[^&\s]+)',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null) return null;
  var inner = match[1]!;
  inner = inner.replaceFirst(RegExp(r'/RK=.*'), '');
  try {
    inner = Uri.decodeComponent(inner);
  } catch (_) {}
  inner = _repairSplitUrlSchemes(inner);
  if (inner.toLowerCase().contains('realunit.app')) {
    return _codeFromPastedReferralUrl(inner);
  }
  return null;
}

/// Dart `Uri.pathSegments` splits `https://` so Yahoo `RU=` wrappers become
/// `RU=https:/realunit.app/…`. Put the second slash back before URL detect.
String _repairSplitUrlSchemes(String value) =>
    value.replaceAllMapped(RegExp(r'(https?:)/(?!/)'), (m) => '${m[1]}//');

/// Longest code (R1 of `docs/referral-link-rule.md`). Longer text is
/// rejected, never cut.
const int kReferralCodeMaxLength = 32;

/// Longest text pasted or typed into the referral field that is searched for
/// a code ([normalizeReferralCode], [referralCodeFromInput],
/// [referralPasteFieldText]; the field takes no longer text). Longer input
/// carries no code: these parsers return null before they look at it. Links
/// and the install referrer are not limited by this value: R0 of
/// `docs/referral-link-rule.md` limits a link, and R8 sets no limit for the
/// install referrer.
const int kReferralInputMaxLength = kReferralLinkMaxLength;

bool _isOverlongReferralInput(String value) => value.length > kReferralInputMaxLength;

/// Most parser steps one outside value may take. Nested links unwrap through
/// mutually recursive parsers; the budget bounds the total work of one value
/// however deep the nesting goes. Real links need well under 20 steps.
const int kReferralParseStepBudget = 128;

int? _referralParseStepsLeft;
int _referralParseStepsTaken = 0;

/// Parser steps taken by the most recent outermost call (for tests and
/// diagnostics).
int get referralParseStepsTaken => _referralParseStepsTaken;

/// Runs one parser step of the current outside value. The outermost call
/// starts a fresh budget of [kReferralParseStepBudget] steps; once it is
/// spent, every further step returns null.
T? withReferralParseBudget<T>(T? Function() step) {
  final outermost = _referralParseStepsLeft == null;
  if (outermost) {
    _referralParseStepsLeft = kReferralParseStepBudget;
    _referralParseStepsTaken = 0;
  }
  try {
    if (_referralParseStepsLeft! <= 0) return null;
    _referralParseStepsLeft = _referralParseStepsLeft! - 1;
    _referralParseStepsTaken++;
    return step();
  } finally {
    if (outermost) _referralParseStepsLeft = null;
  }
}

/// [value] without the characters of [chars] at its end.
String _stripTrailingChars(String value, String chars) {
  var end = value.length;
  while (end > 0 && chars.contains(value[end - 1])) {
    end--;
  }
  return end == value.length ? value : value.substring(0, end);
}

/// Proofpoint URL Defense v2 ends the URL with `__;` plus a list of the
/// replaced characters. Cuts [url] at the first run of two or more
/// underscores that is followed by `;`.
String _stripUrlDefenseSuffix(String url) {
  final marker = url.indexOf('__;');
  if (marker < 0) return url;
  var start = marker;
  while (start > 0 && url[start - 1] == '_') {
    start--;
  }
  return url.substring(0, start);
}

const _trailingCodePunctuation = '.?#&,;!/';

const _trailingUrlPunctuation = '.!?,;:)]}*_~`|\u0022\u0027\u201C\u201D\u2018\u2019\u00AB\u00BB';

String _unwrapNestedReferralCode(String value) {
  final nested = RegExp(
    r'(?:^|/)(?:invite|promo)/([^/?#]+)',
    caseSensitive: false,
  ).firstMatch(value);
  return nested != null ? nested.group(1)! : value;
}

String _decodeReferralComponentIdempotent(String value) {
  var current = value;
  for (var i = 0; i < 3; i++) {
    try {
      final next = Uri.decodeComponent(current);
      if (next == current) return current;
      current = next;
    } catch (_) {
      return current;
    }
  }
  return current;
}

/// Cleans up typed text: trims, percent-decodes, strips zero-width and
/// whitespace characters and drops trailing slash or sentence punctuation.
/// Returns the code folded to upper case when the result is a code of the
/// shared rule (R1), otherwise null; text longer than
/// [kReferralCodeMaxLength] is rejected, never cut.
String? normalizeReferralCode(String? raw) =>
    withReferralParseBudget(() => _normalizeReferralCodeStep(raw));

String? _normalizeReferralCodeStep(String? raw) {
  if (raw == null || _isOverlongReferralInput(raw)) return null;
  var value = raw.trim();
  if (value.isEmpty) return null;
  value = _unescapeFullwidthUrlChars(value);
  value = stripInvisibleReferralChars(value).replaceAll(RegExp(r'\s+'), '');
  if (value.isEmpty) return null;
  // Same order as the API sanitizeReferralCode: unwrap invite|promo/{code}
  // before percent-decode so `invite/AB%2F12` stays AB/12, then unwrap
  // again after decode so `%2Finvite%2FAB12CD` still yields AB12CD.
  value = _unwrapNestedReferralCode(value);
  value = _decodeReferralComponentIdempotent(value);
  value = _unescapeFullwidthUrlChars(value);
  value = stripInvisibleReferralChars(value).replaceAll(RegExp(r'\s+'), '');
  value = _unwrapNestedReferralCode(value);
  if (value.isEmpty) return null;
  // Drop trailing sentence punctuation (`AB12CD.`, `AB12CD!`, `AB12CD/`). The
  // result must be a code of the shared rule: text longer than
  // [kReferralCodeMaxLength] is rejected, never cut.
  return referralCodeOrNull(_stripTrailingChars(value, _trailingCodePunctuation));
}

const _referralLinkHosts = {
  'realunit.app',
  'www.realunit.app',
  'dev.realunit.app',
};

/// Resolves an invite/promo code from typed or pasted field input.
///
/// When the trimmed text is a RealUnit link (or an app carrier around one),
/// the shared rule decides ([readReferralLink], `docs/referral-link-rule.md`).
/// Otherwise the pasted text is cleaned up first (quotes, HTML entities,
/// fullwidth characters, line breaks, messenger and mail wrappers); a
/// RealUnit link found in it is again read with the shared rule, and any
/// other text must be a code of the rule after the cleanup.
///
/// A recognized URL with no code returns null so the whole URL is never
/// sent as a lookup token.
String? referralCodeFromInput(String? raw) {
  if (raw == null || _isOverlongReferralInput(raw)) return null;
  final trimmed = raw.trim();
  if (isRealUnitLink(trimmed)) return readReferralLink(trimmed).code;
  final code = withReferralParseBudget(() => _referralCodeFromInputStep(raw));
  return code == null ? null : referralCodeOrNull(code);
}

String? _referralCodeFromInputStep(String raw) {
  final value = stripInvisibleReferralChars(_stripPastedWrappers(raw));
  if (value.isEmpty) return null;
  if (isRealUnitLink(value)) return readReferralLink(value).code;
  final yahoo = _codeFromYahooRu(value);
  if (yahoo != null) return yahoo;
  if (_isPastedReferralUrl(value)) {
    return _codeFromPastedReferralUrl(value);
  }
  final embedded = _embeddedReferralUrl(value);
  if (embedded != null) {
    return _codeFromPastedReferralUrl(embedded);
  }
  return normalizeReferralCode(value);
}

/// Text to put in the registration field after a paste.
///
/// Returns the extracted code, or the stripped paste for a bare token.
/// Returns null when the clipboard is empty, format-only, or a RealUnit
/// invite/promo URL that does not contain a code — the URL must not be
/// looked up as a token.
String? referralPasteFieldText(String? raw) =>
    withReferralParseBudget(() => _referralPasteFieldTextStep(raw));

String? _referralPasteFieldTextStep(String? raw) {
  if (raw == null || _isOverlongReferralInput(raw)) return null;
  final extracted = referralCodeFromInput(raw);
  if (extracted != null) return extracted;
  final stripped = stripInvisibleReferralChars(_stripPastedWrappers(raw)).trim();
  if (stripped.isEmpty) return null;
  if (_embeddedReferralUrl(stripped) != null) return null;
  if (_isPastedReferralUrl(stripped) && _codeFromPastedReferralUrl(stripped) == null) {
    final lower = stripped.toLowerCase();
    if (lower.contains('realunit.app/') ||
        lower.startsWith('realunit-wallet:') ||
        lower.startsWith('intent://') ||
        lower.startsWith('android-app://swiss.realunit.app/') ||
        lower.startsWith('ios-app://') ||
        lower.startsWith('/invite') ||
        lower.startsWith('/promo') ||
        lower.startsWith('invite?') ||
        lower.startsWith('promo?') ||
        lower.startsWith('invite#') ||
        lower.startsWith('promo#') ||
        lower.startsWith('invite/') ||
        lower.startsWith('promo/')) {
      return null;
    }
  }
  return stripped;
}

final _embeddedHttpsReferralUrl = RegExp(
  r'https?://(?:www\.|dev\.)?realunit\.app(?=[/?#]|$)(?:/(?:invite|promo)(?:/[^\s<>#?]*)?)?(?:[?#][^\s<>]*)?',
  caseSensitive: false,
);

final _embeddedWalletReferralUrl = RegExp(
  r'realunit-wallet:(?://)?(?:invite|promo)(?:/[^\s<>#?]*)?(?:[?#][^\s<>]*)?',
  caseSensitive: false,
);

final _embeddedIntentReferralUrl = RegExp(
  r'intent://(?:(?:www\.|dev\.)?realunit\.app/)?(?:invite|promo)(?:/[^\s<>#?]*)?(?:[?#][^\s<>]*)?',
  caseSensitive: false,
);

final _embeddedAndroidAppReferralUrl = RegExp(
  r'android-app://swiss\.realunit\.app/https/(?:www\.|dev\.)?realunit\.app/(?:invite|promo)(?:/[^\s<>#?]*)?(?:[?#][^\s<>]*)?',
  caseSensitive: false,
);

final _embeddedIosAppReferralUrl = RegExp(
  r'ios-app://\d+/(?:realunit-wallet/)?(?:invite|promo)(?:/[^\s<>#?]*)?(?:[?#][^\s<>]*)?',
  caseSensitive: false,
);

String? _embeddedReferralUrl(String value) {
  final match =
      _embeddedHttpsReferralUrl.firstMatch(value) ??
      _embeddedWalletReferralUrl.firstMatch(value) ??
      _embeddedIntentReferralUrl.firstMatch(value) ??
      _embeddedAndroidAppReferralUrl.firstMatch(value) ??
      _embeddedIosAppReferralUrl.firstMatch(value);
  if (match == null) return null;
  return _stripTrailingChars(
    _stripUrlDefenseSuffix(match.group(0)!),
    _trailingUrlPunctuation,
  );
}

const _pastedQuoteOpeners = '"\'(<*_~`|\u201C\u2018\u00AB\u201E';
const _pastedQuoteClosers = '"\'>)*_~`|\u201D\u2019\u00BB\u201C';

const _htmlWhitespaceEntities = {9: '\t', 10: '\n', 13: '\r', 160: ' '};

String _unescapeHtmlNumericEntity(Match match) {
  final isHex = match[1]!.isNotEmpty;
  final code = int.tryParse(match[2]!, radix: isHex ? 16 : 10);
  if (code == null) {
    return match[0]!;
  }
  final space = _htmlWhitespaceEntities[code];
  if (space != null) {
    return space;
  }
  if (code < 32 || code > 126) {
    return match[0]!;
  }
  return String.fromCharCode(code);
}

String _unescapeHtmlEntities(String value) {
  return value
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#34;', '"')
      .replaceAll('&#x22;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&')
      .replaceAll('&colon;', ':')
      .replaceAll('&sol;', '/')
      .replaceAll('&equals;', '=')
      .replaceAll('&quest;', '?')
      .replaceAll('&num;', '#')
      .replaceAll('&period;', '.')
      .replaceAll('&dot;', '.')
      .replaceAll('&commat;', '@')
      .replaceAllMapped(
        RegExp(r'&#(x?)([0-9A-Fa-f]+);', caseSensitive: false),
        _unescapeHtmlNumericEntity,
      );
}

/// JSON logs and DevTools copy `https:\/\/…` and `\u003a\u002f\u002f`.
/// Only printable ASCII `\u00XX` so `\u0041` in a code is decoded and
/// high-byte escapes are left alone.
String _unescapeJsonUrlEscapes(String value) {
  if (!value.contains('\\')) return value;
  final unicode = value.replaceAllMapped(RegExp(r'\\u([0-9A-Fa-f]{4})'), (
    match,
  ) {
    final code = int.parse(match[1]!, radix: 16);
    if (code == 9) return '\t';
    if (code == 10) return '\n';
    if (code == 13) return '\r';
    if (code == 160) return ' ';
    if (code < 32 || code > 126) return match[0]!;
    return String.fromCharCode(code);
  });
  return unicode.replaceAll(r'\/', '/');
}

/// Mobile keyboards paste fullwidth `：` / `／` (U+FF01–U+FF5E) and
/// ideographic space. Word/Pages copy uses fraction slash U+2044,
/// division slash U+2215, and ratio colon U+2236. Fold them onto ASCII
/// so `https：／／…` and `https:⁄⁄…` are URLs. CJK keyboards use
/// ideographic full stop `。` (U+3002) as the domain dot. Word/PDF
/// typesetting spaces (nbsp, thin space, narrow nbsp) become ASCII
/// space so `/ invite` still joins. Word/PDF hyphen lookalikes
/// (U+2010, non-breaking hyphen, en/em dash, minus) become `-` so
/// `in‐\\nvite` still joins.
String _unescapeFullwidthUrlChars(String value) {
  return value
      .replaceAllMapped(RegExp(r'[\u3000\uFF01-\uFF5E]'), (match) {
        final code = match[0]!.codeUnitAt(0);
        if (code == 0x3000) return ' ';
        return String.fromCharCode(code - 0xFEE0);
      })
      .replaceAll('\u2044', '/')
      .replaceAll('\u2215', '/')
      .replaceAll('\u2236', ':')
      .replaceAll('\u3002', '.')
      .replaceAll('\uFF61', '.')
      .replaceAll('\u2024', '.')
      .replaceAll(RegExp(r'[\u00A0\u1680\u2000-\u200A\u202F\u205F]'), ' ')
      .replaceAll(RegExp(r'[\u2010-\u2014\u2212\uFE58\uFE63]'), '-');
}

/// Email encoded-words (`=?UTF-8?Q?…?=` / `=?UTF-8?B?…?=`) from a
/// forwarded subject. Adjacent words with only whitespace between them
/// are concatenated (RFC 2047).
String _unescapeRfc2047(String value) {
  if (!value.contains('=?')) return value;
  final glued = value.replaceAll(
    RegExp(r'\?=[ \t\r\n\u0085\u2028\u2029]+=\?'),
    '?==?',
  );
  return glued.replaceAllMapped(
    RegExp(r'=\?[^?]+\?([QqBb])\?([^?]*)\?='),
    (match) {
      final encoding = match[1]!.toUpperCase();
      final data = match[2]!;
      try {
        if (encoding == 'B') {
          var padded = data.replaceAll(RegExp(r'\s+'), '');
          final pad = padded.length % 4;
          if (pad != 0) {
            padded = padded.padRight(padded.length + (4 - pad), '=');
          }
          return utf8.decode(base64.decode(padded), allowMalformed: true);
        }
        final bytes = <int>[];
        for (var i = 0; i < data.length; i++) {
          final ch = data[i];
          if (ch == '_') {
            bytes.add(0x20);
            continue;
          }
          if (ch == '=' && i + 2 < data.length) {
            final hex = data.substring(i + 1, i + 3);
            if (RegExp(r'^[0-9A-Fa-f]{2}$').hasMatch(hex)) {
              bytes.add(int.parse(hex, radix: 16));
              i += 2;
              continue;
            }
          }
          bytes.add(ch.codeUnitAt(0));
        }
        return utf8.decode(bytes, allowMalformed: true);
      } catch (_) {
        return match[0]!;
      }
    },
  );
}

/// Quoted-printable encodes `://` as `=3A=2F=2F` and `/` as `=2F`.
/// Only URL bytes are decoded so `?code=AB12CD` is not eaten as hex.
String _unescapeQuotedPrintableUrl(String value) {
  if (!RegExp(r'=[0-9A-Fa-f]{2}').hasMatch(value)) return value;
  const urlBytes = {
    0x20,
    0x22,
    0x23,
    0x25,
    0x26,
    0x27,
    0x2B,
    0x2C,
    0x2E,
    0x2F,
    0x3A,
    0x3B,
    0x3D,
    0x3F,
    0x40,
  };
  return value.replaceAllMapped(RegExp(r'=([0-9A-Fa-f]{2})'), (match) {
    final code = int.parse(match[1]!, radix: 16);
    if (!urlBytes.contains(code)) return match[0]!;
    return String.fromCharCode(code);
  });
}

String _joinBrokenReferralUrl(String value) {
  return value
      .replaceAllMapped(
        RegExp(
          r'(https?://|(?:www\.|dev\.)?realunit\.app|/|[=?&])[ \t\u00A0]+',
          caseSensitive: false,
        ),
        (match) => match[1]!,
      )
      .replaceAllMapped(RegExp(r'[ \t\u00A0]+(/)'), (match) => match[1]!);
}

String _stripPastedWrappers(String raw) {
  var value = _unescapeQuotedPrintableUrl(
    _unescapeRfc2047(
      _joinBrokenReferralUrl(
        _unescapeFullwidthUrlChars(
              _unescapeJsonUrlEscapes(_unescapeHtmlEntities(raw)),
            )
            .replaceAll(RegExp(r'^[ \t]*>+[ \t]?', multiLine: true), '')
            .replaceAll(RegExp(r'\\[ \t]*[\r\n\u0085\u2028\u2029]+'), '')
            .replaceAll(RegExp(r'-[\r\n\u0085\u2028\u2029]+'), '')
            .replaceAll(RegExp(r'=[ \t]*[\r\n\u0085\u2028\u2029]+'), '')
            .replaceAll(RegExp(r'[\r\n\u0085\u2028\u2029]+'), ''),
      ),
    ),
  ).trim();
  if (_isPastedReferralUrl(value) && RegExp(r'[ \t\u00A0]').hasMatch(value)) {
    value = value.split(RegExp(r'[ \t\u00A0]')).first;
  }
  for (var i = 0; i < 8 && value.length >= 2; i++) {
    final start = value[0];
    final end = value[value.length - 1];
    if (!_pastedQuoteOpeners.contains(start) || !_pastedQuoteClosers.contains(end)) {
      break;
    }
    value = value.substring(1, value.length - 1).trim();
  }
  return value;
}

bool _isPastedReferralUrl(String value) {
  final lower = value.toLowerCase();
  if (lower.startsWith('realunit-wallet:')) return true;
  if (lower.startsWith('intent://')) return true;
  if (lower.startsWith('android-app://')) return true;
  if (lower.startsWith('ios-app://')) return true;
  if (lower.startsWith('http://') || lower.startsWith('https://')) return true;
  if (lower.startsWith('whatsapp:') ||
      lower.startsWith('tg:') ||
      lower.startsWith('sms:') ||
      lower.startsWith('smsto:') ||
      lower.startsWith('mailto:') ||
      lower.startsWith('fb-messenger:') ||
      lower.startsWith('threema:') ||
      lower.startsWith('sgnl:') ||
      lower.startsWith('signal:') ||
      lower.startsWith('viber:') ||
      lower.startsWith('line://')) {
    return true;
  }
  if (lower.startsWith('/invite') || lower.startsWith('/promo')) return true;
  if (lower.startsWith('invite/') || lower.startsWith('promo/')) return true;
  if (lower.startsWith('invite?') || lower.startsWith('promo?')) return true;
  if (lower.startsWith('invite#') || lower.startsWith('promo#')) return true;
  for (final host in _referralLinkHosts) {
    if (lower == host ||
        lower.startsWith('$host/') ||
        lower.startsWith('$host?') ||
        lower.startsWith('$host#')) {
      return true;
    }
  }
  return false;
}

String? _codeFromPastedReferralUrl(String value) =>
    withReferralParseBudget(() => _codeFromPastedReferralUrlStep(value));

String? _codeFromPastedReferralUrlStep(String value) {
  value = _repairSplitUrlSchemes(value);
  // A RealUnit link (or an app carrier around one) is read with the shared
  // rule, also without its scheme (`realunit.app/invite/…`) or as a relative
  // path (`/invite/…`, `invite/…`).
  if (isRealUnitLink(value)) return readReferralLink(value).code;
  final lower = value.toLowerCase();
  for (final host in _referralLinkHosts) {
    if (lower == host ||
        lower.startsWith('$host/') ||
        lower.startsWith('$host?') ||
        lower.startsWith('$host#')) {
      return readReferralLink('https://$value').code;
    }
  }
  if (RegExp(r'^/?(?:invite|promo)(?:[/?#]|$)').hasMatch(lower)) {
    final path = value.startsWith('/') ? value.substring(1) : value;
    return readReferralLink('https://realunit.app/$path').code;
  }
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  return _codeFromWrapperUri(uri);
}

/// Chrome Android `intent://send?text=…#Intent;scheme=whatsapp;end` (and
/// Telegram/SMS) put the landing URL in a query param or an `#Intent;`
/// string extra (`S.text`, `S.browser_fallback_url`). Split extras so
/// `;end` is not glued onto the code.
Iterable<String> _intentFragmentValues(String fragment) sync* {
  final trimmed = fragment.trim();
  final lower = trimmed.toLowerCase();
  if (lower == 'intent' || lower.startsWith('intent;')) {
    for (final extra in trimmed.split(';')) {
      if (extra.isEmpty) continue;
      final extraLower = extra.toLowerCase();
      if (extraLower == 'intent' || extraLower == 'end') continue;
      final eq = extra.indexOf('=');
      if (eq <= 0) {
        yield extra;
        continue;
      }
      yield extra.substring(eq + 1);
      yield extra.substring(0, eq);
    }
    return;
  }
  yield fragment;
}

/// Messenger / ads wrappers (Facebook `l.php?u=`, Google `url?q=`,
/// `href.li/?https://…`, Yahoo `RU=https://…` in the path, Google AMP
/// `/amp/s/realunit.app/invite/…`) nest the landing URL in a query
/// value, the raw query, or a path segment. Chrome `intent://` share
/// sheets nest it in `text` / `S.text` / `S.browser_fallback_url`.
/// Only follow a RealUnit invite/promo URL so a bare campaign token in
/// another param is not taken as the code.
String? _codeFromWrapperUri(Uri uri) => withReferralParseBudget(() => _codeFromWrapperUriStep(uri));

String? _codeFromWrapperUriStep(Uri uri) {
  final values = <String>[
    ...uri.queryParameters.values,
    ...uri.queryParameters.keys,
    if (uri.query.isNotEmpty) uri.query,
    if (uri.fragment.isNotEmpty) ..._intentFragmentValues(uri.fragment),
    if (uri.path.isNotEmpty) uri.path,
    ...uri.pathSegments,
  ];
  for (final value in values) {
    if (value.isEmpty) continue;
    final fromValue = _codeFromWrapperValue(value);
    if (fromValue != null) return fromValue;
    if (!value.contains('%')) continue;
    try {
      final decoded = Uri.decodeComponent(value);
      if (decoded.isEmpty || decoded == value) continue;
      final fromDecoded = _codeFromWrapperValue(decoded);
      if (fromDecoded != null) return fromDecoded;
    } catch (_) {}
  }
  return _codeFromReferralHostInPath(uri.pathSegments);
}

/// AMP / CDN paths (`/amp/s/realunit.app/invite/{code}`) have the host as a
/// path segment without `https://`.
String? _codeFromReferralHostInPath(Iterable<String> segments) {
  final segs = segments.where((s) => s.isNotEmpty).toList();
  for (var i = 0; i < segs.length; i++) {
    if (!_referralLinkHosts.contains(segs[i].toLowerCase())) continue;
    final rest = segs.sublist(i).join('/');
    return referralCodeFromInput('https://$rest') ?? _codeFromPastedReferralUrl(rest);
  }
  return null;
}

/// Proofpoint URL Defense v2 encodes `://` as `-3A` and `/` as `_`.
String? _urlDefenseDecode(String value) {
  final lower = value.toLowerCase();
  if (lower.contains('realunit.app/') || lower.contains('realunit.app?')) {
    return null;
  }
  if (!lower.contains('realunit.app')) return null;
  if (!value.contains('-') && !value.contains('_')) return null;
  final decoded = value
      .replaceAllMapped(RegExp(r'-([0-9A-Fa-f]{2})'), (match) {
        final code = int.parse(match[1]!, radix: 16);
        if (code < 32 || code > 126) return match[0]!;
        return String.fromCharCode(code);
      })
      .replaceAll('_', '/');
  if (decoded == value) return null;
  if (!decoded.toLowerCase().contains('realunit.app')) return null;
  return decoded;
}

String? _codeFromWrapperValue(String value) =>
    withReferralParseBudget(() => _codeFromWrapperValueStep(value));

String? _codeFromWrapperValueStep(String value) {
  value = _repairSplitUrlSchemes(value);
  value = _unescapeQuotedPrintableUrl(
    _unescapeRfc2047(
      _unescapeFullwidthUrlChars(
        _unescapeJsonUrlEscapes(_unescapeHtmlEntities(value)),
      ),
    ),
  );
  final defense = _urlDefenseDecode(value);
  if (defense != null) {
    final fromDefense = _codeFromPastedReferralUrl(defense) ?? referralCodeFromInput(defense);
    if (fromDefense != null) return fromDefense;
  }
  final embedded = _embeddedReferralUrl(value);
  if (embedded != null) {
    final code = _codeFromPastedReferralUrl(embedded);
    if (code != null) return code;
  }
  if (!_isPastedReferralUrl(value)) return null;
  final inner = Uri.tryParse(value);
  if (inner == null) return null;
  if (!_referralLinkHosts.contains(inner.host.toLowerCase())) return null;
  return _codeFromPastedReferralUrl(value);
}
