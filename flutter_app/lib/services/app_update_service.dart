import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

class AppVersionInfo {
  final String versionName;
  final int? buildNumber;
  final String packageName;

  const AppVersionInfo({
    required this.versionName,
    this.buildNumber,
    this.packageName = 'com.campusstay.app',
  });

  String get displayLabel =>
      buildNumber != null ? 'v$versionName (Build $buildNumber)' : 'v$versionName';

  @override
  bool operator ==(Object other) {
    return other is AppVersionInfo &&
        other.versionName == versionName &&
        other.buildNumber == buildNumber &&
        other.packageName == packageName;
  }

  @override
  int get hashCode => Object.hash(versionName, buildNumber, packageName);
}

class ReleaseMetadata {
  final String applicationId;
  final String versionName;
  final int versionCode;
  final String? tagName;
  final String? apkFileName;

  const ReleaseMetadata({
    required this.applicationId,
    required this.versionName,
    required this.versionCode,
    this.tagName,
    this.apkFileName,
  });

  AppVersionInfo toVersionInfo() => AppVersionInfo(
        versionName: versionName,
        buildNumber: versionCode,
        packageName: applicationId,
      );
}

class GitHubReleaseInfo {
  final String tagName;
  final String releaseName;
  final AppVersionInfo versionInfo;
  final String releaseNotes;
  final DateTime? publishedAt;
  final String releasePageUrl;
  final String apkDownloadUrl;
  final String apkFileName;
  final String? checksumsUrl;
  final String? metadataUrl;
  final bool isDraft;
  final bool isPrerelease;

  const GitHubReleaseInfo({
    required this.tagName,
    required this.releaseName,
    required this.versionInfo,
    required this.releaseNotes,
    required this.publishedAt,
    required this.releasePageUrl,
    required this.apkDownloadUrl,
    required this.apkFileName,
    this.checksumsUrl,
    this.metadataUrl,
    this.isDraft = false,
    this.isPrerelease = false,
  });

  GitHubReleaseInfo copyWith({AppVersionInfo? versionInfo}) {
    return GitHubReleaseInfo(
      tagName: tagName,
      releaseName: releaseName,
      versionInfo: versionInfo ?? this.versionInfo,
      releaseNotes: releaseNotes,
      publishedAt: publishedAt,
      releasePageUrl: releasePageUrl,
      apkDownloadUrl: apkDownloadUrl,
      apkFileName: apkFileName,
      checksumsUrl: checksumsUrl,
      metadataUrl: metadataUrl,
      isDraft: isDraft,
      isPrerelease: isPrerelease,
    );
  }
}

enum UpdateCheckStatus {
  upToDate,
  updateAvailable,
  noReleaseFound,
  rateLimited,
  networkError,
  invalidMetadata,
}

class UpdateCheckResult {
  final UpdateCheckStatus status;
  final AppVersionInfo installedVersion;
  final GitHubReleaseInfo? latestRelease;
  final String? expectedSha256;
  final String message;
  final DateTime checkedAt;

  const UpdateCheckResult({
    required this.status,
    required this.installedVersion,
    required this.message,
    required this.checkedAt,
    this.latestRelease,
    this.expectedSha256,
  });

  bool get hasUpdate => status == UpdateCheckStatus.updateAvailable;
  bool get isError =>
      status == UpdateCheckStatus.rateLimited ||
      status == UpdateCheckStatus.networkError ||
      status == UpdateCheckStatus.invalidMetadata;
}

typedef InstalledAppInfoLoader = Future<AppVersionInfo> Function();
typedef ExternalUrlOpener = Future<bool> Function(Uri uri);

class AppUpdateService {
  static const String repoOwner = 'bharath0990';
  static const String repoName = 'Campus_Stay';
  static const String officialPackageId = 'com.campusstay.app';
  static const String latestReleaseEndpoint =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
  static const String officialReleasesPage =
      'https://github.com/$repoOwner/$repoName/releases';
  static const String officialLatestReleasePage =
      'https://github.com/$repoOwner/$repoName/releases/latest';

  static const AppVersionInfo fallbackInstalledVersion = AppVersionInfo(
    versionName: '1.0.0',
    buildNumber: 1,
    packageName: officialPackageId,
  );

  static const MethodChannel _appInfoChannel = MethodChannel('com.campusstay.app/app_info');

  final http.Client _httpClient;
  final InstalledAppInfoLoader _installedAppInfoLoader;
  final ExternalUrlOpener _urlOpener;
  final Duration _requestTimeout;

  bool _startupCheckAttempted = false;
  bool _startupDialogShown = false;
  UpdateCheckResult? _lastResult;

  AppUpdateService({
    http.Client? httpClient,
    InstalledAppInfoLoader? installedAppInfoLoader,
    ExternalUrlOpener? urlOpener,
    Duration requestTimeout = const Duration(seconds: 10),
  })  : _httpClient = httpClient ?? http.Client(),
        _installedAppInfoLoader = installedAppInfoLoader ?? _defaultLoadInstalledVersion,
        _urlOpener = urlOpener ?? _defaultOpenExternalUrl,
        _requestTimeout = requestTimeout;

  UpdateCheckResult? get lastResult => _lastResult;
  bool get hasAttemptedStartupCheck => _startupCheckAttempted;
  bool get hasShownStartupDialog => _startupDialogShown;

  void markStartupDialogShown() {
    _startupDialogShown = true;
  }

  static Future<AppVersionInfo> _defaultLoadInstalledVersion() async {
    try {
      final dynamic raw = await _appInfoChannel.invokeMethod<dynamic>('getAppVersionInfo');
      if (raw is Map) {
        final rawName = (raw['versionName'] as String?)?.trim() ?? '';
        final rawCode = raw['versionCode'];
        final rawPkg = (raw['packageName'] as String?)?.trim() ?? officialPackageId;

        final parsedName = _stripLeadingV(rawName.split('+').first);
        int? buildNumber;
        if (rawCode is int) {
          buildNumber = rawCode;
        } else if (rawCode is num) {
          buildNumber = rawCode.toInt();
        } else if (rawCode is String) {
          buildNumber = int.tryParse(rawCode.trim());
        }

        if (parsedName.isNotEmpty) {
          return AppVersionInfo(
            versionName: parsedName,
            buildNumber: buildNumber ?? fallbackInstalledVersion.buildNumber,
            packageName: rawPkg.isEmpty ? officialPackageId : rawPkg,
          );
        }
      }
    } catch (_) {
      // Fallback safely when running in unit tests or unsupported platforms.
    }
    return fallbackInstalledVersion;
  }

  static Future<bool> _defaultOpenExternalUrl(Uri uri) async {
    if (!isTrustedReleasePageUrl(uri.toString()) &&
        !isTrustedApkAssetUrl(uri.toString())) {
      return false;
    }
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<AppVersionInfo> getInstalledVersion() => _installedAppInfoLoader();

  Future<UpdateCheckResult> checkForUpdates({bool isStartupCheck = false}) async {
    if (isStartupCheck) {
      _startupCheckAttempted = true;
    }

    final checkedAt = DateTime.now();
    final installed = await getInstalledVersion();
    final endpointUri = Uri.parse(latestReleaseEndpoint);

    if (endpointUri.scheme != 'https') {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.invalidMetadata,
        installedVersion: installed,
        message: 'Update check blocked: endpoint must use HTTPS.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    http.Response response;
    try {
      response = await _httpClient.get(
        endpointUri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'User-Agent': 'CampusStay-Android',
        },
      ).timeout(_requestTimeout);
    } on TimeoutException {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        installedVersion: installed,
        message: 'Update check timed out. Please check your internet connection.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    } on SocketException {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        installedVersion: installed,
        message: 'No internet connection. Unable to reach GitHub Releases.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    } on http.ClientException {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        installedVersion: installed,
        message: 'Network error while checking for updates.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    } catch (_) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        installedVersion: installed,
        message: 'Unable to check for updates right now.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    if (response.statusCode == 404) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.noReleaseFound,
        installedVersion: installed,
        message: 'No published Android releases are available yet.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    final rateLimitRemaining = response.headers['x-ratelimit-remaining'];
    if (response.statusCode == 429 ||
        (response.statusCode == 403 && rateLimitRemaining == '0')) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.rateLimited,
        installedVersion: installed,
        message: 'GitHub API rate limit reached. Please try again later or open the official Releases page.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    if (response.statusCode != 200) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.networkError,
        installedVersion: installed,
        message: 'GitHub Releases returned HTTP ${response.statusCode}.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.invalidMetadata,
        installedVersion: installed,
        message: 'Received malformed release metadata from GitHub.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    if (decoded is! Map<String, dynamic>) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.invalidMetadata,
        installedVersion: installed,
        message: 'Unexpected release metadata structure from GitHub.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    final isDraft = decoded['draft'] == true;
    final isPrerelease = decoded['prerelease'] == true;
    if (isDraft || isPrerelease) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        installedVersion: installed,
        message: 'You are on the latest stable version (${installed.displayLabel}).',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    final parsedRelease = parseReleaseJson(decoded);
    if (parsedRelease == null) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.invalidMetadata,
        installedVersion: installed,
        message: 'Latest release is missing valid APK metadata or official repository URLs.',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    var effectiveRelease = parsedRelease;

    if (parsedRelease.metadataUrl != null) {
      final metaFetch = await _fetchAndValidateReleaseMetadata(
        parsedRelease.metadataUrl!,
        expectedApplicationId: installed.packageName,
        expectedTagName: parsedRelease.tagName,
        expectedApkFileName: parsedRelease.apkFileName,
        bodyVersionCode: parsedRelease.versionInfo.buildNumber,
      );
      if (metaFetch.errorStatus != null) {
        final result = UpdateCheckResult(
          status: metaFetch.errorStatus!,
          installedVersion: installed,
          message: metaFetch.errorMessage!,
          checkedAt: checkedAt,
        );
        _lastResult = result;
        return result;
      }
      effectiveRelease = parsedRelease.copyWith(
        versionInfo: metaFetch.metadata!.toVersionInfo(),
      );
    }

    final installedCore = _parseCoreSemver(installed.versionName);
    final remoteCore = _parseCoreSemver(effectiveRelease.versionInfo.versionName);
    if (installedCore != null &&
        remoteCore != null &&
        installed.buildNumber != null &&
        effectiveRelease.versionInfo.buildNumber != null) {
      final semverOrder = _compareCoreLists(installedCore, remoteCore);
      if (semverOrder > 0 &&
          effectiveRelease.versionInfo.buildNumber! <= installed.buildNumber!) {
        final result = UpdateCheckResult(
          status: UpdateCheckStatus.invalidMetadata,
          installedVersion: installed,
          message:
              'Published release versionCode (${effectiveRelease.versionInfo.buildNumber}) is not newer than installed build (${installed.buildNumber}).',
          checkedAt: checkedAt,
        );
        _lastResult = result;
        return result;
      }
    }

    final newer = isRemoteVersionNewer(installed, effectiveRelease.versionInfo);
    if (!newer) {
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.upToDate,
        installedVersion: installed,
        latestRelease: effectiveRelease,
        message: 'CampusStay is up to date (${installed.displayLabel}).',
        checkedAt: checkedAt,
      );
      _lastResult = result;
      return result;
    }

    String? expectedSha;
    if (effectiveRelease.checksumsUrl != null) {
      expectedSha = await fetchExpectedApkSha256(
        effectiveRelease.checksumsUrl!,
        effectiveRelease.apkFileName,
      );
    }

    final result = UpdateCheckResult(
      status: UpdateCheckStatus.updateAvailable,
      installedVersion: installed,
      latestRelease: effectiveRelease,
      expectedSha256: expectedSha,
      message: 'Update available: ${effectiveRelease.versionInfo.displayLabel}',
      checkedAt: checkedAt,
    );
    _lastResult = result;
    return result;
  }

  Future<_MetadataFetchResult> _fetchAndValidateReleaseMetadata(
    String metadataUrl, {
    required String expectedApplicationId,
    required String expectedTagName,
    required String expectedApkFileName,
    int? bodyVersionCode,
  }) async {
    if (!isTrustedReleaseAssetUrl(metadataUrl)) {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.invalidMetadata,
        'Release metadata URL is not from the official repository.',
      );
    }

    http.Response response;
    try {
      response = await _httpClient.get(
        Uri.parse(metadataUrl),
        headers: const {
          'Accept': 'application/json',
          'User-Agent': 'CampusStay-Android',
        },
      ).timeout(_requestTimeout);
    } on TimeoutException {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.networkError,
        'Timed out while fetching release-metadata.json.',
      );
    } on SocketException {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.networkError,
        'No internet connection while fetching release-metadata.json.',
      );
    } on http.ClientException {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.networkError,
        'Network error while fetching release-metadata.json.',
      );
    } catch (_) {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.networkError,
        'Failed to fetch release-metadata.json.',
      );
    }

    final rateLimitRemaining = response.headers['x-ratelimit-remaining'];
    if (response.statusCode == 429 ||
        (response.statusCode == 403 && rateLimitRemaining == '0')) {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.rateLimited,
        'GitHub rate limit reached while reading release metadata.',
      );
    }

    if (response.statusCode != 200) {
      return _MetadataFetchResult.error(
        UpdateCheckStatus.invalidMetadata,
        'Failed to load release-metadata.json (HTTP ${response.statusCode}).',
      );
    }

    final parsed = parseAndValidateReleaseMetadata(
      response.body,
      expectedApplicationId: expectedApplicationId,
      expectedTagName: expectedTagName,
      expectedApkFileName: expectedApkFileName,
      bodyVersionCode: bodyVersionCode,
    );

    if (parsed == null) {
      return const _MetadataFetchResult.error(
        UpdateCheckStatus.invalidMetadata,
        'Release metadata (release-metadata.json) is malformed or inconsistent.',
      );
    }

    return _MetadataFetchResult.success(parsed);
  }

  @visibleForTesting
  static ReleaseMetadata? parseAndValidateReleaseMetadata(
    String rawJson, {
    required String expectedApplicationId,
    required String expectedTagName,
    required String expectedApkFileName,
    int? bodyVersionCode,
  }) {
    dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return null;
    }

    if (decoded is! Map<String, dynamic>) {
      return null;
    }

    final appId = decoded['applicationId'];
    final versionName = decoded['versionName'];
    final versionCode = decoded['versionCode'];
    final tagName = decoded['tagName'];
    final apkFileName = decoded['apkFileName'];

    if (appId is! String || appId.trim() != expectedApplicationId) {
      return null;
    }
    if (versionName is! String ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(versionName.trim())) {
      return null;
    }

    final expectedTagVersion =
        _stripLeadingV(expectedTagName.trim()).split('+').first.split('-').first;
    if (versionName.trim() != expectedTagVersion) {
      return null;
    }

    if (versionCode is! int || versionCode <= 0) {
      return null;
    }

    if (bodyVersionCode != null && bodyVersionCode != versionCode) {
      return null;
    }

    if (tagName != null &&
        (tagName is! String || tagName.trim() != expectedTagName.trim())) {
      return null;
    }

    if (apkFileName != null &&
        (apkFileName is! String || apkFileName.trim() != expectedApkFileName.trim())) {
      return null;
    }

    return ReleaseMetadata(
      applicationId: appId.trim(),
      versionName: versionName.trim(),
      versionCode: versionCode,
      tagName: (tagName as String?)?.trim(),
      apkFileName: (apkFileName as String?)?.trim(),
    );
  }

  Future<String?> fetchExpectedApkSha256(String checksumsUrl, String apkFileName) async {
    if (!isTrustedReleaseAssetUrl(checksumsUrl)) {
      return null;
    }

    try {
      final response = await _httpClient.get(
        Uri.parse(checksumsUrl),
        headers: const {'User-Agent': 'CampusStay-Android'},
      ).timeout(_requestTimeout);
      if (response.statusCode != 200) {
        return null;
      }
      final parsed = parseSha256Sums(response.body);
      return parsed[apkFileName];
    } catch (_) {
      return null;
    }
  }

  /// Verifies APK bytes against an expected SHA-256 digest when bytes are inspected
  /// locally. Note: browser downloads triggered via [openOfficialDownload] are NOT
  /// intercepted or byte-verified automatically by this app; users verify SHA-256
  /// manually against SHA256SUMS.txt before installation while Android Package
  /// Installer checks applicationId, signing certificate, and versionCode.
  static bool verifyApkBytesSha256(List<int> apkBytes, String expectedSha256Hex) {
    final normalizedExpected = expectedSha256Hex.trim().toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(normalizedExpected)) {
      return false;
    }
    final actual = sha256Hex(apkBytes);
    return actual == normalizedExpected;
  }

  /// Safely launches the verified official GitHub Release page (preferred so the
  /// user sees release notes & SHA256SUMS.txt) or verified APK HTTPS URL in the
  /// device browser, letting Android's normal package installer enforce user
  /// consent, signature equality, and version code checks.
  Future<bool> openOfficialDownload(GitHubReleaseInfo release, {bool directApk = false}) async {
    final target = directApk ? release.apkDownloadUrl : release.releasePageUrl;
    final trusted = directApk
        ? isTrustedApkAssetUrl(target)
        : isTrustedReleasePageUrl(target);
    if (!trusted) {
      return false;
    }
    return _urlOpener(Uri.parse(target));
  }

  Future<bool> openReleasesDirectory() async {
    if (!isTrustedReleasePageUrl(officialLatestReleasePage)) {
      return false;
    }
    return _urlOpener(Uri.parse(officialLatestReleasePage));
  }

  @visibleForTesting
  static GitHubReleaseInfo? parseReleaseJson(Map<String, dynamic> json) {
    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    final releaseName = ((json['name'] as String?)?.trim().isNotEmpty == true)
        ? (json['name'] as String).trim()
        : tagName;
    final releasePageUrl = (json['html_url'] as String?)?.trim() ?? '';
    final releaseNotes = (json['body'] as String?)?.trim() ?? '';
    final publishedRaw = (json['published_at'] as String?)?.trim();
    final isDraft = json['draft'] == true;
    final isPrerelease = json['prerelease'] == true;

    if (tagName.isEmpty || !isTrustedReleasePageUrl(releasePageUrl)) {
      return null;
    }

    final parsedVersion = parseVersionFromRelease(tagName, releaseNotes);
    if (parsedVersion == null) {
      return null;
    }

    final rawAssets = json['assets'];
    if (rawAssets is! List) {
      return null;
    }

    String? apkUrl;
    String? apkName;
    String? checksumsUrl;
    String? metadataUrl;

    for (final item in rawAssets) {
      if (item is! Map) continue;
      final name = (item['name'] as String?)?.trim() ?? '';
      final downloadUrl = (item['browser_download_url'] as String?)?.trim() ?? '';
      if (name.isEmpty || !isTrustedReleaseAssetUrl(downloadUrl)) {
        continue;
      }
      final lower = name.toLowerCase();
      if (lower.endsWith('.apk') && isTrustedApkAssetUrl(downloadUrl)) {
        // Prefer universal CampusStay APK if multiple APKs are attached.
        if (apkUrl == null || lower.startsWith('campusstay')) {
          apkUrl = downloadUrl;
          apkName = name;
        }
      } else if (name == 'SHA256SUMS.txt' || lower.endsWith('.sha256')) {
        checksumsUrl = downloadUrl;
      } else if (name == 'release-metadata.json') {
        metadataUrl = downloadUrl;
      }
    }

    if (apkUrl == null || apkName == null) {
      return null;
    }

    return GitHubReleaseInfo(
      tagName: tagName,
      releaseName: releaseName,
      versionInfo: parsedVersion,
      releaseNotes: releaseNotes,
      publishedAt: publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
      releasePageUrl: releasePageUrl,
      apkDownloadUrl: apkUrl,
      apkFileName: apkName,
      checksumsUrl: checksumsUrl,
      metadataUrl: metadataUrl,
      isDraft: isDraft,
      isPrerelease: isPrerelease,
    );
  }

  static bool isTrustedReleasePageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.toLowerCase() != 'github.com') {
      return false;
    }
    return uri.path.startsWith('/$repoOwner/$repoName/releases');
  }

  static bool isTrustedReleaseAssetUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.toLowerCase() != 'github.com') {
      return false;
    }
    return uri.path.startsWith('/$repoOwner/$repoName/releases/download/');
  }

  static bool isTrustedApkAssetUrl(String url) {
    if (!isTrustedReleaseAssetUrl(url)) {
      return false;
    }
    final uri = Uri.parse(url);
    return uri.path.toLowerCase().endsWith('.apk');
  }

  static String _stripLeadingV(String value) {
    return value.replaceFirst(RegExp(r'^[vV]+'), '');
  }

  static AppVersionInfo? parseVersionFromRelease(String tagName, String releaseNotes) {
    final cleanTag = _stripLeadingV(tagName.trim());
    final semverMatch = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?(?:[-+].*)?$')
        .firstMatch(cleanTag);
    if (semverMatch == null) {
      return null;
    }

    final versionName =
        '${semverMatch.group(1)}.${semverMatch.group(2)}.${semverMatch.group(3)}';
    int? buildNumber =
        semverMatch.group(4) != null ? int.tryParse(semverMatch.group(4)!) : null;

    if (buildNumber == null && releaseNotes.isNotEmpty) {
      final bodyMatch = RegExp(
        r'Android Build Number[^0-9\r\n]*(\d+)',
        caseSensitive: false,
      ).firstMatch(releaseNotes);
      if (bodyMatch != null) {
        buildNumber = int.tryParse(bodyMatch.group(1)!);
      }
    }

    return AppVersionInfo(
      versionName: versionName,
      buildNumber: buildNumber,
      packageName: officialPackageId,
    );
  }

  static List<int>? _parseCoreSemver(String versionName) {
    final clean = _stripLeadingV(versionName.trim()).split('+').first.split('-').first;
    final parts = clean.split('.');
    if (parts.length < 2 || parts.length > 3) return null;
    final nums = <int>[];
    for (final p in parts) {
      final parsed = int.tryParse(p);
      if (parsed == null || parsed < 0) return null;
      nums.add(parsed);
    }
    while (nums.length < 3) {
      nums.add(0);
    }
    return nums;
  }

  /// Returns positive if [remote] is newer than [installed], 0 if equivalent,
  /// negative if [remote] is older.
  static int compareVersions(AppVersionInfo installed, AppVersionInfo remote) {
    final a = _parseCoreSemver(installed.versionName);
    final b = _parseCoreSemver(remote.versionName);
    if (a == null || b == null) return 0;

    final semverCmp = _compareCoreLists(a, b);
    if (semverCmp != 0) {
      return semverCmp;
    }

    if (installed.buildNumber != null && remote.buildNumber != null) {
      return remote.buildNumber!.compareTo(installed.buildNumber!);
    }

    return 0;
  }

  static int _compareCoreLists(List<int> installed, List<int> remote) {
    for (int i = 0; i < 3; i++) {
      if (remote[i] != installed[i]) {
        return remote[i].compareTo(installed[i]);
      }
    }
    return 0;
  }

  static bool isRemoteVersionNewer(AppVersionInfo installed, AppVersionInfo remote) {
    return compareVersions(installed, remote) > 0;
  }

  static Map<String, String> parseSha256Sums(String content) {
    final result = <String, String>{};
    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$').firstMatch(line);
      if (match != null) {
        final hash = match.group(1)!.toLowerCase();
        final fileName = match.group(2)!.trim();
        result[fileName] = hash;
      }
    }
    return result;
  }

  static String sha256Hex(List<int> input) {
    const List<int> k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
      0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
      0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
      0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
      0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
      0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
      0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
      0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
      0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];

    final hash = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];

    final bitLength = input.length * 8;
    final padded = List<int>.from(input)..add(0x80);
    while ((padded.length % 64) != 56) {
      padded.add(0);
    }
    for (int shift = 56; shift >= 0; shift -= 8) {
      padded.add((bitLength >> shift) & 0xff);
    }

    int rotr(int x, int n) => ((x & 0xffffffff) >> n) | ((x << (32 - n)) & 0xffffffff);
    int mask32(int x) => x & 0xffffffff;

    final w = List<int>.filled(64, 0);
    for (int offset = 0; offset < padded.length; offset += 64) {
      for (int i = 0; i < 16; i++) {
        final idx = offset + i * 4;
        w[i] = ((padded[idx] << 24) |
                (padded[idx + 1] << 16) |
                (padded[idx + 2] << 8) |
                padded[idx + 3]) &
            0xffffffff;
      }
      for (int i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ ((w[i - 15] & 0xffffffff) >> 3);
        final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ ((w[i - 2] & 0xffffffff) >> 10);
        w[i] = mask32(w[i - 16] + s0 + w[i - 7] + s1);
      }

      var a = hash[0];
      var b = hash[1];
      var c = hash[2];
      var d = hash[3];
      var e = hash[4];
      var f = hash[5];
      var g = hash[6];
      var h = hash[7];

      for (int i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = mask32(h + s1 + ch + k[i] + w[i]);
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = mask32(s0 + maj);

        h = g;
        g = f;
        f = e;
        e = mask32(d + temp1);
        d = c;
        c = b;
        b = a;
        a = mask32(temp1 + temp2);
      }

      hash[0] = mask32(hash[0] + a);
      hash[1] = mask32(hash[1] + b);
      hash[2] = mask32(hash[2] + c);
      hash[3] = mask32(hash[3] + d);
      hash[4] = mask32(hash[4] + e);
      hash[5] = mask32(hash[5] + f);
      hash[6] = mask32(hash[6] + g);
      hash[7] = mask32(hash[7] + h);
    }

    final buffer = StringBuffer();
    for (final word in hash) {
      buffer.write(word.toRadixString(16).padLeft(8, '0'));
    }
    return buffer.toString();
  }
}

class _MetadataFetchResult {
  final ReleaseMetadata? metadata;
  final UpdateCheckStatus? errorStatus;
  final String? errorMessage;

  const _MetadataFetchResult.success(this.metadata)
      : errorStatus = null,
        errorMessage = null;

  const _MetadataFetchResult.error(this.errorStatus, this.errorMessage)
      : metadata = null;
}
