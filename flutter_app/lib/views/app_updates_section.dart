import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/app_update_service.dart';

/// Launches a non-blocking, once-per-session startup update check.
/// Only prompts the user when a newer verified stable GitHub release exists.
void runOptionalStartupUpdateCheck(BuildContext context) {
  final AppUpdateService service;
  try {
    service = Provider.of<AppUpdateService>(context, listen: false);
  } catch (_) {
    return;
  }

  if (service.hasAttemptedStartupCheck) {
    return;
  }

  unawaited(() async {
    final result = await service.checkForUpdates(isStartupCheck: true);
    if (!context.mounted) return;
    if (result.hasUpdate &&
        result.latestRelease != null &&
        !service.hasShownStartupDialog) {
      service.markStartupDialogShown();
      await showUpdateAvailableDialog(context, service, result);
    }
  }());
}

Future<void> showUpdateAvailableDialog(
  BuildContext context,
  AppUpdateService updateService,
  UpdateCheckResult result,
) async {
  final release = result.latestRelease;
  if (release == null) return;

  final notes = release.releaseNotes.trim().isEmpty
      ? 'Bug fixes, stability updates, and security improvements.'
      : release.releaseNotes.trim();

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.system_update, color: Color(0xFFD32F2F)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Update Available (${release.versionInfo.displayLabel})',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Installed: ${result.installedVersion.displayLabel}',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
              ),
              if (release.publishedAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Published: ${_formatDate(release.publishedAt!)}',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Release Notes',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(notes, style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 12),
              Text(
                'Downloads open the official CampusStay GitHub Release page in your browser. Verify the APK manually against SHA256SUMS.txt before installing; Android Package Installer will confirm your permission.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Later'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              final opened = await updateService.openOfficialDownload(release);
              if (!opened && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not open the official GitHub Releases page.'),
                  ),
                );
              }
            },
            icon: const Icon(Icons.download),
            label: const Text('Download Update'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD32F2F),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      );
    },
  );
}

String _formatDate(DateTime dateTime) {
  final local = dateTime.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _formatTime(DateTime dateTime) {
  final local = dateTime.toLocal();
  final h = local.hour.toString().padLeft(2, '0');
  final m = local.minute.toString().padLeft(2, '0');
  return '${_formatDate(local)} $h:$m';
}

class AppUpdatesSection extends StatefulWidget {
  final AppUpdateService? updateService;

  const AppUpdatesSection({super.key, this.updateService});

  @override
  State<AppUpdatesSection> createState() => _AppUpdatesSectionState();
}

class _AppUpdatesSectionState extends State<AppUpdatesSection> {
  AppVersionInfo _installedVersion = AppUpdateService.fallbackInstalledVersion;
  UpdateCheckResult? _result;
  bool _checking = false;
  AppUpdateService? _resolvedService;

  @override
  void initState() {
    super.initState();
    _initVersions();
  }

  AppUpdateService _getService() {
    if (widget.updateService != null) {
      return widget.updateService!;
    }
    if (_resolvedService != null) {
      return _resolvedService!;
    }
    try {
      _resolvedService = Provider.of<AppUpdateService>(context, listen: false);
    } catch (_) {
      _resolvedService = AppUpdateService();
    }
    return _resolvedService!;
  }

  Future<void> _initVersions() async {
    final service = _getService();
    final installed = await service.getInstalledVersion();
    if (!mounted) return;
    setState(() {
      _installedVersion = installed;
      _result = service.lastResult;
    });
  }

  Future<void> _handleCheckForUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);

    final service = _getService();
    final res = await service.checkForUpdates();
    if (!mounted) return;
    setState(() {
      _installedVersion = res.installedVersion;
      _result = res;
      _checking = false;
    });
  }

  Future<void> _handleDownloadUpdate(GitHubReleaseInfo release) async {
    final service = _getService();
    final opened = await service.openOfficialDownload(release);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to launch the official GitHub Releases page.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final latest = res?.latestRelease;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(
                  backgroundColor: Color(0xFFFFEBEE),
                  child: Icon(Icons.system_update_alt, color: Color(0xFFD32F2F)),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'App Updates',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Official GitHub Releases',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                if (res != null && res.hasUpdate)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD32F2F),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'UPDATE READY',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _InfoRow(
              label: 'Installed Version',
              value: _installedVersion.displayLabel,
            ),
            if (latest != null) ...[
              const SizedBox(height: 6),
              _InfoRow(
                label: 'Latest Available',
                value: latest.versionInfo.displayLabel,
              ),
              if (latest.publishedAt != null) ...[
                const SizedBox(height: 6),
                _InfoRow(
                  label: 'Published Date',
                  value: _formatDate(latest.publishedAt!),
                ),
              ],
            ],
            if (res != null) ...[
              const SizedBox(height: 6),
              _InfoRow(
                label: 'Last Checked',
                value: _formatTime(res.checkedAt),
              ),
            ],
            const SizedBox(height: 12),
            if (_checking)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 10),
                    Text('Checking GitHub Releases for updates...'),
                  ],
                ),
              )
            else if (res != null)
              _StatusBanner(result: res),
            if (!_checking &&
                res != null &&
                res.hasUpdate &&
                latest != null) ...[
              const SizedBox(height: 12),
              const Text(
                'Release Notes',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Text(
                  latest.releaseNotes.trim().isEmpty
                      ? 'Official release available on GitHub.'
                      : latest.releaseNotes.trim(),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              if (res.expectedSha256 != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Published APK SHA-256: ${res.expectedSha256}',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade700,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'Download opens GitHub Releases in your browser. Verify the APK manually against SHA256SUMS.txt before installing; Android Package Installer will confirm your permission.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _handleDownloadUpdate(latest),
                  icon: const Icon(Icons.download_for_offline),
                  label: const Text('Download Update'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD32F2F),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _checking ? null : _handleCheckForUpdates,
                icon: const Icon(Icons.refresh),
                label: Text(_checking ? 'Checking...' : 'Check for Updates'),
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final UpdateCheckResult result;

  const _StatusBanner({required this.result});

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    final IconData icon;

    switch (result.status) {
      case UpdateCheckStatus.updateAvailable:
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade900;
        icon = Icons.new_releases_outlined;
      case UpdateCheckStatus.upToDate:
      case UpdateCheckStatus.noReleaseFound:
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        icon = Icons.check_circle_outline;
      case UpdateCheckStatus.rateLimited:
      case UpdateCheckStatus.networkError:
      case UpdateCheckStatus.invalidMetadata:
        bg = Colors.red.shade50;
        fg = Colors.red.shade800;
        icon = Icons.error_outline;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              result.message,
              style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
