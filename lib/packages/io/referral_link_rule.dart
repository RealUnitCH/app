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
    final inner = _unwrapCarrier(_normalizeAppFormFully(_browserClean(input)));
    if (inner == null) return const ReferralLinkResult.none();
    final link = _parseRealUnitLink(inner);
    if (link == null) return const ReferralLinkResult.none();
    return _evaluateLink(link);
  } catch (_) {
    return const ReferralLinkResult.rejected();
  }
}

/// True when [input] is a RealUnit link of R2 (https/http on a RealUnit host,
/// or `realunit-wallet:`) or one of the app carriers around such a link,
/// whatever its path.
bool isRealUnitLink(String input) {
  try {
    final inner = _unwrapCarrier(_normalizeAppFormFully(_browserClean(input)));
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

/// R2, the outer link from the operating system: leading and trailing C0
/// controls and spaces are trimmed, ASCII tab and newline removed, and the
/// fragment cut (R6). Path and query are percent-encoded later
/// ([_encodeOutsideAscii]), once the host is known.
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

/// The app-only forms of R2: the custom scheme and the carriers.
const _appForms = {_appScheme, 'intent', 'android-app', 'ios-app'};

/// R2, the app-only forms: before the first `?`, `\` counts as `/`, escapes
/// of unreserved characters are replaced, an empty userinfo (an `@` with
/// nothing before it at the start of the authority) is dropped and dot
/// segments of the path are resolved, also in the opaque form
/// `realunit-wallet:<kind>/…`. This is what Dart's `Uri` does to such a link
/// before the app sees it, so the raw text and the parsed link read the same.
/// The carriers are normalized as a whole, before the link inside is taken.
String _normalizeAppForm(String value) {
  final scheme = _scheme(value);
  if (scheme == null || !_appForms.contains(scheme)) return value;
  final rest = value.substring(scheme.length + 1);
  final q = rest.indexOf('?');
  final query = q >= 0 ? rest.substring(q) : '';
  final beforeQuery = _replaceUnreservedEscapes(
    _encodeOutsideAscii((q >= 0 ? rest.substring(0, q) : rest).replaceAll('\\', '/')),
  );
  if (!beforeQuery.startsWith('//')) {
    return '$scheme:${_removeDotSegments(beforeQuery)}$query';
  }
  final body = beforeQuery.substring(2);
  final slash = body.indexOf('/');
  var authority = slash >= 0 ? body.substring(0, slash) : body;
  final path = slash >= 0 ? body.substring(slash) : '';
  if (authority.startsWith('@')) authority = authority.substring(1);
  if (authority.endsWith(':')) authority = authority.substring(0, authority.length - 1);
  return '$scheme://$authority${_removeDotSegments(path)}$query';
}

/// [_normalizeAppForm] until the text no longer changes. Removing dot
/// segments can leave an opaque path that starts with `//`
/// (`intent:invite/..//@promo/…`); Dart prints it as it is, and reading that
/// text again makes the path an authority. Normalizing again gives the same
/// form for the raw text and for Dart's text.
String _normalizeAppFormFully(String value) {
  var current = value;
  for (var i = 0; i < 4; i++) {
    final next = _normalizeAppForm(current);
    if (next == current) break;
    current = next;
  }
  return current;
}

/// Dot segments (`.` and `..`; escapes are already replaced) removed the way
/// Dart's `Uri` removes them: `..` drops the segment before it, and a path
/// that runs out of segments keeps a leading `/` (`a/../b` gives `/b`).
String _removeDotSegments(String path) {
  if (!path.startsWith('.') && !path.contains('/.')) return path;
  final output = <String>[];
  var appendSlash = false;
  for (final segment in path.split('/')) {
    appendSlash = false;
    if (segment == '..') {
      if (output.isNotEmpty) {
        output.removeLast();
        if (output.isEmpty) output.add('');
      }
      appendSlash = true;
    } else if (segment == '.') {
      appendSlash = true;
    } else {
      output.add(segment);
    }
  }
  if (appendSlash) output.add('');
  return output.join('/');
}

/// Returns the RealUnit link an app carrier holds, the input itself when it
/// is no carrier, or null when a carrier does not hold a RealUnit link.
String? _unwrapCarrier(String value) {
  final scheme = _scheme(value);
  if (scheme == null) return value;
  final rest = _replaceUnreservedEscapes(value.substring(scheme.length + 1));
  switch (scheme) {
    case 'intent':
      if (!rest.startsWith('//')) return null;
      final body = rest.substring(2);
      final end = _authorityEnd(body);
      final authority = body.substring(0, end);
      if (_referralHosts.contains(_foldAsciiLower(authority))) return 'https://$body';
      if (_hostKindOf(authority) != null) return '$_appScheme://$body';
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
      // The kind stays in path position, where it is compared exactly.
      return '$_appScheme:$path';
    default:
      return value;
  }
}

/// R2: in one pass from left to right that does not look at its own result
/// again, an escape of an unreserved character (`A` to `Z`, `a` to `z`, `0`
/// to `9`, `-`, `.`, `_`, `~`, hex digits in any case) is replaced by the
/// character, and a `%` not followed by two hex digits is written as `%25`,
/// so `%%33D` reads as `%253D` and never forms a new escape. This is the form
/// a parsed URI shows; R0 counts it.
String _replaceUnreservedEscapes(String value) {
  if (!value.contains('%')) return value;
  final out = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    if (c != 0x25) {
      out.writeCharCode(c);
      continue;
    }
    final hi = i + 2 < value.length ? _hex(value.codeUnitAt(i + 1)) : -1;
    final lo = i + 2 < value.length ? _hex(value.codeUnitAt(i + 2)) : -1;
    if (hi < 0 || lo < 0) {
      out.write('%25');
    } else if (_isUnreserved(hi * 16 + lo)) {
      out.writeCharCode(hi * 16 + lo);
      i += 2;
    } else {
      out.write(value.substring(i, i + 3));
      i += 2;
    }
  }
  return out.toString();
}

bool _isUnreserved(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x30 && c <= 0x39) ||
    c == 0x2D ||
    c == 0x2E ||
    c == 0x5F ||
    c == 0x7E;

/// R2: the kind in host position (`realunit-wallet://<kind>`,
/// `intent://<kind>`) is compared in lower case.
ReferralLinkKind? _hostKindOf(String authority) => _kindOf(_foldAsciiLower(authority));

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

/// R2: in an http(s) link `\` counts as `/` only before the first `?`; the
/// query keeps it as it is.
String _backslashAsSlashBeforeQuery(String value) {
  final q = value.indexOf('?');
  if (q < 0) return value.replaceAll('\\', '/');
  return value.substring(0, q).replaceAll('\\', '/') + value.substring(q);
}

/// The text after `http:`/`https:` and the slashes that follow it, with `\`
/// read as `/` before the query.
String _httpBody(String value, String scheme) {
  final rest = _backslashAsSlashBeforeQuery(value.substring(scheme.length + 1));
  var i = 0;
  while (i < rest.length && rest[i] == '/') {
    i++;
  }
  return rest.substring(i);
}

/// R2: every character outside ASCII is percent-encoded as UTF-8 (a lone
/// surrogate as U+FFFD).
String _encodeOutsideAscii(String value) {
  final out = StringBuffer();
  for (final rune in value.runes) {
    if (rune < 0x80) {
      out.writeCharCode(rune);
    } else {
      for (final byte in utf8.encode(String.fromCharCode(rune))) {
        out
          ..write('%')
          ..write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
  }
  return out.toString();
}

bool _hasNonAscii(String value) => value.codeUnits.any((c) => c > 0x7F);

/// The lower-case host of an http(s) link, or null when it has none. A host
/// with a character outside ASCII is no RealUnit host (R2).
String? _httpHost(String value) {
  final scheme = _scheme(value);
  if (scheme != 'http' && scheme != 'https') return null;
  final body = _httpBody(value, scheme!);
  var authority = body.substring(0, _authorityEnd(body));
  if (_hasNonAscii(authority)) return null;
  final at = authority.lastIndexOf('@');
  if (at >= 0) authority = authority.substring(at + 1);
  final colon = authority.lastIndexOf(':');
  if (colon >= 0) {
    final port = authority.substring(colon + 1);
    final defaultPort = scheme == 'https' ? '443' : '80';
    // R2: a default port, also with leading zeros, is fine; any other
    // port makes the link not RealUnit.
    final portNumber = port.replaceFirst(RegExp('^0+(?=[0-9])'), '');
    if (port.isNotEmpty && portNumber != defaultPort) return null;
    authority = authority.substring(0, colon);
  }
  final decoded = _strictPercentDecode(authority);
  if (decoded == null || _hasNonAscii(decoded)) return null;
  return _foldAsciiLower(decoded);
}

/// Splits a RealUnit link (R2, without carriers) into kind, path and query.
/// Null when [value] is no RealUnit link.
_Link? _parseRealUnitLink(String value) {
  final scheme = _scheme(value);
  if (scheme == 'http' || scheme == 'https') {
    final host = _httpHost(value);
    if (host == null || !_referralHosts.contains(host)) return null;
    final body = _httpBody(value, scheme!);
    final afterAuthority = _replaceUnreservedEscapes(
      _encodeOutsideAscii(body.substring(_authorityEnd(body))),
    );
    final q = afterAuthority.indexOf('?');
    final path = q >= 0 ? afterAuthority.substring(0, q) : afterAuthority;
    final query = q >= 0 ? afterAuthority.substring(q + 1) : null;
    final elements = _resolveDotSegments(path.isEmpty ? '/' : path);
    return _Link(elements, query);
  }
  if (scheme == _appScheme) {
    final rest = _replaceUnreservedEscapes(
      _encodeOutsideAscii(value.substring(scheme!.length + 1)),
    );
    final q = rest.indexOf('?');
    final beforeQuery = q >= 0 ? rest.substring(0, q) : rest;
    final query = q >= 0 ? rest.substring(q + 1) : null;
    if (beforeQuery.startsWith('//')) {
      final body = beforeQuery.substring(2);
      final slash = body.indexOf('/');
      final authority = slash >= 0 ? body.substring(0, slash) : body;
      final path = slash >= 0 ? body.substring(slash) : '';
      final elements = path.isEmpty ? <String>[] : _resolveDotSegments(path);
      return _Link([_hostKindOf(authority)?.name ?? authority, ...elements], query);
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
    // R4: decoding keeps every character. The decoder drops a leading
    // byte-order mark, so it is put back.
    final bom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
    final text = const Utf8Decoder().convert(bytes);
    return bom && !text.startsWith('\uFEFF') ? '\uFEFF$text' : text;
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

ReferralLinkResult _evaluateLink(_Link link) {
  final kind = link.elements.isEmpty ? null : _kindOf(link.elements.first);
  if (kind == null) return const ReferralLinkResult.none();
  if (_measuredLength(link) > kReferralLinkMaxLength) return ReferralLinkResult.rejected(kind);
  if (_holdsEscapedLineBreak(link)) return ReferralLinkResult.rejected(kind);
  final state = _Collector(kind: kind, kindOpen: false);
  try {
    _readPath(link.elements.sublist(1), state);
    final query = link.query;
    if (query != null) _readQuery(query, state, nested: false);
  } on _Rejected {
    return ReferralLinkResult.rejected(kind);
  }
  return state.result();
}

/// R0: the count of the part from the kind to the end of the query; the
/// fragment is already cut.
int _measuredLength(_Link link) {
  final query = link.query;
  return _r0Count(query == null ? link.elements.join('/') : '${link.elements.join('/')}?$query');
}

/// R2: an escaped tab, newline or carriage return (`%09`, `%0A`, `%0D`, hex
/// digits in any case) left in the path or the query of the outer link.
final _escapedLineBreak = RegExp('%0[9aAdD]');

/// R2: true when the path or the query of the outer link, after its reading,
/// still holds an escaped tab, newline or carriage return. A stray `%` is
/// already written as `%25` there, so every `%` starts an escape and
/// `%2509` never matches.
bool _holdsEscapedLineBreak(_Link link) {
  final query = link.query;
  return link.elements.any(_escapedLineBreak.hasMatch) ||
      (query != null && _escapedLineBreak.hasMatch(query));
}

/// Characters that count like their percent-escape (R0).
const _r0EscapedAscii = ' "\'<>\\^`{|}[]';

/// R0: counts [value] by code point, so a character counts the same whether
/// it arrives escaped or not. A valid `%XX` counts 3; a space, one of
/// `"'<>\^`{|}[]` and a `%` that starts no valid escape count 3; a character
/// outside printable ASCII counts 3 for each byte of its UTF-8 encoding (a
/// lone surrogate as U+FFFD); every other character counts 1.
int _r0Count(String value) {
  var count = 0;
  final units = value.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final c = units[i];
    if (c == 0x25) {
      final valid = i + 2 < units.length && _hex(units[i + 1]) >= 0 && _hex(units[i + 2]) >= 0;
      count += 3;
      if (valid) i += 2;
    } else if (c >= 0x21 && c <= 0x7E) {
      count += _r0EscapedAscii.contains(String.fromCharCode(c)) ? 3 : 1;
    } else if (c < 0x80) {
      count += 3;
    } else if (c < 0x800) {
      count += 6;
    } else if (c >= 0xD800 &&
        c <= 0xDBFF &&
        i + 1 < units.length &&
        units[i + 1] >= 0xDC00 &&
        units[i + 1] <= 0xDFFF) {
      count += 12;
      i++;
    } else {
      // Three UTF-8 bytes, also a lone surrogate read as U+FFFD.
      count += 9;
    }
  }
  return count;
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
  if (_foldAsciiLower(decoded) == 'index.html') return;
  final code = referralCodeOrNull(decoded);
  if (code == null) throw const _Rejected();
  state.codes.add(code);
}

/// R4 (and, when [nested], the R5 reading of a nested query or of the query
/// of a nested link, where nothing nests further): reads a raw query into
/// [state].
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

/// R4: a value that starts with `http://`, `https://` or `realunit-wallet:`
/// (ASCII letters in any case) is a link value.
bool _isLinkValue(String value) =>
    _startsWithAsciiCaseless(value, 'http://') ||
    _startsWithAsciiCaseless(value, 'https://') ||
    _startsWithAsciiCaseless(value, '$_appScheme:');

bool _startsWithAsciiCaseless(String value, String lowerPrefix) =>
    value.length >= lowerPrefix.length &&
    _foldAsciiLower(value.substring(0, lowerPrefix.length)) == lowerPrefix;

String _foldAsciiLower(String value) {
  final out = List<int>.of(value.codeUnits);
  for (var i = 0; i < out.length; i++) {
    final c = out[i];
    if (c >= 0x41 && c <= 0x5A) out[i] = c + 0x20;
  }
  return String.fromCharCodes(out);
}

/// R4 code key: a code, or (not nested) a link value whose nested link
/// carries a code; anything else rejects.
void _readCodeValue(String value, _Collector state, {required bool nested}) {
  final code = referralCodeOrNull(value);
  if (code != null) {
    state.codes.add(code);
    return;
  }
  if (nested || !_isLinkValue(value)) throw const _Rejected();
  final link = _parseNestedLink(value);
  if (link == null) throw const _Rejected();
  final found = _readNestedLink(link, state);
  if (found == null) throw const _Rejected();
  state.codes.add(found);
}

/// R4 wrapper key: a link value is read as a nested link (ignored when it is
/// foreign or carries no code), any other value with `=` as a nested query,
/// anything else is ignored. Nested (R5), a link value or a value with `=`
/// rejects.
void _readWrapperValue(String value, _Collector state, {required bool nested}) {
  if (_isLinkValue(value)) {
    if (nested) throw const _Rejected();
    final link = _parseNestedLink(value);
    if (link == null) return;
    final found = _readNestedLink(link, state);
    if (found != null) state.codes.add(found);
    return;
  }
  if (!value.contains('=')) return;
  if (nested) throw const _Rejected();
  // R5: the whole value is the nested query; a leading `?` stays part of the
  // first key.
  _readQuery(value, state, nested: true);
}

/// A nested link of R5, read literally.
class _NestedLink {
  final ReferralLinkKind kind;

  /// The raw path after the kind: empty, `/`, `/SEG`, `/SEG/` or another
  /// shape that R3 rejects.
  final String pathAfterKind;

  /// The text between the first `?` and the next `#`, or null without `?`.
  final String? query;

  const _NestedLink(this.kind, this.pathAfterKind, this.query);
}

/// R5: splits a link value literally: no characters are removed, `\` is an
/// ordinary character and dot segments are not resolved. Null when the
/// nested link is foreign (another host, or a first path element that is not
/// exactly `invite` or `promo`).
_NestedLink? _parseNestedLink(String value) {
  String rest;
  if (_startsWithAsciiCaseless(value, 'http://') || _startsWithAsciiCaseless(value, 'https://')) {
    rest = value.substring(value.indexOf('//') + 2);
    final hostEnd = _indexOfAny(rest, const ['/', '?', '#']);
    final host = rest.substring(0, hostEnd);
    if (!_referralHosts.contains(_foldAsciiLower(host))) return null;
    rest = rest.substring(hostEnd);
  } else if (_startsWithAsciiCaseless(value, '$_appScheme:')) {
    rest = value.substring(_appScheme.length + 1);
    if (rest.startsWith('//')) rest = rest.substring(2);
  } else {
    return null;
  }
  final pathEnd = _indexOfAny(rest, const ['?', '#']);
  var path = rest.substring(0, pathEnd);
  String? query;
  if (pathEnd < rest.length && rest[pathEnd] == '?') {
    final afterMark = rest.substring(pathEnd + 1);
    final hash = afterMark.indexOf('#');
    query = hash >= 0 ? afterMark.substring(0, hash) : afterMark;
  }
  if (path.startsWith('/')) path = path.substring(1);
  final slash = path.indexOf('/');
  final kind = _kindOf(slash >= 0 ? path.substring(0, slash) : path);
  if (kind == null) return null;
  return _NestedLink(kind, slash >= 0 ? path.substring(slash) : '', query);
}

int _indexOfAny(String value, List<String> marks) {
  for (var i = 0; i < value.length; i++) {
    if (marks.contains(value[i])) return i;
  }
  return value.length;
}

/// R5: the code of a nested link, or null when it carries none. A nested link
/// of another kind than the outer link, or one that is rejected, rejects the
/// outer link.
String? _readNestedLink(_NestedLink link, _Collector state) {
  state.requireKind(link.kind);
  final path = link.pathAfterKind;
  final query = link.query;
  // R0 for the nested link itself; it only binds in an install referrer,
  // which has no outer link whose size would already hold it.
  final measured = _r0Count(
    query == null ? '${link.kind.name}$path' : '${link.kind.name}$path?$query',
  );
  if (measured > kReferralLinkMaxLength) throw const _Rejected();
  final inner = _Collector(kind: link.kind, kindOpen: false);
  _readPath(path.isEmpty ? const [] : path.substring(1).split('/'), inner);
  if (query != null) _readQuery(query, inner, nested: true);
  final result = inner.result();
  return switch (result.status) {
    ReferralLinkStatus.rejected => throw const _Rejected(),
    ReferralLinkStatus.none => null,
    ReferralLinkStatus.code => result.code,
  };
}
