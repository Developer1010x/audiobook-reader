import 'dart:convert';
import 'dart:io';

/// A version as three numbers. Anything else, such as `macos-v1.1.0`, is not
/// one, so it can never be offered as an update.
class Version implements Comparable<Version> {
  const Version(this.major, this.minor, this.patch);

  final int major, minor, patch;

  static Version? parse(String text) {
    final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$').firstMatch(text.trim());
    if (m == null) return null;
    return Version(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  @override
  int compareTo(Version o) => major != o.major
      ? major - o.major
      : minor != o.minor
          ? minor - o.minor
          : patch - o.patch;

  bool operator >(Version o) => compareTo(o) > 0;

  @override
  String toString() => '$major.$minor.$patch';
}

/// The downloads a release offers this kind of install.
enum InstallKind {
  macApp,
  windowsFolder,
  appImage,
  linuxFolder,
  debian;

  /// How this copy was installed, from where it runs.
  static InstallKind? current(
      {String? os, String? executable, Map<String, String>? env}) {
    os ??= Platform.operatingSystem;
    executable ??= Platform.resolvedExecutable;
    env ??= Platform.environment;
    switch (os) {
      case 'macos':
        return executable.contains('.app/Contents/MacOS/')
            ? InstallKind.macApp
            : null;
      case 'windows':
        return InstallKind.windowsFolder;
      case 'linux':
        if ((env['APPIMAGE'] ?? '').isNotEmpty) return InstallKind.appImage;
        if (executable.startsWith('/opt/audiobook-reader/')) {
          return InstallKind.debian;
        }
        return InstallKind.linuxFolder;
    }
    return null;
  }

  /// The file in a release that updates this kind of install.
  bool wants(String asset) => switch (this) {
        InstallKind.macApp => asset.endsWith('-macos.dmg'),
        InstallKind.windowsFolder => asset.endsWith('-windows-x64.zip'),
        InstallKind.appImage => asset.endsWith('-x86_64.AppImage'),
        InstallKind.linuxFolder => asset.endsWith('-linux-x64.tar.gz'),
        InstallKind.debian => asset.endsWith('_amd64.deb'),
      };
}

/// One published release, as GitHub describes it.
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.notes,
    required this.page,
    required this.assets,
  });

  final Version version;
  final String notes;
  final String page;

  /// File name to download address.
  final Map<String, String> assets;

  /// Null for anything that is not a plain published release.
  static ReleaseInfo? fromJson(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final version = Version.parse('${json['tag_name'] ?? ''}');
    if (version == null) return null;
    final assets = <String, String>{};
    for (final a in json['assets'] as List? ?? const []) {
      if (a is Map && a['name'] is String && a['browser_download_url'] is String) {
        final url = a['browser_download_url'] as String;
        // Only from where the release itself lives.
        if (Uri.tryParse(url)?.host == 'github.com') {
          assets[a['name'] as String] = url;
        }
      }
    }
    return ReleaseInfo(
      version: version,
      notes: '${json['body'] ?? ''}',
      page: '${json['html_url'] ?? ''}',
      assets: assets,
    );
  }

  /// The download for [kind], or null when this release has none.
  MapEntry<String, String>? assetFor(InstallKind kind) {
    for (final a in assets.entries) {
      if (kind.wants(a.key)) return a;
    }
    return null;
  }

  String? get checksumsUrl => assets['SHA256SUMS.txt'];
}

/// The SHA-256 for [file] in a `sha256sum`-style list, lower case.
String? expectedSha256(String sums, String file) {
  for (final line in const LineSplitter().convert(sums)) {
    final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line.trim());
    if (m != null && m[2]!.trim() == file) return m[1]!.toLowerCase();
  }
  return null;
}
