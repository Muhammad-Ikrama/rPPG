import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/measurement_provider.dart';
import '../theme.dart';
import '../widgets/server_mode_dialog.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MeasurementProvider>();

    if (provider.isInitializing) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(color: BiomedicalTheme.accentTeal),
              SizedBox(height: 16),
              Text(
                'Restoring secure research session...',
                style: TextStyle(color: BiomedicalTheme.textMuted, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }

    if (provider.isAuthenticated) {
      return const DashboardScreen();
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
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
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28.0, vertical: 36.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 20),
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: BiomedicalTheme.accentTeal.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: BiomedicalTheme.accentTeal, width: 2),
                    ),
                    child: const Icon(Icons.favorite, color: BiomedicalTheme.accentTeal, size: 30),
                  ),
                  const SizedBox(height: 28),
                  const Text(
                    'rPPG Vital Signs\nMonitoring',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Non-contact physiological estimation using Plane-Orthogonal-to-Skin (POS) optical computer vision.',
                    style: TextStyle(
                      fontSize: 15,
                      color: BiomedicalTheme.textMuted,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 24),
                  _buildFeatureBullet(Icons.check_circle_outline, 'Heart Rate & Respiratory Rate estimation'),
                  _buildFeatureBullet(Icons.check_circle_outline, 'Experimental SpO2 & Blood Pressure analysis'),
                  _buildFeatureBullet(Icons.lock_outline, 'Multi-device backend authentication & encrypted token storage'),
                ],
              ),
              Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const LoginScreen()),
                        );
                      },
                      child: const Text('Access Research System (Sign In)'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: BiomedicalTheme.accentTeal,
                        side: const BorderSide(color: BiomedicalTheme.accentTeal),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () {
                        provider.enterExhibitionGuestSession();
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => const DashboardScreen()),
                        );
                      },
                      icon: const Icon(Icons.bolt, size: 18),
                      label: const Text('Exhibition Demo Mode (Instant Offline)'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Developed for Biomedical Engineering Research\nNot a certified diagnostic medical device',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: BiomedicalTheme.slateGrey),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeatureBullet(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        children: [
          Icon(icon, color: BiomedicalTheme.accentTeal, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 13, color: Colors.white70)),
          ),
        ],
      ),
    );
  }
}
