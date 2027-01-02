import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/services/update_manifest.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

/// 定位可执行 bash：
/// - Linux / macOS 直接使用系统 bash；
/// - Windows 优先使用 Git Bash（避免命中 System32 下的 WSL bash 导致路径映射不同），
///   再回退 PATH 中非 System32 的 bash。
String? _findBashExecutable() {
  if (!Platform.isWindows) {
    for (final String candidate in <String>['/bin/bash', '/usr/bin/bash']) {
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    final ProcessResult which = Process.runSync('which', <String>['bash']);
    if (which.exitCode == 0) {
      final String found = (which.stdout as String).trim();
      if (found.isNotEmpty) {
        return found;
      }
    }
    return null;
  }

  final List<String> candidates = <String>[
    r'C:\Program Files\Git\bin\bash.exe',
    r'C:\Program Files\Git\usr\bin\bash.exe',
    r'C:\Program Files (x86)\Git\bin\bash.exe',
    r'C:\Program Files (x86)\Git\usr\bin\bash.exe',
  ];

  // 也尝试从 PATH 中的 git.exe 反推其旁边的 Git Bash。
  final ProcessResult whereGit = Process.runSync('where.exe', <String>['git']);
  if (whereGit.exitCode == 0) {
    for (final String line in (whereGit.stdout as String).split(RegExp(r'\r?\n'))) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final Directory gitParent = File(trimmed).parent.parent;
      candidates.add('${gitParent.path}\\bin\\bash.exe');
      candidates.add('${gitParent.path}\\usr\\bin\\bash.exe');
    }
  }

  for (final String candidate in candidates) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }

  final ProcessResult whereBash = Process.runSync('where.exe', <String>['bash']);
  if (whereBash.exitCode == 0) {
    for (final String line in (whereBash.stdout as String).split(RegExp(r'\r?\n'))) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (!trimmed.toLowerCase().contains(r'\windows\system32\')) {
        return trimmed;
      }
    }
  }
  return null;
}

/// 将宿主路径转换为 bash（含 MSYS2 / Git Bash）可安全传给 tar / readlink 的 POSIX 路径。
String _toBashPath(String path) {
  if (!Platform.isWindows) {
    return path;
  }
  final String normalized = path.replaceAll('\\', '/');
  final RegExpMatch? drive = RegExp(r'^([A-Za-z]):/(.*)$').firstMatch(normalized);
  if (drive != null) {
    final String letter = drive.group(1)!.toLowerCase();
    final String rest = drive.group(2)!;
    return '/$letter/$rest';
  }
  return normalized;
}

String _sha256OfFile(File file) {
  return crypto.sha256.convert(file.readAsBytesSync()).toString();
}

String _shellQuote(String value) {
  return "'${value.replaceAll("'", "'\\''")}'";
}

void main() {
  final String repoRoot = Directory.current.path;
  final File installScriptFile = File('$repoRoot${Platform.pathSeparator}tool${Platform.pathSeparator}install.sh');
  final File updateScriptFile = File(
    '$repoRoot${Platform.pathSeparator}linux${Platform.pathSeparator}runner${Platform.pathSeparator}update.sh',
  );
  final String installScriptBash = _toBashPath(installScriptFile.path);
  final String updateScriptBash = _toBashPath(updateScriptFile.path);

  final String? bash = _findBashExecutable();

  ProcessResult runBash(
    String script, {
    String? stdinData,
    Map<String, String>? environment,
  }) {
    expect(bash, isNotNull, reason: '测试环境需要可用的 bash（Linux bash 或 Windows Git Bash）');
    final Map<String, String> env = <String, String>{
      // 禁用代理环境变量，防止本地测试受环境代理干扰。
      'http_proxy': '',
      'https_proxy': '',
      'HTTP_PROXY': '',
      'HTTPS_PROXY': '',
      'ALL_PROXY': '',
      'all_proxy': '',
      ...?environment,
    };
    if (stdinData == null) {
      return Process.runSync(
        bash!,
        <String>['-c', script],
        environment: env,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
    }
    // 将标准输入写入临时文件重定向，避免不同平台 Process.runSync 无 stdin 参数的问题。
    final Directory tmp = Directory.systemTemp.createTempSync('apex_bash_stdin_');
    try {
      final File inputFile = File('${tmp.path}${Platform.pathSeparator}stdin.txt')
        ..writeAsStringSync(stdinData, encoding: utf8);
      final String inputBash = _toBashPath(inputFile.path);
      return Process.runSync(
        bash!,
        <String>['-c', '($script) < ${_shellQuote(inputBash)}'],
        environment: env,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
    } finally {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    }
  }

  /// 创建不包含 python3 / python 的隔离 bin 目录，强制触发纯 awk 回退路径。
  Directory createNoPythonBinDir(Directory parent) {
    final Directory binDir = Directory('${parent.path}${Platform.pathSeparator}nopy_bin')
      ..createSync(recursive: true);
    final String binBash = _toBashPath(binDir.path);
    final ProcessResult res = runBash('''
set -eu
mkdir -p ${_shellQuote(binBash)}
for tool in awk tr grep sed cat head tail sort cut wc mktemp rm mv cp mkdir dirname basename chmod stat df readlink date sleep kill tar gzip sha256sum shasum; do
  if p="\$(command -v "\$tool" 2>/dev/null || true)"; then
    [ -n "\$p" ] || continue
    printf '#!/bin/sh\\nexec "%s" "\$@"\\n' "\$p" > ${_shellQuote(binBash)}/"\$tool"
    chmod +x ${_shellQuote(binBash)}/"\$tool"
  fi
done
''');
    expect(res.exitCode, 0, reason: '构造无 python3 的 PATH 目录失败: ${res.stderr}');
    return binDir;
  }

  /// 构造包含 python3 命令的 bin 目录前缀（Windows 下如只有 python 则包装成 python3）。
  String ensurePython3BinPrefix(Directory parent) {
    final ProcessResult check = runBash('command -v python3 >/dev/null 2>&1');
    if (check.exitCode == 0) {
      return '';
    }
    final Directory binDir = Directory('${parent.path}${Platform.pathSeparator}py3_bin')
      ..createSync(recursive: true);
    final String binBash = _toBashPath(binDir.path);
    final ProcessResult makeShim = runBash('''
set -eu
py="\$(command -v python 2>/dev/null || true)"
[ -n "\$py" ] || exit 1
"\$py" -c 'import sys; assert sys.version_info[0] == 3'
printf '#!/bin/sh\\nexec "%s" "\$@"\\n' "\$py" > ${_shellQuote(binBash)}/python3
chmod +x ${_shellQuote(binBash)}/python3
''');
    expect(makeShim.exitCode, 0, reason: '测试环境既无 python3 也无 python 3: ${makeShim.stderr}');
    return '$binBash:';
  }

  /// 用 tar 创建测试安装包（可定制是否包含 apexduanju、libopenhongguo.so 及版本号标记）。
  File createBundleTarball(
    Directory workDir,
    String fileName, {
    required String marker,
    bool includeBinary = true,
    bool includeSdkLib = true,
    bool includeUpdateScript = true,
    bool wrapInBundleDir = true,
  }) {
    final Directory srcRoot = Directory(
      '${workDir.path}${Platform.pathSeparator}src_${fileName.replaceAll('.', '_')}',
    )..createSync(recursive: true);
    final Directory contentDir = wrapInBundleDir
        ? (Directory('${srcRoot.path}${Platform.pathSeparator}bundle')..createSync(recursive: true))
        : srcRoot;

    if (includeBinary) {
      File('${contentDir.path}${Platform.pathSeparator}apexduanju')
          .writeAsStringSync('#!/usr/bin/env bash\necho "$marker"\n');
    }
    if (includeSdkLib) {
      Directory('${contentDir.path}${Platform.pathSeparator}lib').createSync(recursive: true);
      File('${contentDir.path}${Platform.pathSeparator}lib${Platform.pathSeparator}libopenhongguo.so')
          .writeAsStringSync('fake-so-$marker\n');
    }
    if (includeUpdateScript) {
      Directory('${contentDir.path}${Platform.pathSeparator}data').createSync(recursive: true);
      File('${contentDir.path}${Platform.pathSeparator}data${Platform.pathSeparator}update.sh')
          .writeAsStringSync('#!/usr/bin/env bash\nexit 0\n');
    }
    File('${contentDir.path}${Platform.pathSeparator}version.txt').writeAsStringSync('$marker\n');

    final File tarFile = File('${workDir.path}${Platform.pathSeparator}$fileName');
    final String tarBash = _toBashPath(tarFile.path);
    final String srcBash = _toBashPath(srcRoot.path);
    final String targetEntry = wrapInBundleDir ? 'bundle' : '.';
    final ProcessResult res = runBash(
      'set -eu; tar -czf ${_shellQuote(tarBash)} -C ${_shellQuote(srcBash)} ${_shellQuote(targetEntry)}',
    );
    expect(res.exitCode, 0, reason: '创建测试 tar.gz 失败: ${res.stderr}');
    return tarFile;
  }

  /// 初始化一个旧版本安装目录，包含 apexduanju、lib/libopenhongguo.so、version.txt="old"。
  Directory createExistingAppDir(Directory parent, {String name = 'apexduanju'}) {
    final Directory appDir = Directory('${parent.path}${Platform.pathSeparator}$name')
      ..createSync(recursive: true);
    File('${appDir.path}${Platform.pathSeparator}apexduanju')
        .writeAsStringSync('#!/usr/bin/env bash\necho old\n');
    Directory('${appDir.path}${Platform.pathSeparator}lib').createSync(recursive: true);
    File('${appDir.path}${Platform.pathSeparator}lib${Platform.pathSeparator}libopenhongguo.so')
        .writeAsStringSync('old-so\n');
    Directory('${appDir.path}${Platform.pathSeparator}data').createSync(recursive: true);
    File('${appDir.path}${Platform.pathSeparator}version.txt').writeAsStringSync('old\n');
    return appDir;
  }

  group('静态约束与文档链接', () {
    test('install.sh 与 update.sh 保持纯 LF 换行符（无 CR）', () {
      final List<int> installBytes = installScriptFile.readAsBytesSync();
      final List<int> updateBytes = updateScriptFile.readAsBytesSync();
      expect(installBytes.contains(0x0D), isFalse, reason: 'tool/install.sh 不应包含 CRLF');
      expect(updateBytes.contains(0x0D), isFalse, reason: 'linux/runner/update.sh 不应包含 CRLF');
    });

    test('install.sh 不再包含 404 的 ApexDrama-install.sh 链接，并指向 raw master 脚本', () {
      final String content = installScriptFile.readAsStringSync(encoding: utf8);
      expect(content.contains('ApexDrama-install.sh'), isFalse);
      expect(
        content.contains(
          'https://raw.githubusercontent.com/Sxuan-Coder/open-apex-drama/master/tool/install.sh',
        ),
        isTrue,
      );
    });

    test('两个脚本均通过 bash -n 语法检查', () {
      final ProcessResult r1 = runBash('bash -n ${_shellQuote(installScriptBash)}');
      expect(r1.exitCode, 0, reason: 'install.sh 语法错误: ${r1.stderr}');
      final ProcessResult r2 = runBash('bash -n ${_shellQuote(updateScriptBash)}');
      expect(r2.exitCode, 0, reason: 'update.sh 语法错误: ${r2.stderr}');
    });
  });

  group('tool/install.sh 清单解析（python3 与纯 awk 回退）', () {
    // 含多种缩进（2 空格、4 空格、混合缩进）、prerelease 嵌套高版本、空 notes、
    // 含转义引号与花括号的 notes、嵌套 downloads、非对象值等边界情况。
    const String trickyManifest = '''
{
    "prerelease": {
        "2.0.0": {
            "date": "2027-01-03",
            "notes": "更高版本预发布，不应被选中"
        },
        "1.14.0": {
          "date": "2027-01-02",
          "notes": "预发布版本"
        }
    },
  "1.9.2": {
    "date": "2026-12-15",
    "notes": "旧稳定版，含转义 \\"引号\\" 和 {花括号}"
  },
    "1.13.0": {
      "date": "2026-12-30",
      "downloads": {
        "linux-x64": "https://github.com/Sxuan-Coder/open-apex-drama/releases/download/v1.13.0/ApexDrama-1.13.0-linux-x64.tar.gz"
      },
      "notes": "## 稳定版\\n- 正常内容"
    },
  "1.15.0": {
    "date": "2027-01-05",
    "notes": "   \\n\\t  "
  },
  "1.16.0": {
    "date": "2027-01-06"
  },
  "9.9.9": "not-an-object"
}
''';

    const String minifiedManifest =
        '{"1.9.2":{"notes":"old"},"prerelease":{"1.14.0":{"notes":"pre"},"2.0.0":{"notes":"pre2"}},"1.13.0":{"notes":"stable"}}';

    test('python3 路径：严格解析顶层稳定版（跳过 prerelease 与空 notes），并兼容真实 updates.json', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_manifest_py3_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String pyPrefix = ensurePython3BinPrefix(tmp);

      final ProcessResult res1 = runBash(
        'set -eu; export PATH="$pyPrefix\$PATH"; command -v python3 >/dev/null; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: trickyManifest,
      );
      expect(res1.exitCode, 0, reason: res1.stderr as String);
      expect((res1.stdout as String).trim(), '1.13.0');

      final ProcessResult res2 = runBash(
        'set -eu; export PATH="$pyPrefix\$PATH"; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: minifiedManifest,
      );
      expect(res2.exitCode, 0, reason: res2.stderr as String);
      expect((res2.stdout as String).trim(), '1.13.0');

      final String realUpdates = File('$repoRoot${Platform.pathSeparator}updates.json')
          .readAsStringSync(encoding: utf8);
      final Map<String, dynamic> realJson = jsonDecode(realUpdates) as Map<String, dynamic>;
      final String expectedRealLatest = UpdateManifest.latest(realJson)!.version;
      final ProcessResult resReal = runBash(
        'set -eu; export PATH="$pyPrefix\$PATH"; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: realUpdates,
      );
      expect(resReal.exitCode, 0, reason: resReal.stderr as String);
      expect((resReal.stdout as String).trim(), expectedRealLatest);
    });

    test('无 python3 纯 awk 回退路径：严格解析顶层稳定版（跳过 prerelease 与空 notes），兼容不同缩进与真实 updates.json', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_manifest_awk_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final Directory noPyBin = createNoPythonBinDir(tmp);
      final String noPyPath = _toBashPath(noPyBin.path);

      final ProcessResult res1 = runBash(
        'set -eu; export PATH=${_shellQuote(noPyPath)}; '
        '! command -v python3 >/dev/null 2>&1; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: trickyManifest,
      );
      expect(res1.exitCode, 0, reason: res1.stderr as String);
      expect((res1.stdout as String).trim(), '1.13.0');

      final ProcessResult res2 = runBash(
        'set -eu; export PATH=${_shellQuote(noPyPath)}; '
        '! command -v python3 >/dev/null 2>&1; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: minifiedManifest,
      );
      expect(res2.exitCode, 0, reason: res2.stderr as String);
      expect((res2.stdout as String).trim(), '1.13.0');

      final String realUpdates = File('$repoRoot${Platform.pathSeparator}updates.json')
          .readAsStringSync(encoding: utf8);
      final Map<String, dynamic> realJson = jsonDecode(realUpdates) as Map<String, dynamic>;
      final String expectedRealLatest = UpdateManifest.latest(realJson)!.version;
      final ProcessResult resReal = runBash(
        'set -eu; export PATH=${_shellQuote(noPyPath)}; '
        '! command -v python3 >/dev/null 2>&1; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: realUpdates,
      );
      expect(resReal.exitCode, 0, reason: resReal.stderr as String);
      expect((resReal.stdout as String).trim(), expectedRealLatest);
    });

    test('仅含 prerelease 的清单在 python3 与 awk 路径下均返回非 0', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_manifest_only_pre_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String pyPrefix = ensurePython3BinPrefix(tmp);
      final Directory noPyBin = createNoPythonBinDir(tmp);
      final String noPyPath = _toBashPath(noPyBin.path);
      const String onlyPre = '{"prerelease":{"1.14.0":{"notes":"pre"}}}';

      final ProcessResult pyRes = runBash(
        'set -eu; export PATH="$pyPrefix\$PATH"; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: onlyPre,
      );
      expect(pyRes.exitCode, isNot(0));

      final ProcessResult awkRes = runBash(
        'set -eu; export PATH=${_shellQuote(noPyPath)}; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'parse_latest_version_from_manifest',
        stdinData: onlyPre,
      );
      expect(awkRes.exitCode, isNot(0));
    });

    test('GitHub Release API 的 tag_name 与资产 digest 解析（python3 与 awk 路径一致）', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_release_parse_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String pyPrefix = ensurePython3BinPrefix(tmp);
      final Directory noPyBin = createNoPythonBinDir(tmp);
      final String noPyPath = _toBashPath(noPyBin.path);

      const String expectedHex =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const String releaseJson = '''
{
  "tag_name": "v1.13.0",
  "author": { "login": "Sxuan-Coder", "tag_name": "fake" },
  "assets": [
    {
      "name": "ApexDrama-1.13.0-windows-x64.zip",
      "uploader": { "name": "ApexDrama-1.13.0-linux-x64.tar.gz" },
      "digest": "sha256:ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
    },
    {
      "name": "ApexDrama-1.13.0-linux-x64.tar.gz",
      "uploader": { "login": "github-actions", "name": "bot" },
      "digest": "sha256:0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
    }
  ]
}
''';

      for (final String pathExpr in <String>['"$pyPrefix\$PATH"', _shellQuote(noPyPath)]) {
        final ProcessResult tagRes = runBash(
          'set -eu; export PATH=$pathExpr; '
          'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
          'parse_tag_from_release',
          stdinData: releaseJson,
        );
        expect(tagRes.exitCode, 0, reason: tagRes.stderr as String);
        expect((tagRes.stdout as String).trim(), 'v1.13.0');

        final ProcessResult digestRes = runBash(
          'set -eu; export PATH=$pathExpr; '
          'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
          'parse_asset_digest_from_release "ApexDrama-1.13.0-linux-x64.tar.gz"',
          stdinData: releaseJson,
        );
        expect(digestRes.exitCode, 0, reason: digestRes.stderr as String);
        expect((digestRes.stdout as String).trim(), expectedHex);

        final ProcessResult missingRes = runBash(
          'set -eu; export PATH=$pathExpr; '
          'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
          'parse_asset_digest_from_release "ApexDrama-9.9.9-linux-x64.tar.gz"',
          stdinData: releaseJson,
        );
        expect(missingRes.exitCode, isNot(0));
      }
    });
  });

  group('tool/install.sh SHA-256 校验与镜像一致性', () {
    test('有可信 digest 时：正确 digest 通过，首个镜像不匹配则跳过并采纳匹配镜像', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_sha_ok_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final File goodPkg = createBundleTarball(tmp, 'good.tar.gz', marker: 'good-1.13.0');
      final File badPkg = createBundleTarball(tmp, 'bad.tar.gz', marker: 'tampered-1.13.0');
      final String goodSha = _sha256OfFile(goodPkg);
      final File destFile = File('${tmp.path}${Platform.pathSeparator}out.tar.gz');

      final ProcessResult res = runBash('''
set -eu
APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}
tarball_candidates() {
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(badPkg.path))}
  printf '%s\\t%s\\n' "xget" ${_shellQuote(_toBashPath(goodPkg.path))}
}
fetch_url() {
  cp "\$1" "\$2"
}
download_and_verify_tarball "1.13.0" ${_shellQuote(_toBashPath(destFile.path))} ${_shellQuote(goodSha)}
''');
      expect(res.exitCode, 0, reason: 'stdout=${res.stdout}\nstderr=${res.stderr}');
      expect(destFile.existsSync(), isTrue);
      expect(_sha256OfFile(destFile), goodSha);
    });

    test('有可信 digest 时：全部镜像均不匹配则失败并清理目标文件与临时目录', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_sha_bad_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final File pkg = createBundleTarball(tmp, 'pkg.tar.gz', marker: 'wrong-content');
      final Directory outDir = Directory('${tmp.path}${Platform.pathSeparator}out')..createSync();
      final File destFile = File('${outDir.path}${Platform.pathSeparator}out.tar.gz');
      const String wrongSha =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

      final ProcessResult res = runBash('''
set -eu
APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}
tarball_candidates() {
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(pkg.path))}
  printf '%s\\t%s\\n' "xget" ${_shellQuote(_toBashPath(pkg.path))}
}
fetch_url() {
  cp "\$1" "\$2"
}
download_and_verify_tarball "1.13.0" ${_shellQuote(_toBashPath(destFile.path))} ${_shellQuote(wrongSha)}
''');
      expect(res.exitCode, isNot(0));
      expect(destFile.existsSync(), isFalse);
      expect(outDir.listSync(), isEmpty, reason: '失败后不应残留 .apexduanju-dl.* 临时目录');
    });

    test('无 digest 时：两家独立镜像返回相同 SHA-256 则通过', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_consensus_ok_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final File pkgA = createBundleTarball(tmp, 'pkg_a.tar.gz', marker: 'mirror-same');
      final File pkgB = File('${tmp.path}${Platform.pathSeparator}pkg_b.tar.gz')
        ..writeAsBytesSync(pkgA.readAsBytesSync());
      final File destFile = File('${tmp.path}${Platform.pathSeparator}out.tar.gz');

      final ProcessResult res = runBash('''
set -eu
APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}
tarball_candidates() {
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(pkgA.path))}
  printf '%s\\t%s\\n' "xget" ${_shellQuote(_toBashPath(pkgB.path))}
}
fetch_url() {
  cp "\$1" "\$2"
}
download_and_verify_tarball "1.13.0" ${_shellQuote(_toBashPath(destFile.path))} ""
''');
      expect(res.exitCode, 0, reason: 'stdout=${res.stdout}\nstderr=${res.stderr}');
      expect(destFile.existsSync(), isTrue);
      expect(_sha256OfFile(destFile), _sha256OfFile(pkgA));
    });

    test('无 digest 时：两家镜像不一致或仅一家独立镜像可用均拒绝安装并清理临时文件', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_consensus_fail_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final File pkg1 = createBundleTarball(tmp, 'pkg1.tar.gz', marker: 'mirror-1');
      final File pkg2 = createBundleTarball(tmp, 'pkg2.tar.gz', marker: 'mirror-2');
      final Directory outDir = Directory('${tmp.path}${Platform.pathSeparator}out')..createSync();
      final File destFile = File('${outDir.path}${Platform.pathSeparator}out.tar.gz');

      // 场景 1：两家独立镜像内容不一致。
      final ProcessResult mismatchRes = runBash('''
set -eu
APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}
tarball_candidates() {
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(pkg1.path))}
  printf '%s\\t%s\\n' "ghfast" ${_shellQuote(_toBashPath(pkg2.path))}
}
fetch_url() {
  cp "\$1" "\$2"
}
download_and_verify_tarball "1.13.0" ${_shellQuote(_toBashPath(destFile.path))} ""
''');
      expect(mismatchRes.exitCode, isNot(0));
      expect(destFile.existsSync(), isFalse);
      expect(outDir.listSync(), isEmpty);
      expect(mismatchRes.stderr as String, contains('APEX_SHA256'));

      // 场景 2：同一来源重复两次不算“两家独立镜像”。
      final ProcessResult singleOpRes = runBash('''
set -eu
APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}
tarball_candidates() {
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(pkg1.path))}
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(pkg1.path))}
}
fetch_url() {
  cp "\$1" "\$2"
}
download_and_verify_tarball "1.13.0" ${_shellQuote(_toBashPath(destFile.path))} ""
''');
      expect(singleOpRes.exitCode, isNot(0));
      expect(destFile.existsSync(), isFalse);
      expect(outDir.listSync(), isEmpty);

      // 场景 3：无期望摘要且 sha256sum 返回非零时（即使在 || 关闭 set -e 下），
      // 绝不能把两个空摘要误判为“双来源一致”而放行未校验的包。
      final Directory failingShaBin = Directory('${tmp.path}${Platform.pathSeparator}fail_sha_bin')
        ..createSync(recursive: true);
      final String failingShaBinBash = _toBashPath(failingShaBin.path);
      final ProcessResult prepFailSha = runBash('''
set -eu
cat > ${_shellQuote(failingShaBinBash)}/sha256sum <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x ${_shellQuote(failingShaBinBash)}/sha256sum
''');
      expect(prepFailSha.exitCode, 0, reason: '构造失败 sha256sum 替身失败: ${prepFailSha.stderr}');

      final ProcessResult failShaRes = runBash('''
set -eu
export PATH=${_shellQuote(failingShaBinBash)}:"\$PATH"
APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}
tarball_candidates() {
  printf '%s\\t%s\\n' "gh-proxy" ${_shellQuote(_toBashPath(pkg1.path))}
  printf '%s\\t%s\\n' "xget" ${_shellQuote(_toBashPath(pkg2.path))}
}
fetch_url() {
  cp "\$1" "\$2"
}
if download_and_verify_tarball "1.13.0" ${_shellQuote(_toBashPath(destFile.path))} ""; then
  exit 0
else
  exit 1
fi
''');
      expect(failShaRes.exitCode, isNot(0), reason: '摘要计算失败时绝不能放行候选包');
      expect(destFile.existsSync(), isFalse);
      expect(outDir.listSync(), isEmpty);
    });

    test('APEX_TARBALL + APEX_SHA256 端到端校验通过与失败', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_offline_sha_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final File pkg = createBundleTarball(
        tmp,
        'ApexDrama-1.13.0-linux-x64.tar.gz',
        marker: 'offline-1.13.0',
      );
      final String validSha = _sha256OfFile(pkg);
      final Directory fakeHome = Directory('${tmp.path}${Platform.pathSeparator}home')..createSync();
      final Directory prefixDir = Directory('${tmp.path}${Platform.pathSeparator}opt${Platform.pathSeparator}apexduanju');

      // 前置返回 x86_64 的 uname 替身，保证 Apple Silicon / ARM Linux 宿主也能跑通安装端到端测试。
      final Directory fakeUnameBin = Directory('${tmp.path}${Platform.pathSeparator}uname_x64_bin')
        ..createSync(recursive: true);
      final String fakeUnameBinBash = _toBashPath(fakeUnameBin.path);
      final ProcessResult prepUname = runBash('''
set -eu
real_uname="\$(command -v uname)"
cat > ${_shellQuote(fakeUnameBinBash)}/uname <<EOF
#!/bin/sh
if [ "\\\${1:-}" = "-m" ]; then
  echo x86_64
  exit 0
fi
exec "\$real_uname" "\\\$@"
EOF
chmod +x ${_shellQuote(fakeUnameBinBash)}/uname
''');
      expect(prepUname.exitCode, 0, reason: '构造 uname 替身失败: ${prepUname.stderr}');

      // 1) 正确 APEX_SHA256（带大写与 sha256: 前缀）应安装成功。
      final ProcessResult okRes = runBash(
        'export PATH=${_shellQuote(fakeUnameBinBash)}:"\$PATH"; bash ${_shellQuote(installScriptBash)}',
        environment: <String, String>{
          'HOME': _toBashPath(fakeHome.path),
          'XDG_DATA_HOME': _toBashPath('${fakeHome.path}${Platform.pathSeparator}share'),
          'APEX_PREFIX': _toBashPath(prefixDir.path),
          'APEX_TARBALL': _toBashPath(pkg.path),
          'APEX_SHA256': 'SHA256:${validSha.toUpperCase()}',
        },
      );
      expect(okRes.exitCode, 0, reason: 'stdout=${okRes.stdout}\nstderr=${okRes.stderr}');
      expect(
        File('${prefixDir.path}${Platform.pathSeparator}version.txt').readAsStringSync().trim(),
        'offline-1.13.0',
      );

      // 2) 错误 APEX_SHA256 应拒绝升级，保持已安装版本完好且不删本地包。
      final File pkg2 = createBundleTarball(
        tmp,
        'ApexDrama-1.14.0-linux-x64.tar.gz',
        marker: 'offline-1.14.0',
      );
      final ProcessResult badRes = runBash(
        'export PATH=${_shellQuote(fakeUnameBinBash)}:"\$PATH"; bash ${_shellQuote(installScriptBash)}',
        environment: <String, String>{
          'HOME': _toBashPath(fakeHome.path),
          'XDG_DATA_HOME': _toBashPath('${fakeHome.path}${Platform.pathSeparator}share'),
          'APEX_PREFIX': _toBashPath(prefixDir.path),
          'APEX_TARBALL': _toBashPath(pkg2.path),
          'APEX_SHA256': '0000000000000000000000000000000000000000000000000000000000000000',
        },
      );
      expect(badRes.exitCode, isNot(0));
      expect(badRes.stderr as String, contains('SHA-256'));
      expect(
        File('${prefixDir.path}${Platform.pathSeparator}version.txt').readAsStringSync().trim(),
        'offline-1.13.0',
      );
      expect(pkg2.existsSync(), isTrue, reason: '离线失败不应误删用户传入的本地安装包');

      // 3) 模拟 curl ... | bash（通过 stdin 管道执行脚本），验证 set -eu 守卫兼容。
      final Directory pipePrefix = Directory(
        '${tmp.path}${Platform.pathSeparator}opt${Platform.pathSeparator}pipe_install',
      );
      final ProcessResult pipeRes = runBash(
        'export PATH=${_shellQuote(fakeUnameBinBash)}:"\$PATH"; bash < ${_shellQuote(installScriptBash)}',
        environment: <String, String>{
          'HOME': _toBashPath(fakeHome.path),
          'XDG_DATA_HOME': _toBashPath('${fakeHome.path}${Platform.pathSeparator}share'),
          'APEX_PREFIX': _toBashPath(pipePrefix.path),
          'APEX_TARBALL': _toBashPath(pkg.path),
          'APEX_SHA256': validSha,
        },
      );
      expect(pipeRes.exitCode, 0, reason: '管道执行失败: ${pipeRes.stderr}');
      expect(
        File('${pipePrefix.path}${Platform.pathSeparator}version.txt').readAsStringSync().trim(),
        'offline-1.13.0',
      );
    });

    test('compute_sha256 支持 shasum -a 256 回退，两者皆缺时报错退出', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_sha_tool_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final File sample = File('${tmp.path}${Platform.pathSeparator}sample.bin')
        ..writeAsStringSync('apex-sha256-sample');
      final String expected = _sha256OfFile(sample);

      // 1) 无 sha256sum 时回退到 shasum -a 256。
      final Directory shasumOnlyBin = createNoPythonBinDir(tmp);
      final File sha256Wrapper = File('${shasumOnlyBin.path}${Platform.pathSeparator}sha256sum');
      if (sha256Wrapper.existsSync()) {
        sha256Wrapper.deleteSync();
      }
      final File shasumWrapper = File('${shasumOnlyBin.path}${Platform.pathSeparator}shasum');
      shasumWrapper.writeAsStringSync('#!/bin/sh\necho "$expected  \$3"\n');
      final String binBash = _toBashPath(shasumOnlyBin.path);
      final ProcessResult chmodRes = runBash('chmod +x ${_shellQuote('$binBash/shasum')}');
      expect(chmodRes.exitCode, 0);

      final ProcessResult shasumRes = runBash(
        'set -eu; export PATH=${_shellQuote(binBash)}; '
        '! command -v sha256sum >/dev/null 2>&1; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'compute_sha256 ${_shellQuote(_toBashPath(sample.path))}',
      );
      expect(shasumRes.exitCode, 0, reason: shasumRes.stderr as String);
      expect((shasumRes.stdout as String).trim(), expected);

      // 2) sha256sum 与 shasum 都缺失时报错退出。
      shasumWrapper.deleteSync();
      final ProcessResult missingRes = runBash(
        'set -eu; export PATH=${_shellQuote(binBash)}; '
        'APEX_INSTALL_SOURCE_ONLY=1 source ${_shellQuote(installScriptBash)}; '
        'compute_sha256 ${_shellQuote(_toBashPath(sample.path))}',
      );
      expect(missingRes.exitCode, isNot(0));
      expect(missingRes.stderr as String, contains('sha256sum'));
    });
  });

  group('linux/runner/update.sh 残包清理、环境检查与正常替换', () {
    void assertEarlyFailureCleansStaged({
      required String caseName,
      required void Function(Directory tmp, File stagedTarball) prepareStaged,
      Map<String, String> extraEnv = const <String, String>{},
    }) {
      test('早期失败（$caseName）：退出非 0、旧版本完好、清理 apexduanju.update.tar.gz 残包', () {
        final Directory tmp = Directory.systemTemp.createTempSync('apex_upd_fail_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        final Directory appDir = createExistingAppDir(tmp);
        final File staged = File('${appDir.path}${Platform.pathSeparator}apexduanju.update.tar.gz');
        prepareStaged(tmp, staged);
        expect(staged.existsSync(), isTrue);

        final ProcessResult res = runBash(
          'bash ${_shellQuote(updateScriptBash)} '
          '${_shellQuote(_toBashPath(staged.path))} '
          '${_shellQuote(_toBashPath(appDir.path))}',
          environment: <String, String>{
            'RELAUNCH': '0',
            'APEX_UPDATE_LOG': _toBashPath('${tmp.path}${Platform.pathSeparator}update.log'),
            ...extraEnv,
          },
        );
        expect(res.exitCode, isNot(0), reason: '[$caseName] 预期失败，但返回 0: ${res.stdout}');
        expect(
          File('${appDir.path}${Platform.pathSeparator}version.txt').readAsStringSync().trim(),
          'old',
          reason: '[$caseName] 旧版本应保持原样',
        );
        expect(
          staged.existsSync(),
          isFalse,
          reason: '[$caseName] 残包 apexduanju.update.tar.gz 应被清理',
        );
        final List<String> leftovers = tmp
            .listSync()
            .map((FileSystemEntity e) => e.uri.pathSegments.where((String s) => s.isNotEmpty).last)
            .where((String name) => name.contains('.new.') || name.contains('.bak.'))
            .toList();
        expect(leftovers, isEmpty, reason: '[$caseName] 不应残留暂存或备份目录: $leftovers');
      });
    }

    assertEarlyFailureCleansStaged(
      caseName: '损坏的 tar.gz 包',
      prepareStaged: (_, File staged) {
        staged.writeAsStringSync('not-a-valid-gzip-archive');
      },
    );

    assertEarlyFailureCleansStaged(
      caseName: '空包（0 字节）',
      prepareStaged: (_, File staged) {
        staged.writeAsBytesSync(<int>[]);
      },
    );

    assertEarlyFailureCleansStaged(
      caseName: '缺 apexduanju 可执行文件',
      prepareStaged: (Directory tmp, File staged) {
        final File pkg = createBundleTarball(
          tmp,
          'no_bin.tar.gz',
          marker: 'bad',
          includeBinary: false,
        );
        pkg.copySync(staged.path);
      },
    );

    assertEarlyFailureCleansStaged(
      caseName: '缺 lib/libopenhongguo.so',
      prepareStaged: (Directory tmp, File staged) {
        final File pkg = createBundleTarball(
          tmp,
          'no_so.tar.gz',
          marker: 'bad',
          includeSdkLib: false,
        );
        pkg.copySync(staged.path);
      },
    );

    assertEarlyFailureCleansStaged(
      caseName: 'APPIMAGE 打包环境',
      prepareStaged: (Directory tmp, File staged) {
        final File pkg = createBundleTarball(tmp, 'valid_appimage.tar.gz', marker: 'new');
        pkg.copySync(staged.path);
      },
      extraEnv: const <String, String>{'APPIMAGE': '/tmp/ApexDrama.AppImage'},
    );

    assertEarlyFailureCleansStaged(
      caseName: 'FLATPAK_ID 打包环境',
      prepareStaged: (Directory tmp, File staged) {
        final File pkg = createBundleTarball(tmp, 'valid_flatpak.tar.gz', marker: 'new');
        pkg.copySync(staged.path);
      },
      extraEnv: const <String, String>{'FLATPAK_ID': 'com.apex.ApexDrama'},
    );

    assertEarlyFailureCleansStaged(
      caseName: 'SNAP 打包环境',
      prepareStaged: (Directory tmp, File staged) {
        final File pkg = createBundleTarball(tmp, 'valid_snap.tar.gz', marker: 'new');
        pkg.copySync(staged.path);
      },
      extraEnv: const <String, String>{'SNAP': '/snap/apexduanju/1'},
    );

    test('外部路径（非 <APP_DIR>/apexduanju.update.tar.gz）的 tarball 失败时不会被误删', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_upd_ext_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final Directory appDir = createExistingAppDir(tmp);
      final Directory extDir = Directory('${tmp.path}${Platform.pathSeparator}external')..createSync();
      final File extTar1 = File('${extDir.path}${Platform.pathSeparator}manual.tar.gz')
        ..writeAsStringSync('corrupted-manual');
      final File extTar2 = File('${extDir.path}${Platform.pathSeparator}apexduanju.update.tar.gz')
        ..writeAsStringSync('corrupted-same-basename-outside-appdir');

      for (final File externalFile in <File>[extTar1, extTar2]) {
        final ProcessResult res = runBash(
          'bash ${_shellQuote(updateScriptBash)} '
          '${_shellQuote(_toBashPath(externalFile.path))} '
          '${_shellQuote(_toBashPath(appDir.path))}',
          environment: <String, String>{
            'RELAUNCH': '0',
            'APEX_UPDATE_LOG': _toBashPath('${tmp.path}${Platform.pathSeparator}update.log'),
          },
        );
        expect(res.exitCode, isNot(0));
        expect(
          externalFile.existsSync(),
          isTrue,
          reason: '外部文件 ${externalFile.path} 不应被 cleanup 误删',
        );
        expect(
          File('${appDir.path}${Platform.pathSeparator}version.txt').readAsStringSync().trim(),
          'old',
        );
      }
    });

    test('正常替换路径成功（RELAUNCH=0）：新版本就位且无残包或临时目录残留', () {
      final Directory tmp = Directory.systemTemp.createTempSync('apex_upd_ok_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final Directory appDir = createExistingAppDir(tmp);
      final File validPkg = createBundleTarball(tmp, 'valid_new.tar.gz', marker: 'new-1.14.0');
      final File staged = File('${appDir.path}${Platform.pathSeparator}apexduanju.update.tar.gz');
      validPkg.copySync(staged.path);

      final ProcessResult res = runBash(
        'bash ${_shellQuote(updateScriptBash)} '
        '${_shellQuote(_toBashPath(staged.path))} '
        '${_shellQuote(_toBashPath(appDir.path))}',
        environment: <String, String>{
          'RELAUNCH': '0',
          'APEX_UPDATE_LOG': _toBashPath('${tmp.path}${Platform.pathSeparator}update.log'),
        },
      );
      expect(res.exitCode, 0, reason: 'stdout=${res.stdout}\nstderr=${res.stderr}');
      expect(
        File('${appDir.path}${Platform.pathSeparator}version.txt').readAsStringSync().trim(),
        'new-1.14.0',
      );
      expect(staged.existsSync(), isFalse);
      final List<String> leftovers = tmp
          .listSync()
          .map((FileSystemEntity e) => e.uri.pathSegments.where((String s) => s.isNotEmpty).last)
          .where((String name) => name.contains('.new.') || name.contains('.bak.'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
