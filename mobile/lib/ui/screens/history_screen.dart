import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/measurement_provider.dart';
import '../theme.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({Key? key}) : super(key: key);

  Future<void> _showReferenceDialog(
    BuildContext context,
    MeasurementProvider provider,
    String sessionId,
  ) async {
    final hrCtrl = TextEditingController();
    final rrCtrl = TextEditingController();
    final spo2Ctrl = TextEditingController();
    final sbpCtrl = TextEditingController();
    final dbpCtrl = TextEditingController();
    final devCtrl = TextEditingController(text: 'Patient Monitor');
    final notesCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BiomedicalTheme.cardNavy,
        title: const Text(
          'Channel B: Verified Patient Monitor Reference',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Enter verified patient monitor readings (never fabricated or auto-extracted without verification).',
                style: TextStyle(fontSize: 11, color: BiomedicalTheme.textMuted),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: hrCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Reference Heart Rate (BPM)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: rrCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Reference Respiratory Rate (BrPM)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: spo2Ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Reference SpO2 (%)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: sbpCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Systolic BP (mmHg)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: dbpCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Diastolic BP (mmHg)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: devCtrl,
                decoration: const InputDecoration(
                  labelText: 'Monitor Device Model',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Operator Notes',
                  border: OutlineInputBorder(),
                ),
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
              try {
                final payload = <String, dynamic>{
                  if (double.tryParse(hrCtrl.text.trim()) != null)
                    'hr_bpm': double.parse(hrCtrl.text.trim()),
                  if (double.tryParse(rrCtrl.text.trim()) != null)
                    'rr_brpm': double.parse(rrCtrl.text.trim()),
                  if (double.tryParse(spo2Ctrl.text.trim()) != null)
                    'spo2_percent': double.parse(spo2Ctrl.text.trim()),
                  if (double.tryParse(sbpCtrl.text.trim()) != null)
                    'sbp_mmhg': double.parse(sbpCtrl.text.trim()),
                  if (double.tryParse(dbpCtrl.text.trim()) != null)
                    'dbp_mmhg': double.parse(dbpCtrl.text.trim()),
                  'monitor_device_name': devCtrl.text.trim(),
                  'operator_notes': notesCtrl.text.trim(),
                };
                await provider.apiService.submitReferenceReadings(sessionId, payload);
                await provider.fetchHistory();
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Verified patient monitor reference saved.'),
                    ),
                  );
                }
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text('Error: $e')),
                  );
                }
              }
            },
            child: const Text('Save Verified Reference'),
          ),
        ],
      ),
    );
  }

  Future<void> _showSummaryDialog(
    BuildContext context,
    MeasurementProvider provider,
    String sessionId,
  ) async {
    try {
      final summary = await provider.apiService.getSessionSummary(sessionId);
      if (!context.mounted) return;
      final deltas = summary['comparison_deltas'] as Map<String, dynamic>? ?? {};
      final manualRef = summary['manual_reference'] as Map<String, dynamic>?;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: BiomedicalTheme.cardNavy,
          title: Text(
            'Session Summary (${summary['session_code'] ?? sessionId.substring(0, 8)})',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Subject: ${summary['subject_code'] ?? 'Unassigned'}\n'
                  'Condition: ${summary['experimental_condition'] ?? 'Normal Resting'}\n'
                  'Camera / Privacy Mode: ${summary['camera_type'] ?? 'front_camera'}\n'
                  'FPS: ${summary['fps'] ?? 30.0}  •  Dropped Frames: ${summary['dropped_frames'] ?? 0}\n'
                  'Cloud Sync Status: ${summary['drive_sync_status'] ?? 'PENDING'}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70, height: 1.4),
                ),
                const Divider(height: 20, color: Colors.white24),
                const Text(
                  'Channel B Reference & Deltas (rPPG - Ref):',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: BiomedicalTheme.accentTeal,
                  ),
                ),
                const SizedBox(height: 6),
                if (manualRef == null)
                  const Text(
                    'No manual patient monitor reference entered yet.',
                    style: TextStyle(fontSize: 12, color: BiomedicalTheme.textMuted),
                  )
                else
                  Text(
                    'Ref HR: ${manualRef['hr_bpm'] ?? '-'} BPM (Delta: ${deltas['hr_bpm_error'] ?? '-'}) \n'
                    'Ref RR: ${manualRef['rr_brpm'] ?? '-'} BrPM (Delta: ${deltas['rr_brpm_error'] ?? '-'}) \n'
                    'Ref SpO2: ${manualRef['spo2_percent'] ?? '-'} % (Delta: ${deltas['spo2_percent_error'] ?? '-'}) \n'
                    'Ref BP: ${manualRef['sbp_mmhg'] ?? '-'}/${manualRef['dbp_mmhg'] ?? '-'} mmHg',
                    style: const TextStyle(fontSize: 12, color: Colors.white, height: 1.4),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Summary error: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MeasurementProvider>();
    final history = provider.history;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Synchronized Research Sessions'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Synchronized Records',
            onPressed: () => provider.fetchHistory(),
          ),
        ],
      ),
      body: history.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  Icon(Icons.history, size: 48, color: BiomedicalTheme.slateGrey),
                  SizedBox(height: 12),
                  Text('No measurements recorded yet',
                      style: TextStyle(color: BiomedicalTheme.textMuted)),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: history.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = history[index];
                final shortId = item.id.length >= 8 ? item.id.substring(0, 8) : item.id;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: BiomedicalTheme.cardNavy,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white.withOpacity(0.06)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: BiomedicalTheme.accentTeal.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(Icons.monitor_heart,
                                color: BiomedicalTheme.accentTeal, size: 22),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Session: $shortId',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700, fontSize: 13),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  item.createdAt.length >= 16
                                      ? item.createdAt.substring(0, 16).replaceAll('T', ' ')
                                      : item.createdAt,
                                  style: const TextStyle(
                                      fontSize: 11, color: BiomedicalTheme.textMuted),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    if (item.hrBpm != null)
                                      Text('HR: ${item.hrBpm!.toStringAsFixed(1)} BPM',
                                          style: const TextStyle(
                                              fontSize: 11, color: Colors.white70)),
                                    if (item.rrBrpm != null)
                                      Text('RR: ${item.rrBrpm!.toStringAsFixed(1)} BrPM',
                                          style: const TextStyle(
                                              fontSize: 11, color: Colors.white70)),
                                    if (item.spo2Percent != null)
                                      Text(
                                          'SpO2 (Exp): ${item.spo2Percent!.toStringAsFixed(1)}%',
                                          style: const TextStyle(
                                              fontSize: 11, color: Colors.white70)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: BiomedicalTheme.accentGreen.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              item.sqiStatus,
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: BiomedicalTheme.accentGreen,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () =>
                                _showSummaryDialog(context, provider, item.id),
                            icon: const Icon(Icons.analytics_outlined, size: 14),
                            label: const Text('Summary', style: TextStyle(fontSize: 11)),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                _showReferenceDialog(context, provider, item.id),
                            icon: const Icon(Icons.edit_note, size: 14),
                            label: const Text('Channel B Ref',
                                style: TextStyle(fontSize: 11)),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              try {
                                await provider.apiService
                                    .syncSessionToCloud(item.id);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Cloud Drive/Sheets sync triggered.'),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Sync note: $e')),
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.cloud_sync_outlined, size: 14),
                            label: const Text('Cloud Sync',
                                style: TextStyle(fontSize: 11)),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: BiomedicalTheme.accentRose,
                            ),
                            onPressed: () async {
                              try {
                                await provider.apiService.deleteSession(item.id);
                                await provider.fetchHistory();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Session & media permanently purged per protocol.'),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Delete error: $e')),
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.delete_outline, size: 14),
                            label:
                                const Text('Delete', style: TextStyle(fontSize: 11)),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
