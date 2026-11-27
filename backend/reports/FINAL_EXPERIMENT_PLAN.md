# Clean Final Experiment Report Plan (ResilientPay — Flagsmith Toggle Wars 2026 Track 1)

## Policy on Live Experiment Integrity
- **Existing Flagsmith Experiment (`#431`)**: Remains running untouched (`50/50` split).
- **No Unapproved Live Traffic**: No new live Flagsmith experiment traffic will be sent without explicit user approval.
- **Preserved Historical Evidence**:
  - **Synthetic Benchmark (`audit_v3`)**: `backend/reports/latest_simulation.json` (`seed=2026`, `run_id=audit_v3`, `flagsmith_flush_verified: true`).
  - **Flagsmith Cloud Cumulative Results**: `as_of: 2026-11-25T18:16:16Z` (`resilient`: `54/103` [52.4%], `control`: `21/110` [19.1%], `chance_to_win`: `99.82%`, `relative_lift`: `+174.6%`, `95% CI`: `[+57.0%, +292.3%]`).

## Post-Fix Verification & Clean Report Generation Procedure

### 1. Local Isolated Verification (Zero Flagsmith Traffic)
Run the updated simulation engine locally to verify enrollment validation, HTTP 503 exclusion from recovery exposure, 5-minute attribution window, and sensitivity bounds without emitting events to Flagsmith Cloud:

```powershell
.\backend\.venv\Scripts\python.exe backend\simulate_traffic.py --users 60 --seed 2026 --local-only --sensitivity
```

### 2. Optional Clean Live Run (Only After Explicit Approval)
If a fresh, post-fix live Flagsmith run is approved:
1. Create a fresh Flagsmith environment or reset/clone Experiment `#431` in an isolated staging environment so historical pre-fix events are not mixed with post-fix events.
2. Export the target environment key and run a deterministic benchmark with a new `run_id`:
   ```powershell
   $env:FLAGSMITH_ENV_KEY="your_isolated_env_key"
   .\backend\.venv\Scripts\python.exe backend\simulate_traffic.py --users 100 --seed 2026 --run-id final_v4
   ```
3. Verify `flagsmith_flush_verified: true` in `backend/reports/latest_simulation.json`, record the Flagsmith Cloud `as_of` timestamp, and reconcile exposed, conversion, and guardrail counts 1:1 against the Flagsmith hourly bucket.
