// Run via: sf apex run --target-org AgentForceProd --file scripts/apex/seedServicingDemo.apex
String result = ServicingAgentWorkbenchCtrl.seedDemoData();
System.debug(result);
