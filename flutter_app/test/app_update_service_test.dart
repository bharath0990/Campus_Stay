import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:campus_stay/services/app_update_service.dart';
import 'package:campus_stay/views/app_updates_section.dart';

Map<String, dynamic> _sampleReleaseJson({
  String tagName = 'v1.1.0',
  String name = 'CampusStay v1.1.0',
  String body = '- **Android Build Number:** `2`\n- Bug fixes and stability updates.',
  String publishedAt = '2026-12-11T10:00:00Z',
  String htmlUrl = 'https://github.com/bharath0990/Campus_Stay/releases/tag/v1.1.0',
  String apkName = 'CampusStay-v1.1.0.apk',
  String apkUrl =
      'https://github.com/bharath0990/Campus_Stay/releases/download/v1.1.0/CampusStay-v1.1.0.apk',
  String checksumsUrl =
      'https://github.com/bharath0990/Campus_Stay/releases/download/v1.1.0/SHA256SUMS.txt',
  String metadataUrl =
      'https://github.com/bharath0990/Campus_Stay/releases/download/v1.1.0/release-metadata.json',
  bool includeChecksumsAsset = true,
  bool includeMetadataAsset = false,
  bool includeApkAsset = true,
  bool draft = false,
  bool prerelease = false,
}) {
  final assets = <Map<String, dynamic>>[];
  if (includeApkAsset) {
    assets.add({
      'name': apkName,
      'browser_download_url': apkUrl,
    });
  }
  if (includeChecksumsAsset) {
    assets.add({
      'name': 'SHA256SUMS.txt',
      'browser_download_url': checksumsUrl,
    });
  }
  if (includeMetadataAsset) {
    assets.add({
      'name': 'release-metadata.json',
      'browser_download_url': metadataUrl,
    });
  }

  return {
    'tag_name': tagName,
    'name': name,
    'body': body,
    'published_at': publishedAt,
    'html_url': htmlUrl,
    'draft': draft,
    'prerelease': prerelease,
    'assets': assets,
  };
}

void main() {
  group('AppUpdateService version comparison & parsing', () {
    test('compares semantic versions numerically including multi-digit parts', () {
      const v120 = AppVersionInfo(versionName: '1.2.0', buildNumber: 2);
      const v1100 = AppVersionInfo(versionName: '1.10.0', buildNumber: 10);
      const v200 = AppVersionInfo(versionName: '2.0.0', buildNumber: 20);

      expect(AppUpdateService.isRemoteVersionNewer(v120, v1100), isTrue);
      expect(AppUpdateService.isRemoteVersionNewer(v1100, v120), isFalse);
      expect(AppUpdateService.isRemoteVersionNewer(v1100, v200), isTrue);
    });

    test('compares Android build numbers when version names match', () {
      const installed = AppVersionInfo(versionName: '1.0.0', buildNumber: 1);
      const sameBuild = AppVersionInfo(versionName: '1.0.0', buildNumber: 1);
      const newerBuild = AppVersionInfo(versionName: '1.0.0', buildNumber: 2);
      const olderBuild = AppVersionInfo(versionName: '1.0.0', buildNumber: 0);

      expect(AppUpdateService.isRemoteVersionNewer(installed, sameBuild), isFalse);
      expect(AppUpdateService.isRemoteVersionNewer(installed, newerBuild), isTrue);
      expect(AppUpdateService.isRemoteVersionNewer(installed, olderBuild), isFalse);
    });

    test('parses tag build number and release notes build number', () {
      final fromNotes = AppUpdateService.parseVersionFromRelease(
        'v1.2.3',
        '- **Android Build Number:** `14`\nNotes',
      );
      expect(fromNotes, isNotNull);
      expect(fromNotes!.versionName, '1.2.3');
      expect(fromNotes.buildNumber, 14);

      final fromTag = AppUpdateService.parseVersionFromRelease('v2.0.1+25', '');
      expect(fromTag, isNotNull);
      expect(fromTag!.versionName, '2.0.1');
      expect(fromTag.buildNumber, 25);
    });
  });

  group('AppUpdateService SHA-256 & URL validation', () {
    test('parses SHA256SUMS.txt and verifies matching vs mismatched APK bytes', () {
      final sampleBytes = utf8.encode('CampusStay-Release-APK-Payload');
      final actualHash = AppUpdateService.sha256Hex(sampleBytes);
      expect(actualHash.length, 64);

      final sumsContent =
          '$actualHash  CampusStay-v1.1.0.apk\n'
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  other.apk\n';
      final parsed = AppUpdateService.parseSha256Sums(sumsContent);
      expect(parsed['CampusStay-v1.1.0.apk'], actualHash);

      expect(
        AppUpdateService.verifyApkBytesSha256(sampleBytes, actualHash),
        isTrue,
      );
      expect(
        AppUpdateService.verifyApkBytesSha256(
          utf8.encode('Tampered-Payload'),
          actualHash,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.verifyApkBytesSha256(sampleBytes, 'invalid-hash'),
        isFalse,
      );
    });

    test('accepts only official HTTPS GitHub Campus_Stay release and APK URLs', () {
      expect(
        AppUpdateService.isTrustedReleasePageUrl(
          'https://github.com/bharath0990/Campus_Stay/releases/tag/v1.1.0',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTrustedApkAssetUrl(
          'https://github.com/bharath0990/Campus_Stay/releases/download/v1.1.0/CampusStay-v1.1.0.apk',
        ),
        isTrue,
      );

      // Untrusted schemes, hosts, repositories, and non-APK assets must fail closed.
      expect(
        AppUpdateService.isTrustedApkAssetUrl(
          'http://github.com/bharath0990/Campus_Stay/releases/download/v1.1.0/CampusStay-v1.1.0.apk',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTrustedApkAssetUrl(
          'https://evil.example.com/CampusStay-v1.1.0.apk',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTrustedApkAssetUrl(
          'https://github.com/attacker/Campus_Stay/releases/download/v1.1.0/CampusStay-v1.1.0.apk',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTrustedApkAssetUrl(
          'https://github.com/bharath0990/Campus_Stay/releases/download/v1.1.0/SHA256SUMS.txt',
        ),
        isFalse,
      );
    });
  });

  group('AppUpdateService checkForUpdates scenarios', () {
    const installed100 = AppVersionInfo(versionName: '1.0.0', buildNumber: 1);

    test('detects new version available with checksums and launches official URL', () async {
      final expectedSha = AppUpdateService.sha256Hex(utf8.encode('apk'));
      Uri? launchedUri;

      final client = MockClient((request) async {
        if (request.url.toString() == AppUpdateService.latestReleaseEndpoint) {
          return http.Response(jsonEncode(_sampleReleaseJson()), 200);
        }
        if (request.url.toString().endsWith('SHA256SUMS.txt')) {
          return http.Response('$expectedSha  CampusStay-v1.1.0.apk\n', 200);
        }
        return http.Response('Not found', 404);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => installed100,
        urlOpener: (uri) async {
          launchedUri = uri;
          return true;
        },
      );

      final result = await service.checkForUpdates();
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.hasUpdate, isTrue);
      expect(result.latestRelease, isNotNull);
      expect(result.latestRelease!.versionInfo.versionName, '1.1.0');
      expect(result.latestRelease!.versionInfo.buildNumber, 2);
      expect(result.latestRelease!.publishedAt, DateTime.utc(2026, 12, 11, 10));
      expect(result.expectedSha256, expectedSha);

      final launched = await service.openOfficialDownload(result.latestRelease!);
      expect(launched, isTrue);
      expect(
        launchedUri.toString(),
        'https://github.com/bharath0990/Campus_Stay/releases/tag/v1.1.0',
      );
    });

    test('reports up to date when installed version matches latest release', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode(
            _sampleReleaseJson(
              tagName: 'v1.0.0',
              body: '- **Android Build Number:** `1`',
              apkName: 'CampusStay-v1.0.0.apk',
              apkUrl:
                  'https://github.com/bharath0990/Campus_Stay/releases/download/v1.0.0/CampusStay-v1.0.0.apk',
            ),
          ),
          200,
        );
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => installed100,
      );

      final result = await service.checkForUpdates();
      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.hasUpdate, isFalse);
    });

    test('ignores draft and prerelease versions', () async {
      for (final flags in [
        {'draft': true, 'prerelease': false},
        {'draft': false, 'prerelease': true},
      ]) {
        final client = MockClient((request) async {
          return http.Response(
            jsonEncode(
              _sampleReleaseJson(
                tagName: 'v2.0.0',
                draft: flags['draft']!,
                prerelease: flags['prerelease']!,
              ),
            ),
            200,
          );
        });

        final service = AppUpdateService(
          httpClient: client,
          installedAppInfoLoader: () async => installed100,
        );

        final result = await service.checkForUpdates();
        expect(result.status, UpdateCheckStatus.upToDate);
        expect(result.hasUpdate, isFalse);
      }
    });

    test('rejects invalid APK asset URL and missing APK asset', () async {
      final badUrlClient = MockClient((request) async {
        return http.Response(
          jsonEncode(
            _sampleReleaseJson(
              apkUrl: 'https://untrusted.example.org/malicious.apk',
            ),
          ),
          200,
        );
      });
      final badUrlService = AppUpdateService(
        httpClient: badUrlClient,
        installedAppInfoLoader: () async => installed100,
      );
      final badUrlResult = await badUrlService.checkForUpdates();
      expect(badUrlResult.status, UpdateCheckStatus.invalidMetadata);
      expect(badUrlResult.hasUpdate, isFalse);

      final missingApkClient = MockClient((request) async {
        return http.Response(
          jsonEncode(_sampleReleaseJson(includeApkAsset: false)),
          200,
        );
      });
      final missingApkService = AppUpdateService(
        httpClient: missingApkClient,
        installedAppInfoLoader: () async => installed100,
      );
      final missingApkResult = await missingApkService.checkForUpdates();
      expect(missingApkResult.status, UpdateCheckStatus.invalidMetadata);
      expect(missingApkResult.hasUpdate, isFalse);
    });

    test('handles malformed JSON release responses safely', () async {
      final client = MockClient((request) async {
        return http.Response('{not-valid-json', 200);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => installed100,
      );

      final result = await service.checkForUpdates();
      expect(result.status, UpdateCheckStatus.invalidMetadata);
      expect(result.isError, isTrue);
      expect(result.hasUpdate, isFalse);
    });

    test('handles offline SocketException, TimeoutException, 404, and GitHub rate limits', () async {
      final offlineService = AppUpdateService(
        httpClient: MockClient((_) async => throw const SocketException('No internet')),
        installedAppInfoLoader: () async => installed100,
      );
      final offlineResult = await offlineService.checkForUpdates();
      expect(offlineResult.status, UpdateCheckStatus.networkError);
      expect(offlineResult.hasUpdate, isFalse);

      final timeoutService = AppUpdateService(
        httpClient: MockClient((_) async => throw TimeoutException('Timed out')),
        installedAppInfoLoader: () async => installed100,
      );
      final timeoutResult = await timeoutService.checkForUpdates();
      expect(timeoutResult.status, UpdateCheckStatus.networkError);
      expect(timeoutResult.hasUpdate, isFalse);

      final rateLimitedService = AppUpdateService(
        httpClient: MockClient((_) async => http.Response(
              '{"message":"API rate limit exceeded"}',
              403,
              headers: {'x-ratelimit-remaining': '0'},
            )),
        installedAppInfoLoader: () async => installed100,
      );
      final rateLimitResult = await rateLimitedService.checkForUpdates();
      expect(rateLimitResult.status, UpdateCheckStatus.rateLimited);
      expect(rateLimitResult.hasUpdate, isFalse);

      final tooManyRequestsService = AppUpdateService(
        httpClient: MockClient((_) async => http.Response('Rate limited', 429)),
        installedAppInfoLoader: () async => installed100,
      );
      final tooManyResult = await tooManyRequestsService.checkForUpdates();
      expect(tooManyResult.status, UpdateCheckStatus.rateLimited);

      final noReleaseService = AppUpdateService(
        httpClient: MockClient((_) async => http.Response('{"message":"Not Found"}', 404)),
        installedAppInfoLoader: () async => installed100,
      );
      final noReleaseResult = await noReleaseService.checkForUpdates();
      expect(noReleaseResult.status, UpdateCheckStatus.noReleaseFound);
      expect(noReleaseResult.hasUpdate, isFalse);
    });
  });

  group('AppUpdateService release-metadata.json validation', () {
    const installed100 = AppVersionInfo(versionName: '1.0.0', buildNumber: 1);

    test('uses authoritative versionCode from release-metadata.json', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url == AppUpdateService.latestReleaseEndpoint) {
          return http.Response(
            jsonEncode(
              _sampleReleaseJson(
                tagName: 'v1.0.0',
                body: 'Hotfix rebuild without build number in notes',
                apkName: 'CampusStay-v1.0.0.apk',
                apkUrl:
                    'https://github.com/bharath0990/Campus_Stay/releases/download/v1.0.0/CampusStay-v1.0.0.apk',
                metadataUrl:
                    'https://github.com/bharath0990/Campus_Stay/releases/download/v1.0.0/release-metadata.json',
                includeMetadataAsset: true,
                includeChecksumsAsset: false,
              ),
            ),
            200,
          );
        }
        if (url.endsWith('release-metadata.json')) {
          return http.Response(
            jsonEncode({
              'applicationId': 'com.campusstay.app',
              'versionName': '1.0.0',
              'versionCode': 3,
              'tagName': 'v1.0.0',
              'apkFileName': 'CampusStay-v1.0.0.apk',
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => installed100,
      );

      final result = await service.checkForUpdates();
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.latestRelease!.versionInfo.versionName, '1.0.0');
      expect(result.latestRelease!.versionInfo.buildNumber, 3);
    });

    test('rejects malformed and inconsistent release-metadata.json', () async {
      final invalidBodies = <String>[
        '{invalid-json',
        jsonEncode({
          'applicationId': 'com.attacker.other',
          'versionName': '1.1.0',
          'versionCode': 2,
          'apkFileName': 'CampusStay-v1.1.0.apk',
        }),
        jsonEncode({
          'applicationId': 'com.campusstay.app',
          'versionName': '9.9.9',
          'versionCode': 2,
          'apkFileName': 'CampusStay-v1.1.0.apk',
        }),
        jsonEncode({
          'applicationId': 'com.campusstay.app',
          'versionName': '1.1.0',
          'versionCode': 0,
          'apkFileName': 'CampusStay-v1.1.0.apk',
        }),
        jsonEncode({
          'applicationId': 'com.campusstay.app',
          'versionName': '1.1.0',
          'versionCode': 99,
          'apkFileName': 'CampusStay-v1.1.0.apk',
        }),
        jsonEncode({
          'applicationId': 'com.campusstay.app',
          'versionName': '1.1.0',
          'versionCode': 2,
          'apkFileName': 'Different-App.apk',
        }),
      ];

      for (final metadataBody in invalidBodies) {
        final client = MockClient((request) async {
          final url = request.url.toString();
          if (url == AppUpdateService.latestReleaseEndpoint) {
            return http.Response(
              jsonEncode(
                _sampleReleaseJson(
                  includeMetadataAsset: true,
                  includeChecksumsAsset: false,
                ),
              ),
              200,
            );
          }
          if (url.endsWith('release-metadata.json')) {
            return http.Response(metadataBody, 200);
          }
          return http.Response('Not found', 404);
        });

        final service = AppUpdateService(
          httpClient: client,
          installedAppInfoLoader: () async => installed100,
        );

        final result = await service.checkForUpdates();
        expect(result.status, UpdateCheckStatus.invalidMetadata);
        expect(result.hasUpdate, isFalse);
      }
    });

    test('rejects semantic version bump if versionCode did not increase', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url == AppUpdateService.latestReleaseEndpoint) {
          return http.Response(
            jsonEncode(
              _sampleReleaseJson(
                tagName: 'v1.1.0',
                body: 'Release notes without build number',
                includeMetadataAsset: true,
                includeChecksumsAsset: false,
              ),
            ),
            200,
          );
        }
        if (url.endsWith('release-metadata.json')) {
          return http.Response(
            jsonEncode({
              'applicationId': 'com.campusstay.app',
              'versionName': '1.1.0',
              'versionCode': 1,
              'tagName': 'v1.1.0',
              'apkFileName': 'CampusStay-v1.1.0.apk',
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => const AppVersionInfo(
          versionName: '1.0.0',
          buildNumber: 2,
        ),
      );

      final result = await service.checkForUpdates();
      expect(result.status, UpdateCheckStatus.invalidMetadata);
      expect(result.hasUpdate, isFalse);
    });
  });

  group('AppUpdatesSection widget states', () {
    testWidgets('displays installed version and transitions to update available UI', (tester) async {
      final client = MockClient((request) async {
        if (request.url.toString() == AppUpdateService.latestReleaseEndpoint) {
          return http.Response(jsonEncode(_sampleReleaseJson()), 200);
        }
        return http.Response('', 404);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => const AppVersionInfo(
          versionName: '1.0.0',
          buildNumber: 1,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AppUpdatesSection(updateService: service),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App Updates'), findsOneWidget);
      expect(find.text('v1.0.0 (Build 1)'), findsOneWidget);
      expect(find.text('Check for Updates'), findsOneWidget);

      await tester.tap(find.text('Check for Updates'));
      await tester.pumpAndSettle();

      expect(find.text('v1.1.0 (Build 2)'), findsOneWidget);
      expect(find.text('Download Update'), findsOneWidget);
      expect(find.text('Release Notes'), findsOneWidget);
    });

    testWidgets('displays up-to-date banner when no newer release exists', (tester) async {
      final client = MockClient((_) async => http.Response('{"message":"Not Found"}', 404));
      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => const AppVersionInfo(
          versionName: '1.0.0',
          buildNumber: 1,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AppUpdatesSection(updateService: service),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Check for Updates'));
      await tester.pumpAndSettle();

      expect(find.text('No published Android releases are available yet.'), findsOneWidget);
      expect(find.text('Download Update'), findsNothing);
    });

    test('checkForUpdates returns upToDate when remote semver is lower than installed', () async {
      final client = MockClient((request) async {
        if (request.url.toString() == AppUpdateService.latestReleaseEndpoint) {
          return http.Response(
            jsonEncode(
              _sampleReleaseJson(
                tagName: 'v0.9.0',
                name: 'CampusStay v0.9.0',
                apkName: 'CampusStay-v0.9.0.apk',
                apkUrl:
                    'https://github.com/bharath0990/Campus_Stay/releases/download/v0.9.0/CampusStay-v0.9.0.apk',
                checksumsUrl:
                    'https://github.com/bharath0990/Campus_Stay/releases/download/v0.9.0/SHA256SUMS.txt',
              ),
            ),
            200,
          );
        }
        return http.Response('', 404);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => const AppVersionInfo(
          versionName: '1.0.0',
          buildNumber: 2,
        ),
      );

      final result = await service.checkForUpdates();
      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.hasUpdate, isFalse);
    });

    testWidgets('runOptionalStartupUpdateCheck opens dialog once per session and opens release URL', (tester) async {
      Uri? openedUri;
      final client = MockClient((request) async {
        if (request.url.toString() == AppUpdateService.latestReleaseEndpoint) {
          return http.Response(jsonEncode(_sampleReleaseJson()), 200);
        }
        return http.Response('', 404);
      });

      final service = AppUpdateService(
        httpClient: client,
        installedAppInfoLoader: () async => const AppVersionInfo(
          versionName: '1.0.0',
          buildNumber: 1,
        ),
        urlOpener: (uri) async {
          openedUri = uri;
          return true;
        },
      );

      await tester.pumpWidget(
        Provider<AppUpdateService>.value(
          value: service,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => runOptionalStartupUpdateCheck(context),
                  child: const Text('Trigger Startup Check'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger Startup Check'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Update Available'), findsOneWidget);
      expect(service.hasAttemptedStartupCheck, isTrue);
      expect(service.hasShownStartupDialog, isTrue);

      await tester.tap(find.text('Download Update'));
      await tester.pumpAndSettle();
      expect(openedUri?.toString(), 'https://github.com/bharath0990/Campus_Stay/releases/tag/v1.1.0');

      // Calling startup check again in the same session must not open a second dialog
      await tester.tap(find.text('Trigger Startup Check'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Update Available'), findsNothing);
    });
  });
}
