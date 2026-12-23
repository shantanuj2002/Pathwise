import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../events/tracking_code.dart';
import '../project/app_project.dart';
import '../util/json_files.dart';

/// Version constraint of the published web SDK suggested to apps.
const pathwiseWebSdkConstraint = '0.1.0';

/// Holds the PostHog key in React and Next.js apps; never committed.
const webEnvFile = '.env.local';

/// What `get_sdk_setup` and `check_integration` find in a React or Next.js
/// app. Reads files only; never prints the key.
class WebSdkChecks {
  WebSdkChecks._(this.appId, this.framework, this.root);

  final String appId;
  final AppFramework framework;
  final String root;

  bool hasDependency = false;
  bool hasInit = false;
  bool passesKey = false;
  bool hasConsent = false;
  bool envHasKey = false;
  bool envIgnored = false;

  /// Whether the app is built with Vite (else: env names may differ).
  bool usesVite = false;
  bool typeScript = true;

  /// Where `pathwise.init` is, or where it should go.
  late String initFile;

  /// Where the consent banner should go.
  late String consentFile;

  bool get isNext => framework == AppFramework.nextjs;
  String get envPrefix => isNext ? 'NEXT_PUBLIC_' : 'VITE_';
  String get keyVar => '${envPrefix}POSTHOG_KEY';
  String get hostVar => '${envPrefix}POSTHOG_HOST';

  /// Events are recorded in the browser.
  bool get complete => hasDependency && hasInit;

  /// Events also reach PostHog.
  bool get sending =>
      complete && passesKey && hasConsent && envHasKey && envIgnored;

  /// Null when [projectRoot] has no `package.json`.
  static WebSdkChecks? of(String projectRoot) {
    final packageFile = File(p.join(projectRoot, 'package.json'));
    if (!packageFile.existsSync()) return null;
    Map<Object?, Object?> json = const {};
    try {
      final decoded = jsonDecode(packageFile.readAsStringSync());
      if (decoded is Map) json = decoded;
    } on FormatException {
      // Treated as an app without dependencies.
    }
    final deps = {
      ...?(json['dependencies'] as Map?),
      ...?(json['devDependencies'] as Map?),
    };
    final framework = deps.containsKey('next')
        ? AppFramework.nextjs
        : (deps.containsKey('react-router-dom') ||
                deps.containsKey('react-router'))
            ? AppFramework.reactRouter
            : AppFramework.react;
    var appId =
        AppProject.applicationIdFor(json['name'] as String?, projectRoot);
    final configFile = File(p.join(projectRoot, '.pathwise', 'config.json'));
    if (configFile.existsSync()) {
      try {
        final id = (readJsonObject(configFile)['application'] as Map?)?['id'];
        if (id is String) appId = id;
      } on Object {
        // Keep the package name.
      }
    }
    final checks = WebSdkChecks._(appId, framework, projectRoot)
      ..hasDependency =
          (json['dependencies'] as Map?)?.containsKey('pathwise-web') ?? false
      ..usesVite = deps.containsKey('vite')
      ..typeScript = File(p.join(projectRoot, 'tsconfig.json')).existsSync();
    checks.initFile = checks._defaultInitFile();
    checks.consentFile = checks._defaultConsentFile();

    for (final file in _sourceFiles(projectRoot)) {
      final source = file.readAsStringSync();
      if (!source.contains('pathwise-web')) continue;
      final relative = p.relative(file.path, from: projectRoot);
      if (source.contains('pathwise.init(') ||
          RegExp(r'(^|[^.\w])init\(\s*\{').hasMatch(source)) {
        checks.hasInit = true;
        checks.initFile = relative;
        if (source.contains(checks.keyVar)) checks.passesKey = true;
      }
      if (source.contains('<ConsentBanner') ||
          source.contains('setConsent(') ||
          source.contains('usePathwiseConsent(')) {
        checks.hasConsent = true;
      }
    }

    final env = File(p.join(projectRoot, webEnvFile));
    if (env.existsSync()) {
      final key = RegExp(
          '^\\s*${checks.keyVar}\\s*=\\s*["\']?(phc_[A-Za-z0-9_-]+)',
          multiLine: true);
      checks.envHasKey = key.hasMatch(env.readAsStringSync());
    }
    final ignore = File(p.join(projectRoot, '.gitignore'));
    if (ignore.existsSync()) {
      const covering = {
        '.env.local',
        '.env*.local',
        '.env.*',
        '.env*',
        '*.local',
      };
      checks.envIgnored = ignore.readAsLinesSync().map((l) {
        final t = l.trim();
        return t.startsWith('/') ? t.substring(1) : t;
      }).any(covering.contains);
    }
    return checks;
  }

  String get _ext => typeScript ? 'ts' : 'js';
  String get _jsxExt => typeScript ? 'tsx' : 'jsx';

  bool _exists(String relative) =>
      FileSystemEntity.typeSync(p.join(root, relative)) !=
      FileSystemEntityType.notFound;

  String _defaultInitFile() {
    if (isNext) {
      final inSrc = _exists('src/app') || _exists('src/pages');
      return '${inSrc ? 'src/' : ''}instrumentation-client.$_ext';
    }
    for (final name in [
      'src/main.tsx',
      'src/main.jsx',
      'src/main.ts',
      'src/main.js',
      'src/index.tsx',
      'src/index.jsx',
    ]) {
      if (_exists(name)) return name;
    }
    return 'src/main.$_jsxExt';
  }

  String _defaultConsentFile() {
    if (isNext) {
      for (final name in [
        'app/layout.tsx',
        'app/layout.jsx',
        'app/layout.js',
        'src/app/layout.tsx',
        'src/app/layout.jsx',
        'pages/_app.tsx',
        'pages/_app.jsx',
        'pages/_app.js',
        'src/pages/_app.tsx',
        'src/pages/_app.jsx',
      ]) {
        if (_exists(name)) return name;
      }
      return 'app/layout.$_jsxExt';
    }
    for (final name in ['src/App.tsx', 'src/App.jsx']) {
      if (_exists(name)) return name;
    }
    return 'the root component';
  }

  static const _skipDirs = {
    'node_modules',
    '.next',
    '.pathwise',
    '.git',
    'dist',
    'build',
    'out',
    'coverage',
    '.turbo',
    '.vercel',
  };

  static Iterable<File> _sourceFiles(String root) sync* {
    final pending = [Directory(root)];
    var seen = 0;
    while (pending.isNotEmpty && seen < 20000) {
      final dir = pending.removeLast();
      final List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }
      for (final e in entries) {
        final name = p.basename(e.path);
        if (e is Directory) {
          if (!_skipDirs.contains(name)) pending.add(e);
        } else if (e is File &&
            RegExp(r'\.(tsx?|jsx?|mjs)$').hasMatch(name) &&
            !name.endsWith('.d.ts')) {
          seen++;
          yield e;
        }
      }
    }
  }
}

/// The `get_sdk_setup` text for a React or Next.js app.
String webSdkSetupText(WebSdkChecks c, {String? localSdk}) {
  String box(bool ok) => ok ? 'x' : ' ';
  final out = StringBuffer()
    ..writeln(
        'SDK setup for ${c.appId} (${c.isNext ? 'Next.js' : c.usesVite ? 'Vite + React' : 'React'}):')
    ..writeln('Recording:')
    ..writeln(
        '- [${box(c.hasDependency)}] package.json depends on pathwise-web')
    ..writeln(
        '- [${box(c.hasInit)}] pathwise.init runs once in the browser (${c.initFile})')
    ..writeln('Sending to PostHog:')
    ..writeln(
        '- [${box(c.passesKey)}] pathwise.init reads the key from ${c.keyVar}')
    ..writeln('- [${box(c.envHasKey)}] $webEnvFile holds ${c.keyVar} (phc_...)')
    ..writeln('- [${box(c.envIgnored)}] .gitignore covers $webEnvFile')
    ..writeln(
        '- [${box(c.hasConsent)}] the app asks for consent (<ConsentBanner /> or pathwise.setConsent)');
  if (c.sending) {
    out
      ..writeln(
          '\nEverything is set up. Run the app (`npm run dev`), accept the consent '
          'banner, and events appear in PostHog (Activity, or the live events view) within a '
          'minute. In development every event is also printed to the browser console.')
      ..writeln(
          'To ask questions about the data in chat, the user can add PostHog\'s MCP '
          'server: https://posthog.com/docs/model-context-protocol');
    return out.toString();
  }
  out.writeln('\nMake these changes (as normal edits the user can review):');
  var n = 0;
  void step(String title, String body) {
    out
      ..writeln('\n${++n}. $title')
      ..writeln(body);
  }

  if (!c.hasDependency) {
    step('Install the SDK', _installText(localSdk, c.root));
  }
  if (!c.hasInit || !c.passesKey) {
    final env = c.isNext ? 'process.env' : 'import.meta.env';
    final debug = c.isNext
        ? "process.env.NODE_ENV !== 'production'"
        : 'import.meta.env.DEV';
    final where = c.isNext
        ? '${c.initFile} (create it next to the app/ or pages/ folder; Next.js runs it once in the browser, before the page)'
        : '${c.initFile}, before the app is rendered';
    step(
        'Start Pathwise once: $where',
        '```${c.typeScript ? 'ts' : 'js'}\n$webSdkImport\n\n'
            'pathwise.init({\n'
            '  apiKey: $env.${c.keyVar},\n'
            '  host: $env.${c.hostVar},\n'
            '  debug: $debug,\n'
            "  // consent: 'opt-out', // only if the user chose opt-out\n"
            '});\n```\n'
            'Page views are then recorded on every route change. Never write the key into source '
            'code; it comes from $webEnvFile.'
            '${!c.isNext && !c.usesVite ? '\nThis app does not use Vite: read the key the way its build tool exposes environment variables.' : ''}');
  }
  if (!c.envHasKey) {
    step(
        'The PostHog key (the user does this; never ask them to paste the key in chat)',
        'Ask the user, in plain words: "Do you have a PostHog account? If not, create a free one at '
            'posthog.com and choose US or EU (EU if most of your users are in Europe). Then open '
            'Settings, Project, copy the Project API key (it starts with phc_, not phx_), and paste it '
            'into $webEnvFile in the app folder, after ${c.keyVar}=."\n'
            'Create the file for them with an empty key:\n'
            '```\n${c.keyVar}=\n${c.hostVar}=https://us.i.posthog.com\n```\n'
            'For EU use https://eu.i.posthog.com. Also create .env.example with the same lines (empty '
            'key), so others know what to fill in. After the key is added, restart `npm run dev`: '
            'the key is read when the dev server starts.');
  }
  if (!c.envIgnored) {
    step('.gitignore: keep the key file out of git', '```\n.env*.local\n```');
  }
  if (!c.hasConsent) {
    step(
        'Consent',
        'Ask the user: "Are many of your users in Europe?" (or anywhere you need permission first).\n'
            '- Yes, or not sure: keep the default (opt-in) and add the banner once, in '
            '${c.consentFile}${c.isNext && c.consentFile.contains('layout') ? ', inside <body>' : ''}:\n'
            "```tsx\nimport { ConsentBanner } from 'pathwise-web/react';\n\n<ConsentBanner />\n```\n"
            '  It shows only until the visitor decides. Its default text says no name, email or payment '
            'details are sent; pass `message`, `allowLabel` or `declineLabel` to change it.\n'
            "- No: pass `consent: 'opt-out'` to pathwise.init and add a switch in the app's settings that "
            'calls `pathwise.setConsent(value)`.');
  }
  out
    ..writeln(
        '\nLogged-in apps (optional): after login call `pathwise.identify(<internal user id>)` '
        'and after logout `pathwise.reset()`. Only internal ids; never an email, phone number or name.')
    ..writeln('Run the app with `npm run dev`.');
  return out.toString();
}

String _installText(String? localSdk, String projectRoot) {
  if (localSdk == null) {
    return '```\nnpm install pathwise-web@^$pathwiseWebSdkConstraint\n```';
  }
  if (localSdk.endsWith('.tgz')) {
    return '```\nnpm install $localSdk\n```\n'
        'This is a local build of the SDK, for developing Pathwise itself.';
  }
  var version = '<version>';
  try {
    final json = jsonDecode(
        File(p.join(projectRoot, localSdk, 'package.json')).readAsStringSync());
    if (json is Map && json['version'] is String) {
      version = json['version'] as String;
    }
  } on Object {
    // Keep the placeholder.
  }
  return 'This uses a local copy of the SDK, for developing Pathwise itself. Pack it, then '
      'install the package file (a folder install would load React twice):\n'
      '```\n(cd $localSdk && npm install && npm run build && npm pack)\n'
      'npm install $localSdk/pathwise-web-$version.tgz\n```';
}
