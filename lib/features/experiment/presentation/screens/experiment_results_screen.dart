import 'package:flutter/material.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/services/flagsmith_service.dart';
import '../../../../core/services/user_session.dart';

/// Experiment Lab (Tab 3):
/// Clearly separates:
/// 1. Plain-English Concept Guide & Judge Quick-Start Checklist
/// 2. Flagsmith Variant Switcher (read-only preview + demo identities) & Fault Simulator
/// 3. Live Flagsmith Cloud Experiment Results (when backend proxy configured)
/// 4. Latest Verified Synthetic Simulation Report (from exported JSON, never hardcoded)
/// 5. Live Local Sandbox Counters (human vs. synthetic vs. demo)
class ExperimentResultsScreen extends StatefulWidget {
  final ApiClient apiClient;
  final FlagsmithService flagsmithService;
  final UserSession userSession;

  const ExperimentResultsScreen({
    super.key,
    required this.apiClient,
    required this.flagsmithService,
    required this.userSession,
  });

  @override
  State<ExperimentResultsScreen> createState() =>
      _ExperimentResultsScreenState();
}

class _ExperimentResultsScreenState extends State<ExperimentResultsScreen> {
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _experimentData;
  ResilienceExperimentEvaluation _experiment =
      ResilienceExperimentEvaluation.unassigned();
  bool _isLoading = true;
  bool _isSwitchingVariant = false;

  static const List<Map<String, String>> _faultOptions = [
    {
      'id': 'normal',
      'title': 'Normal Network',
      'desc': 'Immediate 201 SUCCESS with no fault.',
    },
    {
      'id': 'response_loss',
      'title': 'Response Loss (Split-Brain 504)',
      'desc': 'Bank charges the card, but the HTTP reply drops (504 Timeout).',
    },
    {
      'id': 'request_loss',
      'title': 'Request Loss (503)',
      'desc': 'Request drops before reaching the bank. Safe to retry.',
    },
    {
      'id': 'delayed',
      'title': 'High Latency (1.5s Delay)',
      'desc': 'Slow network before confirmation arrives.',
    },
    {
      'id': 'provider_pending',
      'title': 'Async Bank PENDING',
      'desc': 'Bank accepts payment and settles asynchronously.',
    },
    {
      'id': 'provider_failed',
      'title': 'Confirmed Bank Declined',
      'desc': 'Explicit terminal decline from bank (402).',
    },
  ];

  @override
  void initState() {
    super.initState();
    widget.userSession.addListener(_onSessionChanged);
    _fetchAll();
  }

  @override
  void dispose() {
    widget.userSession.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    _fetchAll();
  }

  Future<void> _fetchAll() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final eval = await widget.flagsmithService
          .previewAssignedVariant(widget.userSession.currentUser);
      Map<String, dynamic>? summary;
      Map<String, dynamic>? expData;
      try {
        summary = await widget.apiClient.getAnalyticsSummary();
      } catch (_) {}
      try {
        expData = await widget.apiClient.getExperimentResults();
      } catch (_) {}

      if (mounted) {
        setState(() {
          _experiment = eval;
          _summary = summary;
          _experimentData = expData;
          _isLoading = false;
        });
        widget.userSession.markResultsViewed();
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _switchToVariant(String targetVariant) async {
    setState(() => _isSwitchingVariant = true);
    final found =
        await widget.flagsmithService.findRealIdentityForVariant(targetVariant);
    if (!mounted) return;
    if (found != null) {
      await widget.userSession.setUserId(found.identifier);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Switched to demo identity "${found.identifier}" (${targetVariant.toUpperCase()}) — demo mode: telemetry excluded from experiment',
            ),
          ),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not resolve a $targetVariant identity (Flagsmith configured: ${widget.flagsmithService.isConfigured}).',
          ),
        ),
      );
    }
    if (mounted) setState(() => _isSwitchingVariant = false);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isResilient = _experiment.isResilient;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Experiment Lab',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        actions: [
          IconButton(
            tooltip: isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
            icon: Icon(
                isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: () => widget.userSession.toggleThemeMode(context),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _fetchAll,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildConceptGuideCard(),
                  const SizedBox(height: 16),
                  _buildJudgeChecklistCard(),
                  const SizedBox(height: 16),
                  _buildFlagsmithResultsCard(),
                  const SizedBox(height: 16),
                  _buildSimulationReportCard(),
                  const SizedBox(height: 16),
                  _buildVariantSwitcherCard(isResilient),
                  const SizedBox(height: 16),
                  _buildFaultSelectorCard(),
                  const SizedBox(height: 16),
                  const Text(
                    'Live Local Sandbox Counters',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildMetricTile(
                          'Total Payments',
                          '${_summary?['total_transactions'] ?? 0}',
                          Icons.receipt_long_outlined,
                          Colors.blue,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildMetricTile(
                          'Settled Success',
                          '${_summary?['successful_transactions'] ?? 0}',
                          Icons.check_circle_outline,
                          Colors.green,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _buildMetricTile(
                          'Reconciliations',
                          '${_summary?['total_reconciliations'] ?? 0}',
                          Icons.sync_rounded,
                          const Color(0xFF10B981),
                          subtitle: 'backend payment_reconciled',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _buildMetricTile(
                          'Unsafe Retries',
                          '${_summary?['unsafe_retries_blocked'] ?? 0}',
                          Icons.gpp_bad_outlined,
                          const Color(0xFFDC2626),
                          subtitle: 'unsafe_retry_attempted',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Widget _buildConceptGuideCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lightbulb_rounded, color: Colors.amber, size: 20),
              SizedBox(width: 8),
              Text(
                'What This Experiment Tests',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 14),
              ),
            ],
          ),
          SizedBox(height: 10),
          Text(
            '1. Timeout ≠ Failure: When a payment times out, the bank may have already charged the card.\n'
            '2. Control (Conventional): Shows a generic error with "Retry Payment". Blind retries are blocked by backend safety.\n'
            '3. Resilient (Treatment): Saves the transaction locally and guides reconciliation with the bank.',
            style:
                TextStyle(color: Color(0xFFCBD5E1), fontSize: 12, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _buildJudgeChecklistCard() {
    final s = widget.userSession;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.checklist_rounded,
                    size: 18, color: Color(0xFF2563EB)),
                SizedBox(width: 8),
                Text(
                  'Judge Quick-Start Demo (3 Steps)',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _checkRow(
              done: s.testedControl,
              title: '1. Test Control + Response Loss',
              subtitle:
                  'Switch to Control User below, pick Response Loss, pay & see unsafe retry.',
            ),
            const SizedBox(height: 8),
            _checkRow(
              done: s.testedResilient,
              title: '2. Test Resilient + Response Loss',
              subtitle:
                  'Switch to Resilient User, pay & watch safe reconciliation.',
            ),
            const SizedBox(height: 8),
            _checkRow(
              done: s.viewedResults,
              title: '3. Compare Experiment Results',
              subtitle:
                  'Inspect Flagsmith Cloud results & simulation benchmark below.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkRow({
    required bool done,
    required String title,
    required String subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          done
              ? Icons.check_circle_rounded
              : Icons.radio_button_unchecked_rounded,
          size: 18,
          color: done ? const Color(0xFF16A34A) : Colors.grey,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
              Text(subtitle, style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
      ],
    );
  }

  /// Section A: Real Flagsmith Cloud Experiment Results (via protected backend proxy)
  Widget _buildFlagsmithResultsCard() {
    final fs = _experimentData?['flagsmith_results'] as Map<String, dynamic>?;
    final status = fs?['status'] as String? ?? 'unavailable';

    if (status != 'available') {
      final reason = fs?['reason'] as String? ??
          'Backend Flagsmith API proxy not configured or unreachable.';
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.cloud_off_rounded,
                      size: 18, color: Colors.blueGrey),
                  SizedBox(width: 8),
                  Text(
                    'Flagsmith Cloud Experiment Results',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Status: UNAVAILABLE — $reason',
                style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
              ),
            ],
          ),
        ),
      );
    }

    final payload = fs?['payload'] as Map<String, dynamic>? ?? {};
    final metrics = (payload['metrics'] as List? ?? []).cast<Map<String, dynamic>>();
    final asOf = fs?['as_of'] as String? ?? 'unknown';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.cloud_done_rounded,
                    size: 18, color: Color(0xFF16A34A)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Flagsmith Cloud Experiment Results',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  'ID #${fs?['experiment_id'] ?? ''}',
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('As of: $asOf',
                style: const TextStyle(fontSize: 10, color: Colors.grey)),
            const Divider(height: 18),
            if (metrics.isEmpty)
              const Text('No metric payloads returned yet.',
                  style: TextStyle(fontSize: 12))
            else
              ...metrics.map((m) => _buildFlagsmithMetricSummary(m)),
          ],
        ),
      ),
    );
  }

  Widget _buildFlagsmithMetricSummary(Map<String, dynamic> metric) {
    final metricId = metric['metric_id'];
    final variants = (metric['variants'] as Map<String, dynamic>?) ?? {};
    final ctrl = (variants['control'] as Map<String, dynamic>?) ?? {};
    final res = (variants['resilient'] as Map<String, dynamic>?) ?? {};
    final inference =
        (metric['inference']?['resilient'] as Map<String, dynamic>?) ?? {};

    final ctrlN = (ctrl['n'] as num?)?.toInt() ?? 0;
    final ctrlSum = (ctrl['sum'] as num?)?.toDouble() ?? 0.0;
    final resN = (res['n'] as num?)?.toInt() ?? 0;
    final resSum = (res['sum'] as num?)?.toDouble() ?? 0.0;

    final ctrlRate = ctrlN > 0 ? ctrlSum / ctrlN : 0.0;
    final resRate = resN > 0 ? resSum / resN : 0.0;
    final absLift = resRate - ctrlRate;
    final relLift = inference['lift'] as num?;
    final chanceToWin = inference['chance_to_win'] as num?;
    final ciLow = inference['ci_low'] as num?;
    final ciHigh = inference['ci_high'] as num?;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Metric #$metricId',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          Text(
            'Control: ${ctrlSum.toInt()}/$ctrlN (${(ctrlRate * 100).toStringAsFixed(1)}%)  |  '
            'Resilient: ${resSum.toInt()}/$resN (${(resRate * 100).toStringAsFixed(1)}%)',
            style: const TextStyle(fontSize: 11),
          ),
          Text(
            'Absolute Lift: ${(absLift * 100).toStringAsFixed(1)} pp'
            '${relLift != null ? '  |  Relative Lift: ${(relLift * 100).toStringAsFixed(1)}%' : ''}',
            style: const TextStyle(fontSize: 11),
          ),
          if (chanceToWin != null)
            Text(
              'Win Probability: ${(chanceToWin * 100).toStringAsFixed(1)}%'
              '${ciLow != null && ciHigh != null ? '  (95% CI: [${(ciLow * 100).toStringAsFixed(1)}%, ${(ciHigh * 100).toStringAsFixed(1)}%])' : ''}',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF16A34A)),
            ),
        ],
      ),
    );
  }

  /// Section B: Latest Exported Synthetic Simulation Benchmark (never hardcoded)
  Widget _buildSimulationReportCard() {
    final report = _experimentData?['simulation_report'] as Map<String, dynamic>?;
    if (report == null) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.bar_chart_rounded,
                      size: 18, color: Color(0xFF10B981)),
                  SizedBox(width: 8),
                  Text(
                    'Synthetic Simulation Benchmark',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              SizedBox(height: 8),
              Text(
                'No exported simulation report found on backend. Run `python backend/simulate_traffic.py` to generate a verified benchmark.',
                style: TextStyle(fontSize: 12, color: Colors.blueGrey),
              ),
            ],
          ),
        ),
      );
    }

    final runId = report['run_id'] ?? 'unknown';
    final seed = report['seed'] ?? 'unknown';
    final total = report['total_participants'] ?? 0;
    final ctrlStats = (report['control'] as Map<String, dynamic>?) ?? {};
    final resStats = (report['resilient'] as Map<String, dynamic>?) ?? {};

    final ctrlRec = (ctrlStats['recovery_rate'] as num?)?.toDouble() ?? 0.0;
    final resRec = (resStats['recovery_rate'] as num?)?.toDouble() ?? 0.0;
    final ctrlUnsafe = (ctrlStats['unsafe_retry_rate'] as num?)?.toDouble() ?? 0.0;
    final resUnsafe = (resStats['unsafe_retry_rate'] as num?)?.toDouble() ?? 0.0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.bar_chart_rounded,
                    size: 18, color: Color(0xFF10B981)),
                SizedBox(width: 8),
                Text(
                  'Synthetic Simulation Report',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Run: $runId | Seed: $seed | N=$total (Synthetic)',
              style: const TextStyle(fontSize: 10, color: Colors.grey),
            ),
            const SizedBox(height: 14),
            _comparisonBar(
              label: 'Recovery Rate among Exposed (Higher is Better)',
              controlPct: ctrlRec,
              resilientPct: resRec,
              controlText:
                  '${(ctrlRec * 100).toStringAsFixed(1)}% (${ctrlStats['conversions'] ?? 0}/${ctrlStats['exposed'] ?? 0})',
              resilientText:
                  '${(resRec * 100).toStringAsFixed(1)}% (${resStats['conversions'] ?? 0}/${resStats['exposed'] ?? 0})',
              resilientColor: const Color(0xFF16A34A),
            ),
            const SizedBox(height: 14),
            _comparisonBar(
              label: 'Unsafe Retry Rate among Exposed (Lower is Better)',
              controlPct: ctrlUnsafe,
              resilientPct: resUnsafe,
              controlText: '${(ctrlUnsafe * 100).toStringAsFixed(1)}%',
              resilientText: '${(resUnsafe * 100).toStringAsFixed(1)}%',
              resilientColor: const Color(0xFF2563EB),
            ),
          ],
        ),
      ),
    );
  }

  Widget _comparisonBar({
    required String label,
    required double controlPct,
    required double resilientPct,
    required String controlText,
    required String resilientText,
    required Color resilientColor,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(
              width: 60,
              child: Text('Control', style: TextStyle(fontSize: 11)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: controlPct.clamp(0.0, 1.0),
                  minHeight: 8,
                  backgroundColor: Colors.grey.withValues(alpha: 0.2),
                  color: const Color(0xFFEA580C),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(controlText,
                style:
                    const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(
              width: 60,
              child: Text('Resilient',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: resilientPct.clamp(0.0, 1.0),
                  minHeight: 8,
                  backgroundColor: Colors.grey.withValues(alpha: 0.2),
                  color: resilientColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              resilientText,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: resilientColor),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVariantSwitcherCard(bool isResilient) {
    final isFailed = _experiment.evaluationFailed;
    final badgeColor = isFailed
        ? Colors.grey
        : isResilient
            ? const Color(0xFF16A34A)
            : const Color(0xFFEA580C);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science_rounded, size: 18, color: badgeColor),
                const SizedBox(width: 8),
                const Text(
                  'Flagsmith Variant Preview',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _experiment.variant.toUpperCase(),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Active Identity: ${widget.userSession.currentUser.identifier} (${widget.userSession.trafficSource})',
              style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
            ),
            if (isFailed && _experiment.errorMessage != null) ...[
              const SizedBox(height: 4),
              Text(
                _experiment.errorMessage!,
                style: const TextStyle(fontSize: 11, color: Colors.red),
              ),
            ],
            const SizedBox(height: 12),
            if (_isSwitchingVariant)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(8.0),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _switchToVariant('control'),
                      child: const Text('Demo Control',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _switchToVariant('resilient'),
                      child: const Text('Demo Resilient',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'New Human Participant',
                    icon: const Icon(Icons.shuffle_rounded, size: 18),
                    onPressed: () => widget.userSession.switchToRandomUser(),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFaultSelectorCard() {
    final active = widget.apiClient.activeScenario;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.bolt_rounded, size: 18, color: Color(0xFFE11D48)),
                SizedBox(width: 6),
                Text(
                  'Network Fault Simulator',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Choose the network condition for your next payment on the Pay tab:',
              style: TextStyle(fontSize: 11),
            ),
            const SizedBox(height: 10),
            ..._faultOptions.map((opt) {
              final id = opt['id']!;
              final selected = active == id;
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () =>
                    setState(() => widget.apiClient.setFaultScenario(id)),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Row(
                    children: [
                      Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        size: 20,
                        color:
                            selected ? const Color(0xFFE11D48) : Colors.grey,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              opt['title']!,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.w500,
                              ),
                            ),
                            Text(opt['desc']!,
                                style: const TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricTile(
    String title,
    String value,
    IconData icon,
    Color color, {
    String? subtitle,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 10),
            Text(
              value,
              style: TextStyle(
                  fontSize: 22, fontWeight: FontWeight.bold, color: color),
            ),
            const SizedBox(height: 4),
            Text(title,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle,
                  style: const TextStyle(
                      fontSize: 9, fontFamily: 'monospace', color: Colors.grey)),
            ],
          ],
        ),
      ),
    );
  }
}
