import 'dart:convert';

/// The shared referral link rule (`docs/referral-link-rule.md`, version 1).
///
/// One rule decides which invite or promo code a link or a Play install
/// referrer carries. The website applies the same rule; both repositories run
/// the cases of `test/fixtures/referral-link-vectors.json` against their own
/// implementation. Nothing in this file throws.

/// Kind of a referral link: the first path element.
enum ReferralLinkKind { invite, promo }

/// Outcome of reading a link or an install referrer.
enum ReferralLinkStatus { code, none, rejected }

/// Result of [readReferralLink] and [readInstallReferrer].
class ReferralLinkResult {
  final ReferralLinkStatus status;

  /// The kind of the link, or null when it is not a referral link (or, for an
  /// install referrer, when no key named a kind).
  final ReferralLinkKind? kind;

  /// Set only when [status] is [ReferralLinkStatus.code].
  final String? code;

  const ReferralLinkResult._(this.status, this.kind, this.code);

  const ReferralLinkResult.none([ReferralLinkKind? kind])
    : this._(ReferralLinkStatus.none, kind, null);

  const ReferralLinkResult.rejected([ReferralLinkKind? kind])
    : this._(ReferralLinkStatus.rejected, kind, null);

  const ReferralLinkResult.code(String code, ReferralLinkKind? kind)
    : this._(ReferralLinkStatus.code, kind, code);

  @override
  String toString() => 'ReferralLinkResult($status, $kind, $code)';
}

/// R0: longest part of a link from its kind to the end of its query (without
/// the fragment); in an app carrier it is measured on the RealUnit link
/// inside. A longer link is rejected.
const int kReferralLinkMaxLength = 2048;

const _referralHosts = {'realunit.app', 'www.realunit.app', 'dev.realunit.app'};

const _appScheme = 'realunit-wallet';

const _androidPackage = 'swiss.realunit.app';

const _iosAppId = '6759720010';

const _codeKeys = {'code', 'app-argument', 'invite', 'promo'};

const _wrapperKeys = {'utm_content', 'referrer', 'u', 'q', 'url', 'link'};

final _codePattern = RegExp(r'^[A-Z0-9][A-Z0-9_-]{2,31}$');

final _schemePattern = RegExp(r'^([A-Za-z][A-Za-z0-9+.\-]*):');

/// R1: [value] folded to upper case (ASCII letters only) when it is a code,
/// otherwise null. Nothing else is folded.
String? referralCodeOrNull(String value) {
  final folded = _foldAsciiUpper(value);
  return _codePattern.hasMatch(folded) ? folded : null;
}

String _foldAsciiUpper(String value) {
  final units = value.codeUnits;
  var changed = false;
  final out = List<int>.of(units);
  for (var i = 0; i < out.length; i++) {
    final c = out[i];
    if (c >= 0x61 && c <= 0x7A) {
      out[i] = c - 0x20;
      changed = true;
    }
  }
  return changed ? String.fromCharCodes(out) : value;
}

/// Reads [input] as a link (R0–R7, including the app carriers `intent:`,
/// `android-app:` and `ios-app:`).
ReferralLinkResult readReferralLink(String input) {
  try {
    final inner = _unwrapCarrier(_browserClean(input));
    if (inner == null) return const ReferralLinkResult.none();
    final link = _parseRealUnitLink(inner);
    if (link == null) return const ReferralLinkResult.none();
    return _evaluateLink(link, nested: false);
  } catch (_) {
    return const ReferralLinkResult.rejected();
  }
}

/// True when [input] is a RealUnit link of R2 (https/http on a RealUnit host,
/// or `realunit-wallet:`) or one of the app carriers around such a link,
/// whatever its path.
bool isRealUnitLink(String input) {
  try {
    final inner = _unwrapCarrier(_browserClean(input));
    return inner != null && _parseRealUnitLink(inner) != null;
  } catch (_) {
    return false;
  }
}

/// R8: reads a Play install referrer. A referrer that cannot be read is
/// [ReferralLinkStatus.none].
ReferralLinkResult readInstallReferrer(String input) {
  try {
    var query = input;
    if (!query.contains('=') && query.toLowerCase().contains('%3d')) {
      final decoded = _strictPercentDecode(query);
      if (decoded == null) return const ReferralLinkResult.none();
      query = decoded;
    }
    final state = _Collector(kind: null, kindOpen: true);
    try {
      _readQuery(query, state, nested: false);
    } on _Rejected {
      return ReferralLinkResult.rejected(state.kind);
    }
    return state.result();
  } catch (_) {
    return const ReferralLinkResult.none();
  }
}

/// WHATWG preprocessing: leading and trailing C0 controls and spaces are
/// trimmed, ASCII tab and newline removed, and the fragment cut (R6).
String _browserClean(String input) {
  var start = 0;
  var end = input.length;
  while (start < end && input.codeUnitAt(start) <= 0x20) {
    start++;
  }
  while (end > start && input.codeUnitAt(end - 1) <= 0x20) {
    end--;
  }
  var value = input.substring(start, end).replaceAll(RegExp('[\t\n\r]'), '');
  final hash = value.indexOf('#');
  if (hash >= 0) value = value.substring(0, hash);
  return value;
}

String? _scheme(String value) => _schemePattern.firstMatch(value)?.group(1)!.toLowerCase();

/// Returns the RealUnit link an app carrier holds, the input itself when it
/// is no carrier, or null when a carrier does not hold a RealUnit link.
String? _unwrapCarrier(String value) {
  final scheme = _scheme(value);
  if (scheme == null) return value;
  final rest = value.substring(scheme.length + 1);
  switch (scheme) {
    case 'intent':
      if (!rest.startsWith('//')) return null;
      final body = rest.substring(2);
      final end = _authorityEnd(body);
      final authority = body.substring(0, end);
      if (_referralHosts.contains(authority.toLowerCase())) return 'https://$body';
      if (_kindOf(authority) != null) return '$_appScheme://$body';
      return null;
    case 'android-app':
      final match = RegExp(
        r'^//([^/?]*)/(https?)/(.*)$',
        caseSensitive: false,
      ).firstMatch(rest);
      if (match == null || match.group(1)!.toLowerCase() != _androidPackage) return null;
      final inner = '${match.group(2)!.toLowerCase()}://${match.group(3)!}';
      final host = _httpHost(inner);
      return host != null && _referralHosts.contains(host) ? inner : null;
    case 'ios-app':
      final match = RegExp(r'^//([^/?]*)/(.*)$').firstMatch(rest);
      if (match == null || match.group(1) != _iosAppId) return null;
      var path = match.group(2)!;
      if (path.toLowerCase().startsWith('$_appScheme/')) {
        path = path.substring(_appScheme.length + 1);
      }
      return '$_appScheme://$path';
    default:
      return value;
  }
}

int _authorityEnd(String body) {
  for (var i = 0; i < body.length; i++) {
    final c = body[i];
    if (c == '/' || c == '?') return i;
  }
  return body.length;
}

/// R2: the kind is exactly `invite` or `promo` in lower case; `Invite` or
/// `PROMO` is no referral link.
ReferralLinkKind? _kindOf(String element) => switch (element) {
  'invite' => ReferralLinkKind.invite,
  'promo' => ReferralLinkKind.promo,
  _ => null,
};

/// A RealUnit link split the way a browser splits it.
class _Link {
  /// Path elements, the kind first; dot segments resolved.
  final List<String> elements;
  final String? query;

  const _Link(this.elements, this.query);
}

/// The lower-case host of an http(s) link, or null when it has none.
String? _httpHost(String value) {
  final scheme = _scheme(value);
  if (scheme != 'http' && scheme != 'https') return null;
  final rest = value.substring(scheme!.length + 1).replaceAll('\\', '/');
  var i = 0;
  while (i < rest.length && rest[i] == '/') {
    i++;
  }
  final body = rest.substring(i);
  var authority = body.substring(0, _authorityEnd(body));
  final at = authority.lastIndexOf('@');
  if (at >= 0) authority = authority.substring(at + 1);
  final colon = authority.lastIndexOf(':');
  if (colon >= 0) {
    final port = authority.substring(colon + 1);
    final defaultPort = scheme == 'https' ? '443' : '80';
    if (port.isNotEmpty && port != defaultPort) return null;
    authority = authority.substring(0, colon);
  }
  final decoded = _strictPercentDecode(authority);
  return decoded?.toLowerCase();
}

/// Splits a RealUnit link (R2, without carriers) into kind, path and query.
/// Null when [value] is no RealUnit link.
_Link? _parseRealUnitLink(String value) {
  final scheme = _scheme(value);
  if (scheme == 'http' || scheme == 'https') {
    final host = _httpHost(value);
    if (host == null || !_referralHosts.contains(host)) return null;
    final rest = value.substring(scheme!.length + 1).replaceAll('\\', '/');
    var i = 0;
    while (i < rest.length && rest[i] == '/') {
      i++;
    }
    final body = rest.substring(i);
    final afterAuthority = body.substring(_authorityEnd(body));
    final q = afterAuthority.indexOf('?');
    final path = q >= 0 ? afterAuthority.substring(0, q) : afterAuthority;
    final query = q >= 0 ? afterAuthority.substring(q + 1) : null;
    final elements = _resolveDotSegments(path.isEmpty ? '/' : path);
    return _Link(elements, query);
  }
  if (scheme == _appScheme) {
    final rest = value.substring(scheme!.length + 1);
    final q = rest.indexOf('?');
    final beforeQuery = q >= 0 ? rest.substring(0, q) : rest;
    final query = q >= 0 ? rest.substring(q + 1) : null;
    if (beforeQuery.startsWith('//')) {
      final body = beforeQuery.substring(2);
      final slash = body.indexOf('/');
      final authority = slash >= 0 ? body.substring(0, slash) : body;
      final path = slash >= 0 ? body.substring(slash) : '';
      final elements = path.isEmpty ? <String>[] : _resolveDotSegments(path);
      return _Link([authority, ...elements], query);
    }
    return _Link(beforeQuery.split('/'), query);
  }
  return null;
}

bool _isSingleDot(String segment) {
  final lower = segment.toLowerCase();
  return lower == '.' || lower == '%2e';
}

bool _isDoubleDot(String segment) {
  final lower = segment.toLowerCase();
  return lower == '..' || lower == '.%2e' || lower == '%2e.' || lower == '%2e%2e';
}

/// WHATWG path state: `.` and `..` (also written `%2e`) are resolved.
/// [path] starts with `/`; the result is the list of path elements.
List<String> _resolveDotSegments(String path) {
  final segments = path.substring(1).split('/');
  final out = <String>[];
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    final last = i == segments.length - 1;
    if (_isDoubleDot(segment)) {
      if (out.isNotEmpty) out.removeLast();
      if (last) out.add('');
    } else if (_isSingleDot(segment)) {
      if (last) out.add('');
    } else {
      out.add(segment);
    }
  }
  return out;
}

/// Percent-decodes [value] exactly once as UTF-8. Null on a malformed escape
/// or invalid UTF-8.
String? _strictPercentDecode(String value) {
  if (!value.contains('%')) return value;
  final bytes = <int>[];
  for (var i = 0; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    if (c == 0x25) {
      if (i + 2 >= value.length) return null;
      final hi = _hex(value.codeUnitAt(i + 1));
      final lo = _hex(value.codeUnitAt(i + 2));
      if (hi < 0 || lo < 0) return null;
      bytes.add(hi * 16 + lo);
      i += 2;
    } else if (c < 0x80) {
      bytes.add(c);
    } else {
      final end = (c >= 0xD800 && c <= 0xDBFF && i + 1 < value.length) ? i + 2 : i + 1;
      bytes.addAll(utf8.encode(value.substring(i, end)));
      i = end - 1;
    }
  }
  try {
    return const Utf8Decoder().convert(bytes);
  } on FormatException {
    return null;
  }
}

int _hex(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x41 && c <= 0x46) return c - 0x37;
  if (c >= 0x61 && c <= 0x66) return c - 0x57;
  return -1;
}

/// Thrown inside the evaluation to reject the whole link (R7). Never leaves
/// this file, so it is a private signal and no typed exception of the app.
class _Rejected {
  const _Rejected();

  @override
  String toString() => 'referral link rejected';
}

/// Codes found so far and the kind they belong to.
class _Collector {
  ReferralLinkKind? kind;

  /// True for an install referrer: the first key that names a kind sets it.
  final bool kindOpen;

  final Set<String> codes = {};

  _Collector({required this.kind, required this.kindOpen});

  void requireKind(ReferralLinkKind required) {
    if (kind == required) return;
    if (kindOpen && kind == null) {
      kind = required;
      return;
    }
    throw const _Rejected();
  }

  ReferralLinkResult result() {
    if (codes.isEmpty) return ReferralLinkResult.none(kind);
    if (codes.length > 1) return ReferralLinkResult.rejected(kind);
    return ReferralLinkResult.code(codes.single, kind);
  }
}

ReferralLinkResult _evaluateLink(_Link link, {required bool nested}) {
  final kind = link.elements.isEmpty ? null : _kindOf(link.elements.first);
  if (kind == null) return const ReferralLinkResult.none();
  if (_measuredLength(link) > kReferralLinkMaxLength) return ReferralLinkResult.rejected(kind);
  final state = _Collector(kind: kind, kindOpen: false);
  try {
    _readPath(link.elements.sublist(1), state);
    final query = link.query;
    if (query != null) _readQuery(query, state, nested: nested);
  } on _Rejected {
    return ReferralLinkResult.rejected(kind);
  }
  return state.result();
}

/// R0: length of the part from the kind to the end of the query; the
/// fragment is already cut.
int _measuredLength(_Link link) {
  var length = link.elements.length - 1;
  for (final element in link.elements) {
    length += element.length;
  }
  final query = link.query;
  return query == null ? length : length + 1 + query.length;
}

/// R3: the elements after the kind.
void _readPath(List<String> rest, _Collector state) {
  final String segment;
  if (rest.isEmpty || (rest.length == 1 && rest.single.isEmpty)) {
    return;
  } else if (rest.length == 1 || (rest.length == 2 && rest[1].isEmpty)) {
    segment = rest.first;
  } else {
    throw const _Rejected();
  }
  if (segment.isEmpty) throw const _Rejected();
  final decoded = _strictPercentDecode(segment);
  if (decoded == null) throw const _Rejected();
  if (decoded.toLowerCase() == 'index.html') return;
  final code = referralCodeOrNull(decoded);
  if (code == null) throw const _Rejected();
  state.codes.add(code);
}

/// R4 (and R5 when [nested]): reads a raw query into [state].
void _readQuery(String query, _Collector state, {required bool nested}) {
  for (final part in query.split('&')) {
    final eq = part.indexOf('=');
    final rawKey = eq >= 0 ? part.substring(0, eq) : part;
    final rawValue = eq >= 0 ? part.substring(eq + 1) : '';
    final key = _strictPercentDecode(rawKey.replaceAll('+', ' '));
    if (key == null) continue;
    final isCodeKey = _codeKeys.contains(key);
    if (!isCodeKey && !_wrapperKeys.contains(key)) continue;
    final value = _strictPercentDecode(rawValue.replaceAll('+', ' '));
    if (value == null) throw const _Rejected();
    if (value.isEmpty) continue;
    if (isCodeKey) {
      if (key == 'invite') state.requireKind(ReferralLinkKind.invite);
      if (key == 'promo') state.requireKind(ReferralLinkKind.promo);
      _readCodeValue(value, state, nested: nested);
    } else {
      _readWrapperValue(value, state, nested: nested);
    }
  }
}

void _readCodeValue(String value, _Collector state, {required bool nested}) {
  final code = referralCodeOrNull(value);
  if (code != null) {
    state.codes.add(code);
    return;
  }
  if (nested) throw const _Rejected();
  final link = _nestedLink(value);
  if (link == null) throw const _Rejected();
  final found = _readNestedLink(link, state);
  if (found == null) throw const _Rejected();
  state.codes.add(found);
}

void _readWrapperValue(String value, _Collector state, {required bool nested}) {
  final link = _nestedLink(value);
  if (link != null) {
    if (nested) throw const _Rejected();
    final found = _readNestedLink(link, state);
    if (found != null) state.codes.add(found);
    return;
  }
  if (_schemePattern.hasMatch(value)) return;
  if (value.contains('=')) {
    if (nested) throw const _Rejected();
    _readQuery(value, state, nested: true);
  }
}

/// A RealUnit link of R2 without the app carriers, as a nested value. The
/// value is cleaned the way a browser cleans a URL first (R4). A value with a
/// scheme of R2 whose host holds anything but ASCII letters, digits, `.`, `-`
/// and `:` (a percent-escape or a non-ASCII character included) rejects the
/// link (R2); it is never mapped onto a RealUnit host.
_Link? _nestedLink(String value) {
  final cleaned = _browserClean(value);
  if (_hasUnsafeNestedHost(cleaned)) throw const _Rejected();
  return _parseRealUnitLink(cleaned);
}

final _nestedHostPattern = RegExp(r'^[A-Za-z0-9.:\-]*$');

/// R2: true when [value] has a scheme of R2 and its host, the text between
/// `//` and the next `/`, `?`, `#` or the end, holds another character.
bool _hasUnsafeNestedHost(String value) {
  final scheme = _scheme(value);
  if (scheme != 'http' && scheme != 'https' && scheme != _appScheme) return false;
  final rest = value.substring(scheme!.length + 1);
  if (!rest.startsWith('//')) return false;
  final body = rest.substring(2);
  var end = body.length;
  for (var i = 0; i < body.length; i++) {
    final c = body[i];
    if (c == '/' || c == '?' || c == '#') {
      end = i;
      break;
    }
  }
  return !_nestedHostPattern.hasMatch(body.substring(0, end));
}

/// R5: the code of a nested link, or null when it carries none. A nested link
/// of another kind, or one that is rejected, rejects the outer link.
String? _readNestedLink(_Link link, _Collector state) {
  final inner = _evaluateLink(link, nested: true);
  final innerKind = inner.kind;
  if (innerKind == null) throw const _Rejected();
  state.requireKind(innerKind);
  return switch (inner.status) {
    ReferralLinkStatus.rejected => throw const _Rejected(),
    ReferralLinkStatus.none => null,
    ReferralLinkStatus.code => inner.code,
  };
}
