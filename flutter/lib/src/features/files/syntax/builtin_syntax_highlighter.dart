import 'syntax_highlighter.dart';

class BuiltinSyntaxHighlighter extends SyntaxHighlighter {
  BuiltinSyntaxHighlighter({
    required this.id,
    required this.extensions,
    required List<String> keywords,
    required String commentPattern,
    this.logHighlighting = false,
    this.matchCase = true,
  }) : _groupKinds = _buildGroupKinds(
         commentPattern: commentPattern,
         hasKeywords: keywords.isNotEmpty,
         logHighlighting: logHighlighting,
       ),
       _pattern = RegExp(
         _buildPattern(
           commentPattern: commentPattern,
           keywords: keywords,
           logHighlighting: logHighlighting,
         ),
         caseSensitive: matchCase,
       );

  static const List<String> _logPatterns = [
    r'\b(?:ERROR|ERR|FAIL(?:ED|URE)?|FATAL|CRITICAL|PANIC|EXCEPTION)\b',
    r'\b(?:WARN(?:ING)?|TIMEOUT|RETRY)\b',
    r'\b(?:SUCCESS(?:FUL(?:LY)?)?|OK|PASS(?:ED)?|SUCCEEDED)\b',
    r'\b(?:INFO|NOTICE|LOG)\b',
    r'\b(?:DEBUG|TRACE)\b',
  ];

  static const List<SyntaxTokenKind> _logKinds = [
    SyntaxTokenKind.logError,
    SyntaxTokenKind.logWarning,
    SyntaxTokenKind.logSuccess,
    SyntaxTokenKind.logInfo,
    SyntaxTokenKind.logDebug,
  ];

  static List<SyntaxTokenKind> _buildGroupKinds({
    required String commentPattern,
    required bool hasKeywords,
    required bool logHighlighting,
  }) {
    return [
      if (commentPattern.isNotEmpty) SyntaxTokenKind.comment,
      SyntaxTokenKind.string,
      SyntaxTokenKind.number,
      if (logHighlighting) ..._logKinds,
      SyntaxTokenKind.bracket,
      if (hasKeywords) SyntaxTokenKind.keyword,
      SyntaxTokenKind.operator,
    ];
  }

  static String _buildPattern({
    required String commentPattern,
    required List<String> keywords,
    required bool logHighlighting,
  }) {
    return [
      if (commentPattern.isNotEmpty) '($commentPattern)',
      r'''("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`)''',
      r'(\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)',
      if (logHighlighting) ..._logPatterns.map((p) => '($p)'),
      r'([\[\]\(\)\{\}])',
      if (keywords.isNotEmpty)
        '(\\b(?:${keywords.map(RegExp.escape).join('|')})\\b)',
      r'(=>|->|::|==|!=|<=|>=|&&|\|\||\?\?|[+\-*/%=<>!&|^~?:]+)',
    ].join('|');
  }

  @override
  final String id;
  final List<String> extensions;
  final List<SyntaxTokenKind> _groupKinds;
  final RegExp _pattern;
  final bool logHighlighting;
  final bool matchCase;

  @override
  bool supports(String fileName) {
    final lower = fileName.toLowerCase();
    for (final ext in extensions) {
      if (ext == '*' && !lower.contains('.')) return true;
      if (ext.startsWith('.') && lower.endsWith(ext)) return true;
      if (!ext.startsWith('.') && lower == ext) return true;
    }
    return extensions.contains('*');
  }

  @override
  List<SyntaxToken> tokenize(String text) {
    if (text.isEmpty) return const [];
    final tokens = <SyntaxToken>[];
    for (final match in _pattern.allMatches(text)) {
      for (var i = 0; i < _groupKinds.length; i++) {
        if (match.group(i + 1) != null) {
          tokens.add(SyntaxToken(match.start, match.end, _groupKinds[i]));
          break;
        }
      }
    }
    return tokens;
  }
}

bool _builtinsRegistered = false;

void registerBuiltinSyntaxHighlighters() {
  if (_builtinsRegistered) return;
  _builtinsRegistered = true;
  final registry = SyntaxHighlighterRegistry.instance;

  const rustKeywords = [
    'as',
    'async',
    'await',
    'break',
    'const',
    'continue',
    'crate',
    'dyn',
    'else',
    'enum',
    'extern',
    'false',
    'fn',
    'for',
    'if',
    'impl',
    'in',
    'let',
    'loop',
    'match',
    'mod',
    'move',
    'mut',
    'pub',
    'ref',
    'return',
    'self',
    'Self',
    'static',
    'struct',
    'super',
    'trait',
    'true',
    'type',
    'unsafe',
    'use',
    'where',
    'while',
  ];
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'rust',
      extensions: const ['.rs'],
      keywords: rustKeywords,
      commentPattern: r'//[^\n]*|/\*[\s\S]*?\*/',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'python',
      extensions: const ['.py', '.pyi'],
      keywords: const [
        'and',
        'as',
        'assert',
        'async',
        'await',
        'break',
        'class',
        'continue',
        'def',
        'del',
        'elif',
        'else',
        'except',
        'False',
        'finally',
        'for',
        'from',
        'global',
        'if',
        'import',
        'in',
        'is',
        'lambda',
        'None',
        'nonlocal',
        'not',
        'or',
        'pass',
        'raise',
        'return',
        'True',
        'try',
        'while',
        'with',
        'yield',
      ],
      commentPattern: r'#[^\n]*',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'javascript',
      extensions: const ['.js', '.jsx', '.ts', '.tsx', '.mjs', '.cjs'],
      keywords: const [
        'async',
        'await',
        'break',
        'case',
        'catch',
        'class',
        'const',
        'continue',
        'default',
        'delete',
        'do',
        'else',
        'export',
        'extends',
        'false',
        'finally',
        'for',
        'from',
        'function',
        'if',
        'import',
        'in',
        'instanceof',
        'let',
        'new',
        'null',
        'of',
        'return',
        'static',
        'super',
        'switch',
        'this',
        'throw',
        'true',
        'try',
        'typeof',
        'undefined',
        'var',
        'void',
        'while',
        'with',
        'yield',
      ],
      commentPattern: r'//[^\n]*|/\*[\s\S]*?\*/',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'c-family',
      extensions: const [
        '.c',
        '.h',
        '.cc',
        '.cpp',
        '.cxx',
        '.hpp',
        '.cs',
        '.java',
        '.kt',
        '.kts',
        '.go',
        '.swift',
      ],
      keywords: const [
        'auto',
        'bool',
        'break',
        'case',
        'catch',
        'char',
        'class',
        'const',
        'continue',
        'default',
        'do',
        'double',
        'else',
        'enum',
        'extends',
        'false',
        'final',
        'float',
        'for',
        'func',
        'if',
        'implements',
        'import',
        'int',
        'interface',
        'long',
        'namespace',
        'new',
        'null',
        'nullptr',
        'package',
        'private',
        'protected',
        'public',
        'return',
        'short',
        'static',
        'struct',
        'super',
        'switch',
        'this',
        'throw',
        'true',
        'try',
        'type',
        'typedef',
        'unsigned',
        'var',
        'void',
        'volatile',
        'while',
      ],
      commentPattern: r'//[^\n]*|/\*[\s\S]*?\*/',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'shell',
      extensions: const ['.sh', '.bash', '.zsh', '.fish'],
      keywords: const [
        'case',
        'do',
        'done',
        'elif',
        'else',
        'esac',
        'fi',
        'for',
        'function',
        'if',
        'in',
        'local',
        'return',
        'select',
        'then',
        'until',
        'while',
        'export',
        'readonly',
      ],
      commentPattern: r'#[^\n]*',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'json',
      extensions: const ['.json'],
      keywords: const ['true', 'false', 'null'],
      commentPattern: r'//[^\n]*|/\*[\s\S]*?\*/',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'config',
      extensions: const ['.toml', '.yaml', '.yml', '.ini', '.conf', '.env'],
      keywords: const ['true', 'false', 'null'],
      commentPattern: r'#[^\n]*',
    ),
  );
  registry.register(
    BuiltinSyntaxHighlighter(
      id: 'log',
      extensions: const ['*'],
      keywords: const [],
      commentPattern: r'//[^\n]*|/\*[\s\S]*?\*/',
      logHighlighting: true,
      matchCase: false,
    ),
    fallback: true,
  );
}
