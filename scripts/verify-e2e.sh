#!/usr/bin/env bash
set -euo pipefail

# End-to-End Verification Script for Agentforce Explorer & Command Center
# Usage: bash scripts/verify-e2e.sh [target-org-alias]

TARGET_ORG="${1:-AgentForceNitin}"
export SF_DISABLE_LOG_FILE=true

echo "=== 1/6 Deploying core metadata to $TARGET_ORG ==="
sf project deploy start \
  --source-dir force-app/main/default/objects \
  --source-dir force-app/main/default/customMetadata \
  --source-dir force-app/main/default/flows \
  --source-dir force-app/main/default/genAiPromptTemplates \
  --source-dir force-app/main/default/classes \
  --source-dir force-app/main/default/lwc \
  --source-dir force-app/main/default/tabs \
  --source-dir force-app/main/default/applications \
  --source-dir force-app/main/default/permissionsets \
  --source-dir force-app/main/default/profiles \
  --target-org "$TARGET_ORG" \
  --wait 15

echo "=== 2/6 Validating native OpsCopilotAgent Agent Script ==="
sf agent validate authoring-bundle --api-name OpsCopilotAgent --target-org "$TARGET_ORG"

echo "=== 3/6 Ensuring Admin Permission Set is assigned ==="
sf org assign permset --name Agentforce_Explorer_Admin --target-org "$TARGET_ORG" || true

echo "=== 4/6 Seeding Meridian edge-case CRM records (idempotent) ==="
sf apex run --file scripts/apex/seedExplorerData.apex --target-org "$TARGET_ORG"

echo "=== 5/6 Running Apex Unit Tests with Code Coverage ==="
sf apex run test \
  --class-names OpsCopilotTest \
  --class-names CaseStatusLookupTest \
  --class-names ServicingAgentActionsTest \
  --code-coverage \
  --result-format human \
  --wait 10 \
  --target-org "$TARGET_ORG"

echo "=== 6/6 Running Live 26-Scenario Edge-Case Evaluation Matrix ==="
sf apex run --target-org "$TARGET_ORG" <<'APEX'
OpsCopilotEvalRunner.EvalSuiteSummary s = OpsCopilotEvalRunner.runAllEvaluations();
System.debug('E2E_EVAL_RESULT: ' + s.passed + '/' + s.total + ' (' + s.passRatePct + '%)');
if (s.failed > 0) {
    throw new CalloutException('Evaluation failures detected: ' + s.failed);
}
APEX

echo "=== ALL E2E CHECKS PASSED ON $TARGET_ORG ==="
