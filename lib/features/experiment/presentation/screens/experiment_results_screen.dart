import 'package:flutter/material.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/services/flagsmith_service.dart';
import '../../../../core/services/user_session.dart';

/// Experiment Lab (Tab 3):
/// Separates developer/judge controls from the customer Pay screen:
/// 1. Plain-English Concept Guide
/// 2. Flagsmith Variant Switcher (1-click Control / Resilient / Random)
/// 3. Network Fault Injection Selector
/// 4. Live Sandbox & Flagsmith Experiment Metrics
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
  ResilienceExperimentEvaluation _experiment =
      ResilienceExperimentEvaluation.control();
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
          .evaluateResilienceExperiment(widget.userSession.currentUser);
      Map<String, dynamic>? summary;
      try {
        summary = await widget.apiClient.getAnalyticsSummary();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _experiment = eval;
          _summary = summary;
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
              'Switched to Flagsmith identity "${found.identifier}" (${targetVariant.toUpperCase()})',
            ),
          ),
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not find a $targetVariant identity online; check network.',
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
            icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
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
                  // 1. Plain-English Concept Guide
                  _buildConceptGuideCard(context),
                  const SizedBox(height: 16),

                  // 2. Judge Quick-Start 3-Step Checklist
                  _buildJudgeChecklistCard(context),
                  const SizedBox(height: 16),

                  // 3. Control vs. Resilient Visual Comparison Bars
                  _buildComparisonBarsCard(context),
                  const SizedBox(height: 16),

                  // 4. Flagsmith Variant Switcher
                  _buildVariantSwitcherCard(context, isResilient),
                  const SizedBox(height: 16),

                  // 5. Network Fault Injection Selector
                  _buildFaultSelectorCard(context),
                  const SizedBox(height: 16),

                  // 4. Live Metrics
                  const Text(
                    'Live Sandbox Metrics',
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
                          'Recoveries',
                          '${_summary?['total_reconciliations'] ?? 0}',
                          Icons.sync_rounded,
                          const Color(0xFF10B981),
                          subtitle: 'payment_recovery_completed',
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

  Widget _buildConceptGuideCard(BuildContext context) {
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
                'What This Experiment Proves',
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
            '2. Control (Conventional): Shows a generic error with "Retry Payment". Clicking retry risks double-charging.\n'
            '3. Resilient (Treatment): Saves the transaction locally, blocks blind retries, and reconciles with the bank safely.',
            style: TextStyle(
                color: Color(0xFFCBD5E1), fontSize: 12, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _buildVariantSwitcherCard(BuildContext context, bool isResilient) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.science_rounded,
                  size: 18,
                  color: isResilient
                      ? const Color(0xFF16A34A)
                      : const Color(0xFFEA580C),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Flagsmith Variant Assignment',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isResilient
                        ? const Color(0xFF16A34A)
                        : const Color(0xFFEA580C),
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
              'Active Identity: ${widget.userSession.currentUser.identifier}',
              style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
            ),
            const SizedBox(height: 12),
            if (_isSwitchingVariant)
              const Center(
                  child: Padding(
                padding: EdgeInsets.all(8.0),
                child: CircularProgressIndicator(strokeWidth: 2),
              ))
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _switchToVariant('control'),
                      child: const Text('Control User',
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
                      child: const Text('Resilient User',
                          style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'New Random Participant',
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

  Widget _buildFaultSelectorCard(BuildContext context) {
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
                onTap: () => setState(() => widget.apiClient.setFaultScenario(id)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Row(
                    children: [
                      Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        size: 20,
                        color: selected ? const Color(0xFFE11D48) : Colors.grey,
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
                            Text(
                              opt['desc']!,
                              style: const TextStyle(fontSize: 11),
                            ),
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

  Widget _buildJudgeChecklistCard(BuildContext context) {
    final s = widget.userSession;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.checklist_rounded, size: 18, color: Color(0xFF2563EB)),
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
              subtitle: 'Switch to Control User below, pick Response Loss, pay & see unsafe retry.',
            ),
            const SizedBox(height: 8),
            _checkRow(
              done: s.testedResilient,
              title: '2. Test Resilient + Response Loss',
              subtitle: 'Switch to Resilient User, pay & watch safe auto-reconciliation.',
            ),
            const SizedBox(height: 8),
            _checkRow(
              done: s.viewedResults,
              title: '3. Compare Experiment Outcome',
              subtitle: 'Review Control vs. Resilient lift & Flagsmith telemetry below.',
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
          done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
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

  Widget _buildComparisonBarsCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.bar_chart_rounded, size: 18, color: Color(0xFF10B981)),
                SizedBox(width: 8),
                Text(
                  'Control vs. Resilient (150-User Benchmark)',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _comparisonBar(
              label: 'Successful Recovery Rate (Higher is Better)',
              controlPct: 0.156,
              resilientPct: 0.466,
              controlText: '15.6%',
              resilientText: '46.6% (+198.7% lift)',
              resilientColor: const Color(0xFF16A34A),
            ),
            const SizedBox(height: 14),
            _comparisonBar(
              label: 'Unsafe Double-Charge Retries (Lower is Better)',
              controlPct: 0.091,
              resilientPct: 0.0,
              controlText: '9.1%',
              resilientText: '0.0% (Eliminated)',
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
        Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(
              width: 64,
              child: Text('Control', style: TextStyle(fontSize: 11)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: controlPct,
                  minHeight: 8,
                  backgroundColor: Colors.grey.withValues(alpha: 0.2),
                  color: const Color(0xFFEA580C),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(controlText, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(
              width: 64,
              child: Text('Resilient', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: resilientPct,
                  minHeight: 8,
                  backgroundColor: Colors.grey.withValues(alpha: 0.2),
                  color: resilientColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              resilientText,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: resilientColor),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetricTile(String title, String value, IconData icon, Color color,
      {String? subtitle}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 10),
            Text(value,
                style: TextStyle(
                    fontSize: 22, fontWeight: FontWeight.bold, color: color)),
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
