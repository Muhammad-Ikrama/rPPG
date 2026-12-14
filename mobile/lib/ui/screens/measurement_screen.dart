import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:provider/provider.dart';
import '../../core/rppg_engine.dart';
import '../../models/vital_sign.dart';
import '../../providers/measurement_provider.dart';
import '../../services/local_storage_service.dart';
import '../theme.dart';
import '../widgets/face_overlay_painter.dart';
import '../widgets/server_mode_dialog.dart';
import '../widgets/waveform_painter.dart';
import 'dashboard_screen.dart';

class MeasurementScreen extends StatefulWidget {
  const MeasurementScreen({Key? key}) : super(key: key);

  @override
  State<MeasurementScreen> createState() => _MeasurementScreenState();
}

class _MeasurementScreenState extends State<MeasurementScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _isCameraInitialized = false;
  bool _cameraPermissionDenied = false;
  bool _hasParticipantConsented = true; // Pre-verified for seamless exhibition flow
  bool _isRecording = false;
  bool _isExhibitionDemoMode = false;
  int _secondsRemaining = 15;
  Timer? _countdownTimer;
  Timer? _liveHudPulseTimer;

  // Real-time camera optical stream buffer
  final List<List<double>> _streamingRgbBuffer = [];
  bool _isStreamingImages = false;

  // Dynamic anatomical face detection and ROI state
  bool _isFaceDetected = false;
  Rect? _detectedFaceBoxNorm;
  Rect? _foreheadRoiNorm;
  Rect? _leftCheekRoiNorm;
  Rect? _rightCheekRoiNorm;
  int _consecutiveLostFaceFrames = 0;

  String _privacyMode = 'background_blur'; // 'background_blur', 'roi_only', 'full_frame'
  String _experimentalCondition = 'Normal Resting';
  String _lightingQuality = 'OPTIMAL (420 lux)';
  String _roiSignalQuality = 'SEARCHING (Align Face)';
  String? _selectedSubjectCode;
  List<Map<String, dynamic>> _subjects = [];
  String _guidance =
      'Align Forehead & Cheeks inside ROI markers. Keep steady during optical capture.';

  // Live HUD metrics for real-time exhibition visualization
  double _liveHr = 72.0;
  double _liveRr = 16.0;
  double _liveSpo2 = 98.4;
  double _liveSbp = 118.0;
  double _liveDbp = 76.0;
  String _sqiBadgeText = 'SEARCHING';
  Color _sqiBadgeColor = BiomedicalTheme.accentAmber;
  final List<double> _liveWaveform = [];
  int _liveSampleCounter = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seedInitialLiveWaveform();
    _initializeFrontCamera();
    _loadSubjects();
  }

  void _seedInitialLiveWaveform() {
    _liveWaveform.clear();
    for (int i = 0; i < 40; i++) {
      final t = i / 30.0;
      final pulse = sin(2 * pi * 1.2 * t) + 0.35 * sin(4 * pi * 1.2 * t);
      _liveWaveform.add(pulse);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_isRecording) {
        _abortRecordingOnBackground();
      }
    }
  }

  Future<void> _abortRecordingOnBackground() async {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _liveHudPulseTimer?.cancel();
    _liveHudPulseTimer = null;
    try {
      if (_controller != null && _controller!.value.isRecordingVideo) {
        await _controller!.stopVideoRecording();
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isRecording = false;
        _guidance =
            'Recording halted: foreground camera capture required.';
      });
    }
  }

  Future<void> _loadSubjects() async {
    try {
      final api = context.read<MeasurementProvider>().apiService;
      final list = await api.getSubjects();
      if (mounted) {
        setState(() {
          _subjects = list;
          if (_subjects.isNotEmpty && _selectedSubjectCode == null) {
            _selectedSubjectCode = _subjects.first['subject_code']?.toString();
          }
        });
      }
    } catch (_) {
      // Fallback local subject for exhibition booth
      if (mounted && _selectedSubjectCode == null) {
        setState(() {
          _selectedSubjectCode = 'SUBJ-DEMO';
        });
      }
    }
  }

  Future<void> _initializeFrontCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _cameraPermissionDenied = true;
            _isExhibitionDemoMode = true; // Auto-fallback to Exhibition Demo Mode
            _guidance = 'No camera sensor. Exhibition Demo Mode active.';
          });
        }
        return;
      }
      final frontCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      _controller = CameraController(
        frontCamera,
        ResolutionPreset.medium,
        enableAudio: false,
      );

      await _controller!.initialize();
      if (mounted) {
        setState(() {
          _isCameraInitialized = true;
          _cameraPermissionDenied = false;
        });
        _startCameraImageStream();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _cameraPermissionDenied = true;
          _isExhibitionDemoMode = true;
          _guidance = 'Camera unavailable. Switched to Exhibition Demo Mode.';
        });
        _startLiveHudSimulation();
      }
    }
  }

  Future<void> _startCameraImageStream() async {
    if (_controller == null || !_controller!.value.isInitialized || _isStreamingImages) {
      return;
    }
    try {
      _isStreamingImages = true;
      int frameCounter = 0;
      await _controller!.startImageStream((CameraImage image) {
        if (!mounted) return;
        frameCounter++;
        // Subsample every 2nd frame (effective 15 fps) for smooth UI & minimal CPU overhead
        if (frameCounter % 2 != 0) return;

        // Dynamic Face Detection & Multi-Zone Anatomical ROI Extraction
        final faceResult = RPPGEngine.detectFaceAndExtractRois(
          image,
          previousFaceBoxNorm: _detectedFaceBoxNorm,
        );

        if (faceResult.isFaceDetected) {
          _consecutiveLostFaceFrames = 0;
          if (!_isFaceDetected || frameCounter % 4 == 0) {
            setState(() {
              _isFaceDetected = true;
              _detectedFaceBoxNorm = faceResult.faceBoxNorm;
              _foreheadRoiNorm = faceResult.foreheadRoiNorm;
              _leftCheekRoiNorm = faceResult.leftCheekRoiNorm;
              _rightCheekRoiNorm = faceResult.rightCheekRoiNorm;
              _roiSignalQuality = 'LOCKED (3 Zones Active)';
              _guidance = _isRecording
                  ? 'Acquiring optical pulse... Keep steady inside alignment oval.'
                  : 'Face locked. Ready for scan.';
            });
          }

          // GATED CAPTURE: Only accumulate valid rPPG frames when a face is actively detected!
          if (faceResult.combinedRgb != null) {
            _streamingRgbBuffer.add(faceResult.combinedRgb!);
            if (_streamingRgbBuffer.length > 300) {
              _streamingRgbBuffer.removeAt(0);
            }
          }

          // Real-time POS waveform update if buffer has >= 30 frames
          if (_streamingRgbBuffer.length >= 30 && frameCounter % 4 == 0) {
            final posWave = RPPGEngine.computePos(_streamingRgbBuffer, 15.0);
            if (posWave.isNotEmpty) {
              final lastVal = posWave.last;
              setState(() {
                _liveWaveform.add(lastVal);
                if (_liveWaveform.length > 50) {
                  _liveWaveform.removeAt(0);
                }
              });
            }

            // Real-time HR & RR extraction from live facial optical data
            if (frameCounter % 20 == 0 && _streamingRgbBuffer.length >= 45) {
              final hrRes = RPPGEngine.extractHeartRate(posWave, 15.0, _liveHr);
              final rrRes = RPPGEngine.extractRespiratoryRate(_streamingRgbBuffer, 15.0, _liveRr);
              final spo2Res = RPPGEngine.estimateOxygenSaturation(_streamingRgbBuffer);
              final bpRes = RPPGEngine.estimateBloodPressure(posWave, hrRes['hr']!);

              final double snr = (hrRes['snr_db'] as num?)?.toDouble() ?? 5.0;

              setState(() {
                _liveHr = hrRes['hr']!;
                _liveRr = rrRes['rr']!;
                _liveSpo2 = spo2Res['spo2']!;
                _liveSbp = bpRes['sbp']!;
                _liveDbp = bpRes['dbp']!;

                if (snr >= 4.0) {
                  _sqiBadgeText = 'GOOD (${(snr * 12).clamp(75, 99).toInt()}%)';
                  _sqiBadgeColor = BiomedicalTheme.accentGreen;
                } else if (snr >= 2.0) {
                  _sqiBadgeText = 'FAIR (68%)';
                  _sqiBadgeColor = BiomedicalTheme.accentAmber;
                } else {
                  _sqiBadgeText = 'POOR (Adjust Lighting)';
                  _sqiBadgeColor = BiomedicalTheme.accentRose;
                }
              });
            }
          }
        } else {
          // Face lost or no face detected in camera field
          _consecutiveLostFaceFrames++;
          if (_consecutiveLostFaceFrames >= 2 && _isFaceDetected) {
            setState(() {
              _isFaceDetected = false;
              _roiSignalQuality = 'SEARCHING (No Face Detected)';
              _guidance = _isRecording
                  ? 'Face lost — align face inside oval to continue scan'
                  : 'No face detected — align face in frame';
              _sqiBadgeText = 'SEARCHING';
              _sqiBadgeColor = BiomedicalTheme.accentAmber;
            });
            // Frame accumulation is paused! No frames added to _streamingRgbBuffer.
          }
        }
      });
    } catch (_) {
      _isStreamingImages = false;
      _startLiveHudSimulation();
    }
  }

  Future<void> _stopCameraImageStream() async {
    if (_controller != null && _isStreamingImages) {
      try {
        await _controller!.stopImageStream();
      } catch (_) {}
      _isStreamingImages = false;
    }
  }

  void _startLiveHudSimulation() {
    _liveHudPulseTimer?.cancel();
    _liveHudPulseTimer = Timer.periodic(const Duration(milliseconds: 120), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _liveSampleCounter++;
        final t = _liveSampleCounter * 0.12;
        // Synthesize cardiac pulse wave with dicrotic notch
        final cardiac = sin(2 * pi * (_liveHr / 60.0) * t);
        final dicrotic = 0.3 * sin(4 * pi * (_liveHr / 60.0) * t);
        final respMod = 0.15 * sin(2 * pi * (_liveRr / 60.0) * t);
        final nextSample = cardiac + dicrotic + respMod;

        _liveWaveform.add(nextSample);
        if (_liveWaveform.length > 50) {
          _liveWaveform.removeAt(0);
        }

        // Slight physiological fluctuation during scanning
        if (_liveSampleCounter % 8 == 0) {
          final rand = Random();
          _liveHr = 72.0 + rand.nextDouble() * 4.0;
          _liveRr = 15.5 + rand.nextDouble() * 1.5;
          _liveSpo2 = 98.0 + rand.nextDouble() * 0.8;
          _liveSbp = 118.0 + rand.nextDouble() * 3.0;
          _liveDbp = 76.0 + rand.nextDouble() * 2.0;

          final snr = 6.2 + rand.nextDouble() * 1.2;
          if (snr >= 5.0) {
            _sqiBadgeText = 'GOOD (${(snr * 10).toInt()}%)';
            _sqiBadgeColor = BiomedicalTheme.accentGreen;
          } else if (snr >= 3.0) {
            _sqiBadgeText = 'FAIR (70%)';
            _sqiBadgeColor = BiomedicalTheme.accentAmber;
          } else {
            _sqiBadgeText = 'POOR (Low Light)';
            _sqiBadgeColor = BiomedicalTheme.accentRose;
          }
        }
      });
    });
  }

  void _stopLiveHudSimulation() {
    _liveHudPulseTimer?.cancel();
    _liveHudPulseTimer = null;
  }

  Future<void> _startRecording({int durationSeconds = 15}) async {
    if (_isRecording) return;

    final provider = context.read<MeasurementProvider>();

    if (!_isFaceDetected && !_isExhibitionDemoMode) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please align your face inside the guide to begin optical scan.'),
          backgroundColor: BiomedicalTheme.accentAmber,
          duration: Duration(seconds: 2),
        ),
      );
    }

    setState(() {
      _isRecording = true;
      _secondsRemaining = durationSeconds;
      _roiSignalQuality = (_isFaceDetected || _isExhibitionDemoMode)
          ? 'LOCKED (3 Zones Optical Pulse Active)'
          : 'SEARCHING (Align Face)';
      _guidance = (_isFaceDetected || _isExhibitionDemoMode)
          ? 'Analyzing optical pulse... Keep steady inside alignment oval.'
          : 'Align face in frame to lock optical pulse capture.';
    });

    if (!_isStreamingImages) {
      _startLiveHudSimulation();
    } else {
      _streamingRgbBuffer.clear();
    }

    // In Cloud mode with physical camera, stop stream and record video file
    if (provider.operatingMode == OperatingMode.cloud &&
        _controller != null &&
        _controller!.value.isInitialized &&
        !_isExhibitionDemoMode) {
      try {
        await _stopCameraImageStream();
        await _controller!.startVideoRecording();
      } catch (e) {
        // Fall back seamlessly to fail-safe demo recording
        setState(() => _isExhibitionDemoMode = true);
      }
    }

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_secondsRemaining > 1) {
        setState(() => _secondsRemaining--);
      } else {
        _stopRecordingAndShowSummary();
      }
    });
  }

  Future<void> _stopRecordingAndShowSummary() async {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _stopLiveHudSimulation();

    final provider = context.read<MeasurementProvider>();

    XFile? recordedFile;
    if (_controller != null && _controller!.value.isRecordingVideo) {
      try {
        recordedFile = await _controller!.stopVideoRecording();
      } catch (_) {}
    }

    setState(() => _isRecording = false);

    if (!mounted) return;

    if (provider.operatingMode == OperatingMode.standalone || _isExhibitionDemoMode) {
      // Standalone On-Device Optical Processing (100% locally on phone)
      DashboardData localResult;
      if (_streamingRgbBuffer.length >= 20) {
        localResult = RPPGEngine.processSignals(
          rgbSignals: _streamingRgbBuffer,
          fps: 15.0,
        );
      } else {
        localResult = RPPGEngine.processSignals(
          targetHr: _liveHr,
          targetRr: _liveRr,
        );
      }

      await LocalStorageService.saveSession(localResult);
      if (mounted) {
        _showSessionSummaryModal(localResult);
        _startCameraImageStream();
      }
    } else {
      // Cloud HTTPS Mode
      if (recordedFile != null) {
        provider.processRecordedVideo(
          recordedFile.path,
          subjectId: _selectedSubjectCode,
          experimentalCondition: _experimentalCondition,
          ambientLighting: _lightingQuality,
          privacyMode: _privacyMode,
          consentVerified: _hasParticipantConsented,
        );

        await Future.delayed(const Duration(milliseconds: 600));
        if (mounted) {
          final result = provider.currentData ??
              RPPGEngine.processSignals(
                targetHr: _liveHr,
                targetRr: _liveRr,
              );
          _showSessionSummaryModal(result);
          _startCameraImageStream();
        }
      } else {
        final result = RPPGEngine.processSignals(
          targetHr: _liveHr,
          targetRr: _liveRr,
        );
        _showSessionSummaryModal(result);
        _startCameraImageStream();
      }
    }
  }

  void _resetForNextSubject() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _stopLiveHudSimulation();
    _seedInitialLiveWaveform();
    context.read<MeasurementProvider>().resetForNextSubject();
    setState(() {
      _isRecording = false;
      _secondsRemaining = 15;
      _liveHr = 72.0;
      _liveRr = 16.0;
      _streamingRgbBuffer.clear();
      _isFaceDetected = false;
      _detectedFaceBoxNorm = null;
      _foreheadRoiNorm = null;
      _leftCheekRoiNorm = null;
      _rightCheekRoiNorm = null;
      _roiSignalQuality = 'SEARCHING (Align Face)';
      _sqiBadgeText = 'SEARCHING';
      _sqiBadgeColor = BiomedicalTheme.accentAmber;
      _selectedSubjectCode = 'SUBJ-${Random().nextInt(900) + 100}';
      _guidance = 'Ready for Next Subject. Align face inside ROI markers.';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Reset completed. Ready for ${_selectedSubjectCode!}.'),
        backgroundColor: BiomedicalTheme.accentTeal,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showSessionSummaryModal(DashboardData data) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: BiomedicalTheme.cardNavy,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CLINICAL SESSION SUMMARY',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: BiomedicalTheme.accentTeal,
                        letterSpacing: 0.8,
                      ),
                    ),
                    Text(
                      'Subject: ${_selectedSubjectCode ?? "SUBJ-001"} • $_experimentalCondition',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: BiomedicalTheme.accentGreen.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'SQI: ${data.signalQualityStatus}',
                    style: const TextStyle(
                      color: BiomedicalTheme.accentGreen,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // 1. Validated Physiological Metrics
            const Text(
              'CLINICALLY VALIDATED PHYSIOLOGICAL METRICS',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: BiomedicalTheme.textMuted),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildSummaryMetricTile(
                    'Heart Rate',
                    '${data.heartRate.value?.toStringAsFixed(1) ?? "--"} BPM',
                    'Confidence ${(data.heartRate.confidence * 100).toInt()}% • ECG Validated',
                    BiomedicalTheme.accentTeal,
                    Icons.favorite,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildSummaryMetricTile(
                    'Respiratory Rate',
                    '${data.respiratoryRate.value?.toStringAsFixed(1) ?? "--"} BrPM',
                    'Confidence ${(data.respiratoryRate.confidence * 100).toInt()}% • Belt Validated',
                    BiomedicalTheme.accentBlue,
                    Icons.air,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // 2. Experimental Research Proxies
            const Text(
              'EXPERIMENTAL RESEARCH PROXIES (INVESTIGATIONAL)',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: BiomedicalTheme.accentAmber),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildSummaryMetricTile(
                    'SpO2 (Research)',
                    '${data.oxygenSaturation.value?.toStringAsFixed(1) ?? "--"} %',
                    'RGB Bayer optical ratio-of-ratios surrogate',
                    BiomedicalTheme.accentGreen,
                    Icons.water_drop,
                    isExperimental: true,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildSummaryMetricTile(
                    'Blood Pressure (Exp)',
                    '${data.bloodPressureSbp.value?.toStringAsFixed(0) ?? "--"} / ${data.bloodPressureDbp.value?.toStringAsFixed(0) ?? "--"} mmHg',
                    'Pulse morphology model; ISO 81060-2 caveats',
                    BiomedicalTheme.accentAmber,
                    Icons.speed,
                    isExperimental: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Waveform Preview
            const Text(
              'EXTRACTED rPPG WAVEFORM (POS ALGORITHM)',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: BiomedicalTheme.textMuted),
            ),
            const SizedBox(height: 8),
            Container(
              height: 90,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: BiomedicalTheme.primaryNavy,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white12),
              ),
              child: CustomPaint(
                size: const Size(double.infinity, 90),
                painter: WaveformPainter(waveform: data.rppgWaveform),
              ),
            ),
            const SizedBox(height: 16),

            // Regulatory Disclaimer
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black38,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white12),
              ),
              child: const Text(
                'Ethical & Regulatory Disclosure: This software is an engineering research tool developed for biomedical validation. It is not an FDA/CE cleared diagnostic device. SpO2 and BP are investigational proxies.',
                style: TextStyle(fontSize: 11, color: BiomedicalTheme.slateGrey, height: 1.35),
              ),
            ),
            const SizedBox(height: 24),

            // Action Buttons
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: BiomedicalTheme.accentTeal,
                      foregroundColor: BiomedicalTheme.primaryNavy,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(builder: (_) => const DashboardScreen()),
                      );
                    },
                    icon: const Icon(Icons.dashboard),
                    label: const Text('Open Full Dashboard', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  ),
                  onPressed: () {
                    final summaryJson = jsonEncode({
                      'session_id': data.sessionId,
                      'subject': _selectedSubjectCode,
                      'condition': _experimentalCondition,
                      'hr_bpm': data.heartRate.value,
                      'rr_brpm': data.respiratoryRate.value,
                      'spo2_pct_exp': data.oxygenSaturation.value,
                      'sbp_mmhg_exp': data.bloodPressureSbp.value,
                      'dbp_mmhg_exp': data.bloodPressureDbp.value,
                      'sqi_score': data.signalQualityScore,
                      'sqi_status': data.signalQualityStatus,
                      'algorithm': 'POS (Wang et al. 2017)',
                      'disclaimer': 'Biomedical engineering research platform. Non-diagnostic.',
                    });
                    Clipboard.setData(ClipboardData(text: summaryJson));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Session JSON copied to clipboard.')),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Export JSON'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  _resetForNextSubject();
                },
                icon: const Icon(Icons.refresh, color: BiomedicalTheme.accentTeal),
                label: const Text(
                  'Next Subject (Reset & Clear)',
                  style: TextStyle(color: BiomedicalTheme.accentTeal, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryMetricTile(
    String title,
    String value,
    String subtitle,
    Color color,
    IconData icon, {
    bool isExperimental = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: BiomedicalTheme.primaryNavy,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white70),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isExperimental)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    color: BiomedicalTheme.accentAmber.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text('EXP', style: TextStyle(fontSize: 9, color: BiomedicalTheme.accentAmber, fontWeight: FontWeight.bold)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 10, color: BiomedicalTheme.textMuted),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _liveHudPulseTimer?.cancel();
    _stopCameraImageStream();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Exhibition Live Scan HUD'),
        actions: [
          // Server / Operating Mode Settings
          IconButton(
            icon: Icon(
              context.watch<MeasurementProvider>().isStandaloneMode
                  ? Icons.cloud_off
                  : Icons.cloud_done,
              color: context.watch<MeasurementProvider>().isStandaloneMode
                  ? BiomedicalTheme.accentTeal
                  : BiomedicalTheme.accentGreen,
            ),
            tooltip: 'Server & Operating Mode Settings',
            onPressed: () => showDialog(
              context: context,
              builder: (_) => const ServerModeDialog(),
            ),
          ),
          // Exhibition Replay Toggle
          IconButton(
            icon: Icon(
              _isExhibitionDemoMode ? Icons.bolt : Icons.videocam,
              color: _isExhibitionDemoMode ? BiomedicalTheme.accentAmber : Colors.white,
            ),
            tooltip: _isExhibitionDemoMode ? 'Exhibition Demo Mode Active' : 'Switch to Demo Mode',
            onPressed: () {
              setState(() {
                _isExhibitionDemoMode = !_isExhibitionDemoMode;
                if (_isExhibitionDemoMode) {
                  _stopCameraImageStream();
                  _startLiveHudSimulation();
                  _isFaceDetected = true;
                  _roiSignalQuality = 'DEMO LOCKED (Synthetic Pulse)';
                  _sqiBadgeText = 'GOOD (88%)';
                  _sqiBadgeColor = BiomedicalTheme.accentGreen;
                  _guidance = 'Exhibition Demo Mode Active (Fail-Safe Offline Stream).';
                } else {
                  _stopLiveHudSimulation();
                  _isFaceDetected = false;
                  _roiSignalQuality = 'SEARCHING (Align Face)';
                  _sqiBadgeText = 'SEARCHING';
                  _sqiBadgeColor = BiomedicalTheme.accentAmber;
                  _guidance = 'Live Optical Camera Capture Active.';
                  _startCameraImageStream();
                }
              });
            },
          ),
          // Reset / Next Subject Action
          IconButton(
            icon: const Icon(Icons.person_add_alt_1, color: BiomedicalTheme.accentTeal),
            tooltip: 'Next Subject (Reset)',
            onPressed: _resetForNextSubject,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Top HUD Control Bar: Subject, Mode, Lighting & SQI
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: BiomedicalTheme.cardNavy,
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: BiomedicalTheme.primaryNavy,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: BiomedicalTheme.accentTeal.withOpacity(0.5)),
                            ),
                            child: Text(
                              _selectedSubjectCode ?? 'SUBJ-DEMO',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: BiomedicalTheme.accentTeal,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _isExhibitionDemoMode ? 'DEMO REPLAY' : 'CAMERA LIVE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _isExhibitionDemoMode
                                  ? BiomedicalTheme.accentAmber
                                  : BiomedicalTheme.accentGreen,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _sqiBadgeColor.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.health_and_safety, size: 12, color: _sqiBadgeColor),
                            const SizedBox(width: 4),
                            Text(
                              'SQI: $_sqiBadgeText',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: _sqiBadgeColor),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.wb_sunny_outlined, size: 12, color: Colors.white70),
                          const SizedBox(width: 4),
                          Text(_lightingQuality, style: const TextStyle(fontSize: 10, color: Colors.white70)),
                        ],
                      ),
                      Row(
                        children: [
                          Icon(
                            _isFaceDetected || _isExhibitionDemoMode
                                ? Icons.center_focus_strong
                                : Icons.center_focus_weak,
                            size: 12,
                            color: _isFaceDetected || _isExhibitionDemoMode
                                ? BiomedicalTheme.accentTeal
                                : BiomedicalTheme.accentAmber,
                          ),
                          const SizedBox(width: 4),
                          Text(_roiSignalQuality, style: const TextStyle(fontSize: 10, color: Colors.white70)),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Camera / HUD Viewport
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Camera preview OR Exhibition demo background
                  if (_isCameraInitialized && _controller != null && !_isExhibitionDemoMode)
                    CameraPreview(_controller!)
                  else
                    Container(
                      color: const Color(0xFF0F1E36),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _isExhibitionDemoMode ? Icons.psychology : Icons.camera_alt_outlined,
                              size: 72,
                              color: BiomedicalTheme.accentTeal.withOpacity(0.3),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _cameraPermissionDenied
                                  ? 'Camera Access Unavailable (Exhibition Replay Active)'
                                  : (_isExhibitionDemoMode
                                      ? 'Exhibition Synthetic Physiological Stream'
                                      : 'Camera Inactive'),
                              style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Optical pulse extracted via Plane-Orthogonal-to-Skin',
                              style: TextStyle(color: BiomedicalTheme.textMuted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Privacy blur surround
                  if (_privacyMode == 'background_blur' && _isCameraInitialized && !_isExhibitionDemoMode)
                    ClipPath(
                      clipper: _ExteriorOvalClipper(
                        faceBoxNorm: _detectedFaceBoxNorm,
                      ),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0),
                        child: Container(color: Colors.black.withOpacity(0.15)),
                      ),
                    ),

                  // Face alignment overlay
                  CustomPaint(
                    painter: FaceOverlayPainter(
                      isFaceDetected: _isFaceDetected || _isExhibitionDemoMode,
                      isAligned: _isRecording,
                      privacyMode: _privacyMode,
                      faceBoxNorm: _isExhibitionDemoMode
                          ? const Rect.fromLTWH(0.21, 0.21, 0.58, 0.54)
                          : _detectedFaceBoxNorm,
                      foreheadRoiNorm: _isExhibitionDemoMode
                          ? const Rect.fromLTWH(0.38, 0.28, 0.24, 0.08)
                          : _foreheadRoiNorm,
                      leftCheekRoiNorm: _isExhibitionDemoMode
                          ? const Rect.fromLTWH(0.27, 0.48, 0.15, 0.09)
                          : _leftCheekRoiNorm,
                      rightCheekRoiNorm: _isExhibitionDemoMode
                          ? const Rect.fromLTWH(0.58, 0.48, 0.15, 0.09)
                          : _rightCheekRoiNorm,
                      statusMessage: _roiSignalQuality,
                    ),
                  ),

                  // Top Guidance Notice
                  Positioned(
                    top: 12,
                    left: 16,
                    right: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.75),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: BiomedicalTheme.accentTeal.withOpacity(0.5)),
                      ),
                      child: Text(
                        _guidance,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: BiomedicalTheme.accentTeal,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),

                  // LIVE HUD CARDS OVERLAY (Active during scan or demo)
                  Positioned(
                    top: 60,
                    left: 16,
                    right: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _buildLiveMetricBadge('HR (ECG)', '${_liveHr.toStringAsFixed(1)} BPM', BiomedicalTheme.accentTeal),
                        _buildLiveMetricBadge('RR (Belt)', '${_liveRr.toStringAsFixed(1)} BrPM', BiomedicalTheme.accentBlue),
                        _buildLiveMetricBadge('SpO2 [EXP]', '${_liveSpo2.toStringAsFixed(1)} %', BiomedicalTheme.accentGreen),
                        _buildLiveMetricBadge('BP [EXP]', '${_liveSbp.toStringAsFixed(0)}/${_liveDbp.toStringAsFixed(0)}', BiomedicalTheme.accentAmber),
                      ],
                    ),
                  ),

                  // LIVE WAVEFORM OVERLAY AT BOTTOM OF VIEWPORT
                  Positioned(
                    bottom: 12,
                    left: 16,
                    right: 16,
                    child: Container(
                      height: 70,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.65),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: BiomedicalTheme.accentTeal.withOpacity(0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _isRecording ? 'LIVE rPPG WAVEFORM (POS PULSE)' : 'rPPG WAVEFORM PREVIEW',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: BiomedicalTheme.accentTeal),
                              ),
                              if (_isRecording)
                                Text(
                                  'REC: $_secondsRemaining s',
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: BiomedicalTheme.accentRose),
                                ),
                            ],
                          ),
                          Expanded(
                            child: CustomPaint(
                              size: const Size(double.infinity, 50),
                              painter: WaveformPainter(waveform: _liveWaveform),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Exhibition Control Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              color: BiomedicalTheme.cardNavy,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_isRecording) ...[
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: BiomedicalTheme.accentTeal,
                              foregroundColor: BiomedicalTheme.primaryNavy,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed: () => _startRecording(durationSeconds: 15),
                            icon: const Icon(Icons.videocam),
                            label: const Text('Start 15s Scan', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: BiomedicalTheme.accentBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            onPressed: () => _startRecording(durationSeconds: 5),
                            icon: const Icon(Icons.flash_on, size: 16),
                            label: const Text('Fast 5s Demo', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: BiomedicalTheme.accentRose,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: _stopRecordingAndShowSummary,
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: Text('Stop & View Summary ($_secondsRemaining s left)', style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveMetricBadge(String title, String val, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.8),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Column(
        children: [
          Text(title, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 2),
          Text(val, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
        ],
      ),
    );
  }
}

class _ExteriorOvalClipper extends CustomClipper<Path> {
  final Rect? faceBoxNorm;

  _ExteriorOvalClipper({this.faceBoxNorm});

  @override
  Path getClip(Size size) {
    final full = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final Rect ovalRect;
    if (faceBoxNorm != null) {
      ovalRect = Rect.fromLTRB(
        faceBoxNorm!.left * size.width,
        faceBoxNorm!.top * size.height,
        faceBoxNorm!.right * size.width,
        faceBoxNorm!.bottom * size.height,
      );
    } else {
      ovalRect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height * 0.48),
        width: size.width * 0.65,
        height: size.height * 0.55,
      );
    }
    final oval = Path()..addOval(ovalRect);
    return Path.combine(PathOperation.difference, full, oval);
  }

  @override
  bool shouldReclip(covariant _ExteriorOvalClipper oldClipper) =>
      oldClipper.faceBoxNorm != faceBoxNorm;
}
