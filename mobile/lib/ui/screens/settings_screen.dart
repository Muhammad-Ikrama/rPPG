import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/api_config.dart';
import '../../models/user_model.dart';
import '../../providers/measurement_provider.dart';
import '../theme.dart';
import 'login_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({Key? key}) : super(key: key);

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _urlController;
  String _healthFeedback = '';
  bool _healthOk = false;
  List<DeviceSessionInfo>? _devices;
  String? _devicesError;
  bool _loadingDevices = false;

  @override
  void initState() {
    super.initState();
    final provider = context.read<MeasurementProvider>();
    _urlController = TextEditingController(text: provider.apiService.baseUrl);
    _loadDevices();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    setState(() {
      _loadingDevices = true;
      _devicesError = null;
    });
    try {
      final list = await context.read<MeasurementProvider>().fetchActiveDevices();
      if (mounted) {
        setState(() {
          _devices = list;
          _loadingDevices = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _devicesError = e.toString();
          _loadingDevices = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MeasurementProvider>();
    final user = provider.currentUser;

    return Scaffold(
      appBar: AppBar(title: const Text('Account, Devices & Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (user != null) ...[
            const Text('AUTHENTICATED RESEARCHER PROFILE',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: BiomedicalTheme.textMuted)),
            const SizedBox(height: 10),
            _buildInfoTile(
              user.displayName,
              'Email: ${user.email}\nPseudonym ID: ${user.pseudonymId}\nRole: ${user.role}',
            ),
            const SizedBox(height: 24),
          ],
          const Text('ACTIVE DEVICE SESSIONS',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: BiomedicalTheme.textMuted)),
          const SizedBox(height: 10),
          if (_loadingDevices)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator(color: BiomedicalTheme.accentTeal)),
            )
          else if (_devicesError != null)
            _buildInfoTile('Device list unavailable', _devicesError!)
          else if (_devices != null && _devices!.isNotEmpty)
            ..._devices!.map((d) => _buildInfoTile(
                  '${d.deviceName ?? d.deviceId} (${d.platform ?? 'unknown'})',
                  'Device ID: ${d.deviceId}\nStatus: ${d.isRevoked ? 'REVOKED' : 'ACTIVE'}',
                ))
          else
            _buildInfoTile('No active device records returned', 'Sign in online to view connected devices.'),
          const SizedBox(height: 24),
          const Text('CLOUD BACKEND CONFIGURATION',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: BiomedicalTheme.textMuted)),
          const SizedBox(height: 10),
          TextField(
            controller: _urlController,
            decoration: const InputDecoration(
              labelText: 'Backend Server URL',
              border: OutlineInputBorder(),
              filled: true,
              fillColor: BiomedicalTheme.cardNavy,
              helperText: 'Emulator: http://10.0.2.2:8000 | Physical Phone: http://<LAN-IP>:8000',
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () async {
                    try {
                      await provider.apiService.setBaseUrl(_urlController.text.trim());
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Server URL updated')),
                        );
                      }
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(e.toString())),
                        );
                      }
                    }
                  },
                  child: const Text('Save Server URL'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: () async {
                  final res = await ApiConfig.checkHealthDetailed(_urlController.text);
                  setState(() {
                    _healthOk = res.isHealthy;
                    _healthFeedback = res.message;
                  });
                },
                child: const Text('Test'),
              ),
            ],
          ),
          if (_healthFeedback.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              _healthFeedback,
              style: TextStyle(
                fontSize: 12,
                color: _healthOk ? BiomedicalTheme.accentTeal : BiomedicalTheme.accentRose,
              ),
            ),
          ],
          const SizedBox(height: 28),
          const Text('BIOMEDICAL RESEARCH METHODOLOGY',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: BiomedicalTheme.textMuted)),
          const SizedBox(height: 10),
          _buildInfoTile('Algorithm Engine', 'POS (Plane-Orthogonal-to-Skin, Wang et al. 2017)'),
          _buildInfoTile('Blood Pressure Model', 'Experimental Pulse Morphology (ISO 81060-2 Disclosure)'),
          _buildInfoTile('SpO2 Model', 'Optical RoR Research Proxy (Uncalibrated Bayer limitations)'),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: BiomedicalTheme.accentRose,
                side: const BorderSide(color: BiomedicalTheme.accentRose),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () async {
                await provider.logout(allDevices: false);
                if (context.mounted) {
                  Navigator.pushAndRemoveUntil(
                    context,
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                    (route) => false,
                  );
                }
              },
              child: const Text('Sign Out (This Device)'),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () async {
                await provider.logout(allDevices: true);
                if (context.mounted) {
                  Navigator.pushAndRemoveUntil(
                    context,
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                    (route) => false,
                  );
                }
              },
              child: const Text(
                'Sign Out All Connected Devices',
                style: TextStyle(color: BiomedicalTheme.textMuted),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoTile(String title, String desc) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: BiomedicalTheme.cardNavy,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withOpacity(0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          const SizedBox(height: 2),
          Text(desc, style: const TextStyle(fontSize: 11, color: BiomedicalTheme.textMuted)),
        ],
      ),
    );
  }
}
