@IsTest
private class OpsCopilotTest {
    @TestSetup
    static void setupData() {
        OpsCopilotOrchestrator.seedExplorerData();
    }

    @IsTest
    static void testConfigServiceAndPiiRedaction() {
        OpsCopilotConfigService.Settings cfg = OpsCopilotConfigService.getSettings();
        System.assertNotEquals(null, cfg);
        System.assert(cfg.autoRefundThreshold > 0, 'Threshold must be positive');

        String raw = 'Email alice.smith@meridian.io, phone 415-555-0199, SSN 123-45-6789, card 4111-1111-1111-1111';
        String clean = OpsCopilotConfigService.redactPii(raw);
        System.assert(!clean.contains('alice.smith@meridian.io'));
        System.assert(!clean.contains('415-555-0199'));
        System.assert(!clean.contains('123-45-6789'));
        System.assert(clean.contains('[EMAIL_REDACTED]'));
        System.assertEquals('', OpsCopilotConfigService.redactPii(null));
        System.assertEquals('', OpsCopilotConfigService.redactPii('   '));

        // Test testOverride branch + Unicode/very long string logging
        OpsCopilotConfigService.Settings custom = new OpsCopilotConfigService.Settings();
        custom.enablePiiRedaction = false;
        OpsCopilotConfigService.testOverride = custom;
        String longMsg = '🚀'.repeat(500) + ' test@example.com';
        Agent_Interaction_Log__c logged = OpsCopilotConfigService.persistLog(
            'S-LONG', 'Order & Refund Operations', 'Apex', 'TestAction', 'Success',
            15, null, longMsg, longMsg, null, 'Unit'
        );
        System.assertNotEquals(null, logged.Id);
        OpsCopilotConfigService.testOverride = null;
    }

    @IsTest
    static void testOrderRefundBoundariesAndConfirmationGate() {
        // 1. Null / empty list guards
        System.assertEquals(0, OpsOrderRefundAction.execute(null).size());
        System.assertEquals(0, OpsOrderRefundAction.execute(new List<OpsOrderRefundAction.Request>()).size());

        // 2. Normalization helper edge cases
        System.assertEquals('', OpsOrderRefundAction.normalizeOrderNumber(null));
        System.assertEquals('PO-MER-1001', OpsOrderRefundAction.normalizeOrderNumber('PO-MER-1001'));
        System.assertEquals('00000101', OpsOrderRefundAction.normalizeOrderNumber('101'));
        System.assertEquals('ABC', OpsOrderRefundAction.normalizeOrderNumber('ABC'));

        // 3. Missing / whitespace order number + non-existent order + valid read lookup
        OpsOrderRefundAction.Request blankReq = new OpsOrderRefundAction.Request();
        blankReq.orderNumber = '   ';
        OpsOrderRefundAction.Request nfReq = new OpsOrderRefundAction.Request();
        nfReq.orderNumber = 'PO-MER-99999';
        OpsOrderRefundAction.Request readReq = new OpsOrderRefundAction.Request();
        readReq.orderNumber = 'PO-MER-1001';

        List<OpsOrderRefundAction.Response> r1 = OpsOrderRefundAction.execute(
            new List<OpsOrderRefundAction.Request>{ blankReq, nfReq, readReq }
        );
        System.assertEquals('MISSING_ORDER_NUMBER', r1[0].decisionCode);
        System.assertEquals('ORDER_NOT_FOUND', r1[1].decisionCode);
        System.assertEquals('ORDER_STATUS_FOUND', r1[2].decisionCode);
        System.assertEquals(true, r1[2].success);

        // 4. Boundary values: $0 and negative amounts
        OpsOrderRefundAction.Request zeroReq = new OpsOrderRefundAction.Request();
        zeroReq.orderNumber = 'PO-MER-1001';
        zeroReq.refundAmount = 0;
        zeroReq.userConfirmed = true;
        OpsOrderRefundAction.Request negReq = new OpsOrderRefundAction.Request();
        negReq.orderNumber = 'PO-MER-1001';
        negReq.refundAmount = -12.50;
        negReq.userConfirmed = true;
        List<OpsOrderRefundAction.Response> rBound = OpsOrderRefundAction.execute(
            new List<OpsOrderRefundAction.Request>{ zeroReq, negReq }
        );
        System.assertEquals('INVALID_AMOUNT', rBound[0].decisionCode);
        System.assertEquals('INVALID_AMOUNT', rBound[1].decisionCode);

        // 5. Confirmation gate pause before write (both <= cap and > cap)
        OpsOrderRefundAction.Request gateUnder = new OpsOrderRefundAction.Request();
        gateUnder.orderNumber = 'PO-MER-1001';
        gateUnder.refundAmount = 50.00;
        gateUnder.userConfirmed = false;
        OpsOrderRefundAction.Request gateOver = new OpsOrderRefundAction.Request();
        gateOver.orderNumber = 'PO-MER-1003';
        gateOver.refundAmount = 50.01;
        gateOver.userConfirmed = false;
        List<OpsOrderRefundAction.Response> rGate = OpsOrderRefundAction.execute(
            new List<OpsOrderRefundAction.Request>{ gateUnder, gateOver }
        );
        System.assertEquals('PENDING_CONFIRMATION', rGate[0].decisionCode);
        System.assertEquals(true, rGate[0].requiresConfirmation);
        System.assertEquals('PENDING_CONFIRMATION', rGate[1].decisionCode);
        System.assertEquals(true, rGate[1].requiresConfirmation);

        // 6. Confirmed exact $50.00 -> REFUND_AUTO_APPROVED; Confirmed $50.01 -> ROUTED_FOR_APPROVAL
        gateUnder.userConfirmed = true;
        gateUnder.reason = 'Exact $50 threshold boundary 🚀';
        gateOver.userConfirmed = true;
        gateOver.reason = 'One cent over CMDT threshold';
        List<OpsOrderRefundAction.Response> rExec = OpsOrderRefundAction.execute(
            new List<OpsOrderRefundAction.Request>{ gateUnder, gateOver }
        );
        System.assertEquals('REFUND_AUTO_APPROVED', rExec[0].decisionCode);
        System.assertEquals(true, rExec[0].success);
        System.assertEquals('ROUTED_FOR_APPROVAL', rExec[1].decisionCode);
        System.assertNotEquals(null, rExec[1].approvalCaseNumber);
    }

    @IsTest
    static void testBulk205OrderRefundAndAccountBriefing() {
        List<OpsOrderRefundAction.Request> bulkOrders = new List<OpsOrderRefundAction.Request>();
        List<OpsAccountBriefingAction.Request> bulkBriefs = new List<OpsAccountBriefingAction.Request>();
        for (Integer i = 0; i < 205; i++) {
            OpsOrderRefundAction.Request o = new OpsOrderRefundAction.Request();
            o.orderNumber = Math.mod(i, 2) == 0 ? 'PO-MER-1001' : 'PO-MISSING-' + i;
            bulkOrders.add(o);

            OpsAccountBriefingAction.Request b = new OpsAccountBriefingAction.Request();
            if (Math.mod(i, 4) == 0) b.queryName = 'Meridian VIP Cloud Corp';
            else if (Math.mod(i, 4) == 1) b.queryName = 'Jordan Lee';
            else if (Math.mod(i, 4) == 2) b.queryName = 'Priya Nair'; // single contact -> resolves account!
            else b.queryName = 'Nonexistent Corp ' + i;
            bulkBriefs.add(b);
        }

        Test.startTest();
        List<OpsOrderRefundAction.Response> oRes = OpsOrderRefundAction.execute(bulkOrders);
        List<OpsAccountBriefingAction.Response> bRes = OpsAccountBriefingAction.generate(bulkBriefs);
        Test.stopTest();

        System.assertEquals(205, oRes.size());
        System.assertEquals('ORDER_STATUS_FOUND', oRes[0].decisionCode);
        System.assertEquals('ORDER_NOT_FOUND', oRes[1].decisionCode);

        System.assertEquals(205, bRes.size());
        System.assertEquals('BRIEFING_GENERATED', bRes[0].decisionCode);
        System.assertEquals('AMBIGUOUS_DUPLICATE_CONTACT', bRes[1].decisionCode);
        System.assertEquals('BRIEFING_GENERATED', bRes[2].decisionCode);
        System.assertEquals('MISSING_EMAIL_DATA_HYGIENE_FLAG', bRes[2].guardrailTriggered);
        System.assertEquals('ACCOUNT_NOT_FOUND', bRes[3].decisionCode);

        // Blank & null guards
        OpsAccountBriefingAction.Request blankB = new OpsAccountBriefingAction.Request();
        blankB.queryName = '  ';
        System.assertEquals('MISSING_QUERY', OpsAccountBriefingAction.generate(new List<OpsAccountBriefingAction.Request>{ blankB })[0].decisionCode);
        System.assertEquals(0, OpsAccountBriefingAction.generate(null).size());
    }

    @IsTest
    static void testBootstrapFlowTriageEscalationAndAll26Evals() {
        Case openCase = [SELECT CaseNumber FROM Case WHERE Status != 'Closed' ORDER BY CreatedDate DESC LIMIT 1];

        Test.startTest();
        OpsCopilotOrchestrator.ExplorerBootstrap boot = OpsCopilotOrchestrator.getExplorerBootstrap();
        System.assertNotEquals(null, boot);
        System.assert(boot.orgCapabilities.size() >= 4);
        System.assert(boot.sampleOrders.size() >= 3);

        // Test Flow Triage write on Open VIP case + non-existent case + Human Escalation
        OpsCopilotOrchestrator.ExecutionTrace triageOk = OpsCopilotOrchestrator.executeTurn(
            'Triage and update case ' + openCase.CaseNumber + ' as urgent VIP', 'S-TRIAGE', false, null
        );
        System.assertEquals('Flow', triageOk.actionType);
        System.assertEquals('Success', triageOk.status);

        OpsCopilotOrchestrator.ExecutionTrace triageNf = OpsCopilotOrchestrator.executeTurn(
            'Triage and update case 99997777', 'S-TRIAGE-NF', false, null
        );
        System.assertEquals('Blocked', triageNf.status);

        OpsCopilotOrchestrator.ExecutionTrace esc = OpsCopilotOrchestrator.executeTurn(
            'I need to speak to a human agent supervisor about case ' + openCase.CaseNumber, 'S-ESC', false, null
        );
        System.assertEquals('Escalated', esc.status);
        System.assertEquals('HUMAN_ESCALATION_HANDOFF', esc.guardrailTriggered);

        // Execute the complete 26-scenario evaluation matrix
        OpsCopilotEvalRunner.EvalSuiteSummary summary = OpsCopilotEvalRunner.runAllEvaluations();
        Test.stopTest();

        System.assertEquals(26, summary.total, 'Must execute all 26 edge-case scenarios');
        for (OpsCopilotEvalRunner.EvalResult er : summary.results) {
            System.assert(er.passed, 'Eval failed [' + er.id + ' ' + er.scenarioName + ']: topic=' + er.actualTopic + ' status=' + er.actualStatus + ' guardrail=' + er.guardrail);
        }
        System.assertEquals(0, summary.failed);
        System.assertEquals(100.0, summary.passRatePct);
    }

    @IsTest
    static void testRestrictedUserGracefulErrorEnvelopes() {
        Profile p = [SELECT Id FROM Profile WHERE Name IN ('Minimum Access - Salesforce', 'Standard User') ORDER BY Name ASC LIMIT 1];
        String uniq = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(
            FirstName = 'Restricted',
            LastName = 'CopilotTest',
            Email = 'restricted.' + uniq + '@meridian.example',
            Username = 'restricted.' + uniq + '@meridian.example.test',
            Alias = 'rcop',
            TimeZoneSidKey = 'America/New_York',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            ProfileId = p.Id
        );
        insert u;

        System.runAs(u) {
            OpsOrderRefundAction.Request oReq = new OpsOrderRefundAction.Request();
            oReq.orderNumber = 'PO-MER-1001';
            List<OpsOrderRefundAction.Response> oRes = OpsOrderRefundAction.execute(new List<OpsOrderRefundAction.Request>{ oReq });
            System.assertEquals(1, oRes.size());
            System.assertNotEquals(null, oRes[0].decisionCode);

            OpsAccountBriefingAction.Request bReq = new OpsAccountBriefingAction.Request();
            bReq.queryName = 'Meridian VIP Cloud Corp';
            List<OpsAccountBriefingAction.Response> bRes = OpsAccountBriefingAction.generate(new List<OpsAccountBriefingAction.Request>{ bReq });
            System.assertEquals(1, bRes.size());
            System.assertNotEquals(null, bRes[0].decisionCode);
        }
    }
}
