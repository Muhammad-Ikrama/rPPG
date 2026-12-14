import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/measurement_provider.dart';
import '../theme.dart';
import '../widgets/server_mode_dialog.dart';
import '../widgets/vital_card.dart';
import '../widgets/waveform_painter.dart';
import 'history_screen.dart';
import 'login_screen.dart';
import 'measurement_screen.dart';
import 'research_screen.dart';
import 'settings_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MeasurementProvider>();
    final data = provider.currentData;
    final user = provider.currentUser;

    return Scaffold(
      appBar: AppBar(
        title: const Text('rPPG Vital Signs Dashboard'),
        actions: [
          IconButton(
            icon: Icon(
              provider.isStandaloneMode ? Icons.cloud_off : Icons.cloud_done,
              color: provider.isStandaloneMode
                  ? BiomedicalTheme.accentTeal
                  : BiomedicalTheme.accentGreen,
            ),
            tooltip: 'Server & Operating Mode Settings',
            onPressed: () => showDialog(
              context: context,
              builder: (_) => const ServerModeDialog(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.biotech_outlined),
            tooltip: 'Biomedical Research Lab',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ResearchScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Measurement History',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const HistoryScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings & Devices',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Sign Out',
            onPressed: () async {
              await provider.logout();
              if (context.mounted) {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                );
              }
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (user != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BiomedicalTheme.cardNavy,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BiomedicalTheme.accentTeal.withOpacity(0.3)),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: BiomedicalTheme.accentTeal.withOpacity(0.18),
                      child: const Icon(Icons.verified_user,
                          color: BiomedicalTheme.accentTeal, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                          Text(
                            '${user.email}  •  ID: ${user.pseudonymId}',
                            style: const TextStyle(
                                fontSize: 11, color: BiomedicalTheme.textMuted),
                          ),
                        ],
                      ),
                    ),
                    if (provider.isOfflineDegraded)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: BiomedicalTheme.accentAmber.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'OFFLINE',
                          style: TextStyle(
                            color: BiomedicalTheme.accentAmber,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: BiomedicalTheme.accentGreen.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'ONLINE',
                          style: TextStyle(
                            color: BiomedicalTheme.accentGreen,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (provider.pendingUploads.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BiomedicalTheme.accentAmber.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BiomedicalTheme.accentAmber.withOpacity(0.5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.cloud_upload_outlined,
                        color: BiomedicalTheme.accentAmber, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${provider.pendingUploads.length} recorded session(s) queued offline. Data is preserved locally.',
                        style: const TextStyle(fontSize: 12, color: Colors.white),
                      ),
                    ),
                    ElevatedButton(
                      onPressed: provider.isLoading
                          ? null
                          : () async {
                              final count = await provider.syncPendingUploads();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Synchronized $count queued session(s).'),
                                  ),
                                );
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: BiomedicalTheme.accentAmber,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      child: const Text('Sync Queue', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            // Top action bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Subject Physiological Status',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text(
                      data != null
                          ? 'Session: ${data.sessionId.substring(0, data.sessionId.length >= 8 ? 8 : data.sessionId.length)}'
                          : 'No active session. Run measurement or verification.',
                      style: const TextStyle(fontSize: 12, color: BiomedicalTheme.textMuted),
                    ),
                  ],
                ),
                ElevatedButton.icon(
                  onPressed: provider.isLoading ? null : () => provider.runDemo(),
                  icon: const Icon(Icons.play_arrow, size: 16),
                  label: const Text('Run Stream', style: TextStyle(fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // 4 Dedicated Measurement Cards: HR, RR, SpO2, BP
            if (data != null) ...[
              VitalCard(
                title: 'Heart Rate (HR)',
                metric: data.heartRate,
                icon: Icons.favorite,
                accentColor: BiomedicalTheme.accentTeal,
              ),
              const SizedBox(height: 12),
              VitalCard(
                title: 'Respiratory Rate (RR)',
                metric: data.respiratoryRate,
                icon: Icons.air,
                accentColor: BiomedicalTheme.accentBlue,
              ),
              const SizedBox(height: 12),
              VitalCard(
                title: 'Oxygen Saturation (SpO2)',
                metric: data.oxygenSaturation,
                icon: Icons.water_drop,
                accentColor: BiomedicalTheme.accentGreen,
              ),
              const SizedBox(height: 12),
              VitalCard(
                title: 'Blood Pressure (SBP/DBP)',
                metric: data.bloodPressureSbp,
                displayValue:
                    '${data.bloodPressureSbp.value?.toStringAsFixed(0) ?? "--"} / ${data.bloodPressureDbp.value?.toStringAsFixed(0) ?? "--"}',
                icon: Icons.speed,
                accentColor: BiomedicalTheme.accentAmber,
              ),
              const SizedBox(height: 20),

              // Waveform Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: BiomedicalTheme.cardNavy,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Reconstructed rPPG Waveform',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                        Text('POS Filtered',
                            style: TextStyle(fontSize: 11, color: BiomedicalTheme.accentTeal)),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 120,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: WaveformPainter(waveform: data.rppgWaveform),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Signal Quality Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: BiomedicalTheme.cardNavy,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: BiomedicalTheme.accentTeal.withOpacity(0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${(data.signalQualityScore * 100).toInt()}%',
                        style: const TextStyle(
                          color: BiomedicalTheme.accentTeal,
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Quality: ${data.signalQualityStatus}',
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          const SizedBox(height: 2),
                          Text(
                            data.qualityGuidance,
                            style: const TextStyle(
                                fontSize: 11, color: BiomedicalTheme.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 56.0),
                  child: Column(
                    children: [
                      Icon(Icons.videocam_outlined,
                          size: 64, color: BiomedicalTheme.slateGrey.withOpacity(0.5)),
                      const SizedBox(height: 16),
                      const Text('Ready for Optical Capture',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text(
                        'Synchronized sessions on server: ${provider.history.length}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13, color: BiomedicalTheme.textMuted),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: provider.isLoading ? null : () => provider.runDemo(),
                        child: const Text('Run Verification Stream'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 80),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: BiomedicalTheme.accentTeal,
        foregroundColor: BiomedicalTheme.primaryNavy,
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const MeasurementScreen()),
          );
        },
        icon: const Icon(Icons.camera_alt),
        label: const Text('Start Camera Measurement',
            style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}
