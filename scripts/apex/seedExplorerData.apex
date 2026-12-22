// Idempotent seed script for Agentforce Explorer & Command Center (Meridian Cloud Operations)
// Run via: sf apex run --file scripts/apex/seedExplorerData.apex --target-org AgentForceNitin
String result = OpsCopilotOrchestrator.seedExplorerData();
System.debug('=== EXPLORER SEED COMPLETE ===');
System.debug(result);
