import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/api_config.dart';
import '../../providers/measurement_provider.dart';
import '../theme.dart';
import '../widgets/server_mode_dialog.dart';
import 'dashboard_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({Key? key}) : super(key: key);

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _nameController = TextEditingController();

  bool _isRegister = false;
  bool _consent = false;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  String? _localValidationError;

  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'Email address is required.';
    if (!_emailRegex.hasMatch(v)) return 'Enter a valid email address.';
    return null;
  }

  String? _validatePassword(String? value) {
    final v = value ?? '';
    if (v.isEmpty) return 'Password is required.';
    if (v.length < 6) return 'Password must be at least 6 characters.';
    return null;
  }

  Future<void> _submit(MeasurementProvider provider) async {
    setState(() => _localValidationError = null);
    provider.clearError();

    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (_isRegister) {
      if (_nameController.text.trim().isEmpty) {
        setState(() => _localValidationError = 'Full name is required for registration.');
        return;
      }
      if (password != _confirmPasswordController.text) {
        setState(() => _localValidationError = 'Password and confirmation do not match.');
        return;
      }
      if (!_consent) {
        setState(() => _localValidationError =
            'Explicit research consent must be accepted before registration.');
        return;
      }

      final ok = await provider.register(
        email,
        password,
        _nameController.text.trim(),
        _consent,
      );
      if (ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Account registered and signed in securely.'),
            backgroundColor: BiomedicalTheme.accentTeal,
          ),
        );
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
          (route) => false,
        );
      }
    } else {
      final ok = await provider.login(email, password);
      if (ok && mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
          (route) => false,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MeasurementProvider>();
    final displayError = _localValidationError ?? provider.errorMessage;
    final isNetErr = _localValidationError == null && provider.isNetworkError;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isRegister ? 'Researcher Registration' : 'Researcher Sign In'),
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _isRegister ? 'Create Research Account' : 'Sign In to Research Backend',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  _isRegister
                      ? 'Register your researcher account once to access studies across multiple Android devices.'
                      : 'Sign in with your registered email and password. Sessions synchronize across your devices.',
                  style: const TextStyle(fontSize: 13, color: BiomedicalTheme.textMuted),
                ),
                const SizedBox(height: 16),
                if (_isRegister) ...[
                  TextFormField(
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Full name is required.' : null,
                    decoration: const InputDecoration(
                      labelText: 'Full Name',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                      filled: true,
                      fillColor: BiomedicalTheme.cardNavy,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                TextFormField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  validator: _validateEmail,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                    hintText: 'researcher@institution.edu',
                    prefixIcon: Icon(Icons.email_outlined),
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: BiomedicalTheme.cardNavy,
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _passwordController,
                  obscureText: _obscurePassword,
                  textInputAction:
                      _isRegister ? TextInputAction.next : TextInputAction.done,
                  validator: _validatePassword,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                      icon: Icon(
                        _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                    ),
                    border: const OutlineInputBorder(),
                    filled: true,
                    fillColor: BiomedicalTheme.cardNavy,
                  ),
                ),
                if (_isRegister) ...[
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _confirmPasswordController,
                    obscureText: _obscureConfirmPassword,
                    textInputAction: TextInputAction.done,
                    validator: (v) {
                      if (v == null || v.isEmpty) return 'Please confirm your password.';
                      if (v != _passwordController.text) return 'Passwords do not match.';
                      return null;
                    },
                    decoration: InputDecoration(
                      labelText: 'Confirm Password',
                      prefixIcon: const Icon(Icons.lock_reset_outlined),
                      suffixIcon: IconButton(
                        tooltip: _obscureConfirmPassword ? 'Show password' : 'Hide password',
                        icon: Icon(
                          _obscureConfirmPassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                            () => _obscureConfirmPassword = !_obscureConfirmPassword),
                      ),
                      border: const OutlineInputBorder(),
                      filled: true,
                      fillColor: BiomedicalTheme.cardNavy,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BiomedicalTheme.cardNavy,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _consent ? BiomedicalTheme.accentTeal : Colors.white24,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: _consent,
                          activeColor: BiomedicalTheme.accentTeal,
                          onChanged: (v) => setState(() => _consent = v ?? false),
                        ),
                        const Expanded(
                          child: Text(
                            'I consent to facial video recording under biomedical research protocols and pseudonymized ID storage for vital sign estimation.',
                            style: TextStyle(fontSize: 12, color: Colors.white70),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (displayError != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 16.0),
                    decoration: BoxDecoration(
                      color: (isNetErr
                              ? BiomedicalTheme.accentAmber
                              : BiomedicalTheme.accentRose)
                          .withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: (isNetErr
                                ? BiomedicalTheme.accentAmber
                                : BiomedicalTheme.accentRose)
                            .withOpacity(0.5),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          isNetErr ? Icons.wifi_off : Icons.error_outline,
                          color: isNetErr
                              ? BiomedicalTheme.accentAmber
                              : BiomedicalTheme.accentRose,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            displayError,
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: provider.isLoading ? null : () => _submit(provider),
                    child: provider.isLoading
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: BiomedicalTheme.primaryNavy,
                            ),
                          )
                        : Text(_isRegister ? 'Create Account & Sign In' : 'Sign In'),
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: TextButton(
                    onPressed: provider.isLoading
                        ? null
                        : () {
                            provider.clearError();
                            setState(() {
                              _localValidationError = null;
                              _isRegister = !_isRegister;
                              _consent = false;
                            });
                          },
                    child: Text(
                      _isRegister
                          ? 'Already have an account? Sign in'
                          : 'New researcher? Create account',
                      style: const TextStyle(color: BiomedicalTheme.accentTeal),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BiomedicalTheme.accentTeal,
                      side: const BorderSide(color: BiomedicalTheme.accentTeal),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                    onPressed: () {
                      provider.enterExhibitionGuestSession();
                      Navigator.pushAndRemoveUntil(
                        context,
                        MaterialPageRoute(builder: (_) => const DashboardScreen()),
                        (route) => false,
                      );
                    },
                    icon: const Icon(Icons.bolt, size: 16),
                    label: const Text('Exhibition Demo Mode (Instant Offline)'),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton.icon(
                    onPressed: () => _showServerConfigDialog(context, provider),
                    icon: const Icon(Icons.settings_ethernet,
                        size: 16, color: BiomedicalTheme.slateGrey),
                    label: Text(
                      'Server: ${provider.apiService.baseUrl}',
                      style: const TextStyle(fontSize: 12, color: BiomedicalTheme.slateGrey),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showServerConfigDialog(BuildContext context, MeasurementProvider provider) {
    final controller = TextEditingController(text: provider.apiService.baseUrl);
    String probeStatus = '';
    bool isHealthy = false;
    bool isProbing = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: BiomedicalTheme.cardNavy,
          title: const Text('Configure Backend Server URL', style: TextStyle(fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Choose environment or enter your backend LAN / HTTPS URL (avoid localhost on physical phones):',
                  style: TextStyle(fontSize: 12, color: BiomedicalTheme.textMuted),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: 'Backend Base URL',
                    hintText: 'https://your-rppg-backend.example.com',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('Production HTTPS', style: TextStyle(fontSize: 10)),
                      onPressed: () => controller.text = ApiConfig.productionPlaceholderUrl,
                    ),
                    ActionChip(
                      label: const Text('Physical Phone LAN Template', style: TextStyle(fontSize: 10)),
                      onPressed: () => controller.text = ApiConfig.physicalDeviceHintUrl,
                    ),
                    ActionChip(
                      label: const Text('Emulator (10.0.2.2)', style: TextStyle(fontSize: 10)),
                      onPressed: () => controller.text = ApiConfig.emulatorUrl,
                    ),
                    ActionChip(
                      label: const Text('USB Cable / ADB (127.0.0.1)', style: TextStyle(fontSize: 10)),
                      onPressed: () => controller.text = ApiConfig.localDevUrl,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white12,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      onPressed: isProbing
                          ? null
                          : () async {
                              setDialogState(() {
                                isProbing = true;
                                probeStatus = 'Checking /health...';
                              });
                              final result = await ApiConfig.checkHealthDetailed(controller.text);
                              setDialogState(() {
                                isProbing = false;
                                isHealthy = result.isHealthy;
                                probeStatus = result.message;
                              });
                            },
                      icon: const Icon(Icons.wifi_tethering, size: 14),
                      label: const Text('Test Connection', style: TextStyle(fontSize: 11)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        probeStatus,
                        style: TextStyle(
                          fontSize: 11,
                          color: probeStatus.isEmpty
                              ? Colors.white70
                              : (isHealthy ? BiomedicalTheme.accentTeal : BiomedicalTheme.accentRose),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final url = controller.text.trim();
                try {
                  await provider.apiService.setBaseUrl(url);
                  provider.clearError();
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) setState(() {});
                } catch (e) {
                  setDialogState(() {
                    isHealthy = false;
                    probeStatus = e.toString();
                  });
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
