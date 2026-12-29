// High-pattern guard — a lightweight static check for the three recurring
// HIGH-severity defect shapes the Big Brother audit (#657) surfaced and that
// PR #663 named as `custom_lint` follow-ups. `custom_lint` itself cannot be
// added today: its current release pins `analyzer: ^8`, while this repo
// overrides `analyzer: ^10` (see pubspec.yaml), so the two cannot co-resolve.
// This guard reaches the same goal with the `analyzer` package the
// repo already depends on — purely syntactic (`parseString`, no element model),
// so it stays fast and version-tolerant.
//
// Run:   dart run tool/lints/pattern_guard.dart (exit 0: clean, 1: a finding,
//        2: no lib/ below the working directory)
// CI:    the `High-Pattern Guard` step in the `Analyze` job of
//        .github/workflows/pull-request.yaml, before `flutter analyze` (the
//        required check `Analyze & Test` fails unless `Analyze` passed), and
//        the same command in the `analyze` job of .github/a38.json; each fails
//        on any hit without a valid suppression.
//
// Suppressing a site (use sparingly): place this exact line comment on the
// finding line or the line directly above it. Use the exact rule id, a literal
// em dash (`—`), and a non-empty reason beginning on the marker line:
//   // realunit-lint:ignore <rule-id> — <reason>
//
// Rule ids:
//   hardcoded_swiss_tax_residence     a `swissTaxResidence:` argument passed a
//                                     `true`/`false` literal instead of a value
//                                     derived from the user's actual residence.
//   fixed_index_address_substring     `.substring(<int>, <int>)` with two
//                                     integer-literal indices — assumes a fixed string
//                                     length and throws RangeError on a shorter
//                                     one (the audit's qr_address_widget crash).
//   cross_flow_brokerbot_endpoint     a sell-flow file calling a buy-price/-
//                                     shares brokerbot method (or vice versa).

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart' show CommentToken, Token;
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

class Finding {
  Finding(this.rule, this.path, this.line, this.message);
  final String rule;
  final String path;
  final int line;
  final String message;
}

const _buyMethods = {'getBuyPrice', 'getBuyShares'};
const _sellMethods = {'getSellPrice', 'getSellShares'};
final _suppressionPattern = RegExp(
  r'^// realunit-lint:ignore ([a-z0-9_]+) — (\S.*)$',
);

/// Scans a single Dart source for the three high-pattern violations, honouring
/// exact `// realunit-lint:ignore <rule-id> — <reason>` line comments. `path`
/// drives the buy/sell flow heuristic (rule C). Exposed for the unit test in
/// `test/tool/pattern_guard_test.dart`.
List<Finding> scanDartSource(String path, String content) {
  final result = parseString(content: content, path: path, throwIfDiagnostics: false);
  final visitor = _PatternVisitor(
    path,
    result.unit.lineInfo,
    _collectSuppressions(result.unit.beginToken, result.unit.lineInfo),
  );
  result.unit.accept(visitor);
  return visitor.findings;
}

Map<int, Set<String>> _collectSuppressions(Token firstToken, LineInfo lineInfo) {
  final suppressions = <int, Set<String>>{};
  var token = firstToken;

  while (true) {
    CommentToken? comment = token.precedingComments;
    while (comment != null) {
      final match = _suppressionPattern.firstMatch(comment.lexeme);
      if (match != null) {
        final line = lineInfo.getLocation(comment.offset).lineNumber;
        (suppressions[line] ??= <String>{}).add(match.group(1)!);
      }
      final next = comment.next;
      comment = next is CommentToken ? next : null;
    }
    if (token.isEof) break;
    token = token.next!;
  }

  return suppressions;
}

// Sets the exit code instead of calling exit(), so the process still ends with
// it once the output is written, and a test can run main() in its own process.
void main() {
  exitCode = run(Directory.current, stdout, stderr);
}

/// Scans `lib/` below [root] and returns the exit code: 0 without a finding,
/// 1 with at least one finding (each written to [out] as `path:line • rule •
/// message`, paths relative to [root]), 2 when [root] has no `lib/`.
/// Exposed for the unit test in `test/tool/pattern_guard_test.dart`.
int run(Directory root, StringSink out, StringSink err) {
  final lib = Directory('${root.path}/lib');
  if (!lib.existsSync()) {
    err.writeln('pattern_guard: run from the repo root (no lib/ here)');
    return 2;
  }

  // listSync returns every file below lib/ with lib's own path as its prefix.
  final prefix = '${lib.parent.path}/'.replaceAll(r'\', '/');
  String relative(File f) {
    final path = f.path.replaceAll(r'\', '/');
    assert(path.startsWith(prefix), '$path is not below $prefix');
    return path.substring(prefix.length);
  }

  final findings = <Finding>[];
  final files = lib
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => (file: f, path: relative(f)))
      .where((f) => f.path.endsWith('.dart'))
      // Generated code is tool output, not developer code.
      .where((f) => !f.path.endsWith('.g.dart'))
      .where((f) => !f.path.startsWith('lib/generated/'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  for (final f in files) {
    findings.addAll(scanDartSource(f.path, f.file.readAsStringSync()));
  }

  if (findings.isEmpty) {
    out.writeln('pattern_guard: OK — no high-pattern violations in lib/.');
    return 0;
  }

  findings.sort((a, b) {
    final p = a.path.compareTo(b.path);
    return p != 0 ? p : a.line.compareTo(b.line);
  });
  for (final f in findings) {
    out.writeln('${f.path}:${f.line} • ${f.rule} • ${f.message}');
  }
  err.writeln('\npattern_guard: ${findings.length} violation(s). '
      'Fix them, or add `// realunit-lint:ignore <rule-id> — <reason>`.');
  return 1;
}

class _PatternVisitor extends RecursiveAstVisitor<void> {
  _PatternVisitor(this.path, this.lineInfo, this.suppressions);

  final String path;
  final LineInfo lineInfo;
  final Map<int, Set<String>> suppressions;
  final List<Finding> findings = [];

  bool get _isSellFile => path.contains('/sell/') || path.contains('/sell_');
  bool get _isBuyFile =>
      (path.contains('/buy/') || path.contains('/buy_')) && !_isSellFile;

  int _lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;

  bool _suppressed(int line, String rule) =>
      suppressions[line]?.contains(rule) == true ||
      suppressions[line - 1]?.contains(rule) == true;

  void _report(String rule, int offset, String message) {
    final line = _lineOf(offset);
    if (_suppressed(line, rule)) return;
    findings.add(Finding(rule, path, line, message));
  }

  @override
  void visitNamedExpression(NamedExpression node) {
    if (node.name.label.name == 'swissTaxResidence' &&
        node.expression is BooleanLiteral) {
      _report('hardcoded_swiss_tax_residence', node.offset,
          'swissTaxResidence passed a boolean literal; derive it from the '
          "user's residence instead of hardcoding.");
    }
    super.visitNamedExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;

    // Rule B: fixed-index address substring — both indices constant AND the
    // end index is >= 6, i.e. the call assumes a meaningfully long string
    // (an address/hash/id). A trivial peek like `substring(0, 1)` is below the
    // threshold and not flagged.
    if (name == 'substring') {
      final args = node.argumentList.arguments;
      if (args.length >= 2 &&
          args[0] is IntegerLiteral &&
          args[1] is IntegerLiteral &&
          ((args[1] as IntegerLiteral).value ?? 0) >= 6) {
        _report('fixed_index_address_substring', node.methodName.offset,
            'substring() with two integer-literal indices assumes a fixed length; '
            'guard the length or compute indices to avoid RangeError.');
      }
    }

    // Rule C: cross-flow brokerbot endpoint.
    if (_isSellFile && _buyMethods.contains(name)) {
      _report('cross_flow_brokerbot_endpoint', node.methodName.offset,
          'sell-flow file calls $name (a buy-side brokerbot endpoint).');
    } else if (_isBuyFile && _sellMethods.contains(name)) {
      _report('cross_flow_brokerbot_endpoint', node.methodName.offset,
          'buy-flow file calls $name (a sell-side brokerbot endpoint).');
    }

    super.visitMethodInvocation(node);
  }
}
