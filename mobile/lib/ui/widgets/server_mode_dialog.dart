import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/api_config.dart';
import '../../providers/measurement_provider.dart';
import '../theme.dart';

/// Clean, Exhibition-Ready Server & Mode Configuration Dialog.
/// Allows instant switching between Standalone Offline Mode (Default)
/// and Cloud HTTPS Backend Mode with strict 5-second health checks.
class ServerModeDialog extends StatefulWidget {
  const ServerModeDialog({Key? key}) : super(key: key);

  @override
  State<ServerModeDialog> createState() => _ServerModeDialogState();
}

class _ServerModeDialogState extends State<ServerModeDialog> {
  late OperatingMode _selectedMode;
  late TextEditingController _urlController;
  bool _isTestingHealth = false;
  String? _healthStatusMessage;
  bool? _isHealthSuccess;

  @override
  void initState() {
    super.initState();
    final provider = context.read<MeasurementProvider>();
    _selectedMode = provider.operatingMode;
    _urlController = TextEditingController(text: provider.apiService.baseUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    final rawUrl = _urlController.text.trim();
    if (!ApiConfig.isValidBaseUrl(rawUrl)) {
      setState(() {
        _isHealthSuccess = false;
        _healthStatusMessage = 'Invalid URL. Must begin with https:// or http://';
      });
      return;
    }

    if (Platform.isAndroid && ApiConfig.isLocalhostOrLoopback(rawUrl)) {
      setState(() {
        _isHealthSuccess = false;
        _healthStatusMessage =
            "On physical Android, '127.0.0.1' points to the phone itself. Use a public HTTPS URL (Cloudflare/Render) or PC Wi-Fi IP.";
      });
      return;
    }

    setState(() {
      _isTestingHealth = true;
      _healthStatusMessage = 'Pinging backend health (5s timeout)...';
      _isHealthSuccess = null;
    });

    final res = await ApiConfig.checkHealthDetailed(
      rawUrl,
      timeout: const Duration(seconds: 5),
    );

    if (mounted) {
      setState(() {
        _isTestingHealth = false;
        _isHealthSuccess = res.isHealthy;
        _healthStatusMessage = res.isHealthy
            ? 'Backend connected (${res.latencyMs ?? 0} ms) • Healthy'
            : res.message;
      });
    }
  }

  Future<void> _saveAndApply() async {
    final provider = context.read<MeasurementProvider>();

    if (_selectedMode == OperatingMode.standalone) {
      await provider.setOperatingMode(OperatingMode.standalone);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Switched to Standalone Offline Mode (100% on-device).'),
            backgroundColor: BiomedicalTheme.accentTeal,
          ),
        );
      }
      return;
    }

    // Cloud Mode
    final rawUrl = _urlController.text.trim();
    if (!ApiConfig.isValidBaseUrl(rawUrl)) {
      setState(() {
        _isHealthSuccess = false;
        _healthStatusMessage = 'Please provide a valid https:// backend URL.';
      });
      return;
    }

    await provider.setOperatingMode(OperatingMode.cloud, cloudUrl: rawUrl);
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cloud Mode active: $rawUrl'),
          backgroundColor: BiomedicalTheme.accentGreen,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: BiomedicalTheme.cardNavy,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.tune, color: BiomedicalTheme.accentTeal, size: 22),
                      SizedBox(width: 8),
                      Text(
                        'Server / Mode Settings',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20, color: Colors.white70),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Configure how the application executes optical vital sign estimation during the exhibition.',
                style: TextStyle(fontSize: 12, color: BiomedicalTheme.textMuted),
              ),
              const SizedBox(height: 16),

              // Option 1: Standalone Offline Mode (Default)
              Container(
                decoration: BoxDecoration(
                  color: _selectedMode == OperatingMode.standalone
                      ? BiomedicalTheme.accentTeal.withOpacity(0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedMode == OperatingMode.standalone
                        ? BiomedicalTheme.accentTeal
                        : Colors.white24,
                  ),
                ),
                child: RadioListTile<OperatingMode>(
                  value: OperatingMode.standalone,
                  groupValue: _selectedMode,
                  activeColor: BiomedicalTheme.accentTeal,
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedMode = val);
                  },
                  title: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Standalone Offline Mode',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: BiomedicalTheme.accentTeal.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'DEFAULT',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: BiomedicalTheme.accentTeal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  subtitle: const Padding(
                    padding: EdgeInsets.only(top: 4.0),
                    child: Text(
                      'Runs 100% locally on the phone. Real-time POS/Green rPPG signal extraction from facial camera stream. Zero internet or server connection needed.',
                      style: TextStyle(fontSize: 11, color: Colors.white70),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Option 2: Cloud HTTPS Backend Mode
              Container(
                decoration: BoxDecoration(
                  color: _selectedMode == OperatingMode.cloud
                      ? BiomedicalTheme.accentGreen.withOpacity(0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedMode == OperatingMode.cloud
                        ? BiomedicalTheme.accentGreen
                        : Colors.white24,
                  ),
                ),
                child: RadioListTile<OperatingMode>(
                  value: OperatingMode.cloud,
                  groupValue: _selectedMode,
                  activeColor: BiomedicalTheme.accentGreen,
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedMode = val);
                  },
                  title: const Text(
                    'Cloud HTTPS Backend Mode',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  subtitle: const Padding(
                    padding: EdgeInsets.only(top: 4.0),
                    child: Text(
                      'Uploads video to remote FastAPI server for multi-device sync and research storage. Accepts any public HTTPS URL (Render, Cloudflare, ngrok).',
                      style: TextStyle(fontSize: 11, color: Colors.white70),
                    ),
                  ),
                ),
              ),

              // URL Input if Cloud Mode is selected
              if (_selectedMode == OperatingMode.cloud) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _urlController,
                  decoration: const InputDecoration(
                    labelText: 'Cloud Backend HTTPS URL',
                    hintText: 'https://your-domain.com or https://xxx.trycloudflare.com',
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: BiomedicalTheme.primaryNavy,
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: _isTestingHealth ? null : _testConnection,
                      icon: _isTestingHealth
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.speed, size: 16),
                      label: const Text('Test Connection (5s timeout)', style: TextStyle(fontSize: 12)),
                    ),
                    if (_isHealthSuccess != null)
                      Icon(
                        _isHealthSuccess! ? Icons.check_circle : Icons.warning_amber_rounded,
                        color: _isHealthSuccess! ? BiomedicalTheme.accentGreen : BiomedicalTheme.accentRose,
                        size: 18,
                      ),
                  ],
                ),
                if (_healthStatusMessage != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _healthStatusMessage!,
                    style: TextStyle(
                      fontSize: 11,
                      color: _isHealthSuccess == true
                          ? BiomedicalTheme.accentGreen
                          : BiomedicalTheme.accentRose,
                    ),
                  ),
                ],
              ],

              const SizedBox(height: 20),

              // Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: BiomedicalTheme.accentTeal,
                        foregroundColor: BiomedicalTheme.primaryNavy,
                      ),
                      onPressed: _saveAndApply,
                      child: const Text('Apply Mode', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
