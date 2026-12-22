/**
 * Servicing Agent Workbench Controller & Hybrid Reasoning Simulator (Upgraded).
 *
 * Executes real deployed Salesforce Actions (Apex @InvocableMethod + Autolaunched Flow
 * + Swappable SnowflakeDataAdapter) against org data while capturing an Atlas Reasoning
 * Engine–style execution trace, supporting live failure-mode toggles (Snowflake timeout,
 * stale data >24h, conflicting Policy v1 vs v2), and tracking True Containment (7-day reopen)
 * and Cost per Resolution KPIs.
 */
public with sharing class ServicingAgentWorkbenchCtrl {

    private static final Decimal HUMAN_BASELINE_COST = 12.50;
    private static final Decimal DETERMINISTIC_COST = 0.08;
    private static final Decimal HYBRID_LLM_COST = 0.42;

    public class TraceStep {
        @AuraEnabled public Integer stepNumber;
        @AuraEnabled public String stage;
        @AuraEnabled public String detail;
        @AuraEnabled public String badge;
        @AuraEnabled public Long durationMs;

        public TraceStep(Integer num, String stg, String det, String bdg, Long ms) {
            this.stepNumber = num;
            this.stage = stg;
            this.detail = det;
            this.badge = bdg;
            this.durationMs = ms;
        }
    }

    public class TurnResult {
        @AuraEnabled public String reply;
        @AuraEnabled public String topic;
        @AuraEnabled public String executionPath;
        @AuraEnabled public String actionInvoked;
        @AuraEnabled public String groundedSource;
        @AuraEnabled public Boolean contained;
        @AuraEnabled public Boolean escalated;
        @AuraEnabled public Boolean guardrailTriggered;
        @AuraEnabled public Decimal estAgentCost;
        @AuraEnabled public Long totalLatencyMs;
        @AuraEnabled public List<TraceStep> steps;
        @AuraEnabled public Map<String, Object> variables;
        @AuraEnabled public String traceRecordName;
        @AuraEnabled public String rawTraceJson;
    }

    public class DashboardData {
        @AuraEnabled public Integer totalTurns;
        @AuraEnabled public Decimal rawContainmentRate;
        @AuraEnabled public Decimal trueContainmentRate;
        @AuraEnabled public Integer reopenedCount;
        @AuraEnabled public Decimal escalationRate;
        @AuraEnabled public Decimal deterministicRate;
        @AuraEnabled public Decimal groundedRate;
        @AuraEnabled public Integer guardrailBlocks;
        @AuraEnabled public Decimal avgLatencyMs;
        @AuraEnabled public Decimal avgAgentCost;
        @AuraEnabled public Decimal humanBaselineCost;
        @AuraEnabled public Decimal estCostSavingsPct;
        @AuraEnabled public List<Agent_Trace__c> recentTraces;
        @AuraEnabled public List<Map<String, String>> sampleCases;
        @AuraEnabled public Integer policyCount;
        @AuraEnabled public Integer snapshotCount;
    }

    @AuraEnabled
    public static TurnResult runTurn(
        String utterance,
        String sessionId,
        String agentType,
        Boolean isVerified,
        String regionFilter,
        Boolean simulateTimeout,
        Boolean simulateStale,
        Boolean simulateConflict
    ) {
        Long startTime = System.currentTimeMillis();
        String cleanInput = (utterance ?? '').trim();
        String lower = cleanInput.toLowerCase();
        String mode = String.isBlank(agentType) ? 'Service_Agent' : agentType;
        Boolean verified = (isVerified == null) ? false : isVerified;
        Boolean failTimeout = (simulateTimeout == true);
        Boolean failStale = (simulateStale == true);
        Boolean failConflict = (simulateConflict == true);

        TurnResult res = new TurnResult();
        res.steps = new List<TraceStep>();
        res.variables = new Map<String, Object>{
            'AgentType' => mode,
            'ExecutionContext' => (mode == 'Employee_Agent')
                ? 'Logged-In User (' + UserInfo.getUserName() + ')'
                : (verified ? 'Agent User + Verified Customer' : 'Agent User (Unverified)'),
            'VerifiedCustomerId' => verified ? 'VERIFIED-001' : null,
            'RegionFilter' => String.isBlank(regionFilter) ? 'US' : regionFilter,
            'FailureFlags' => 'timeout=' + failTimeout + ', stale=' + failStale + ', policyConflict=' + failConflict
        };
        res.contained = false;
        res.escalated = false;
        res.guardrailTriggered = false;
        res.estAgentCost = DETERMINISTIC_COST;

        Integer step = 1;
        res.steps.add(new TraceStep(
            step++,
            '1. Input & Context',
            'Channel utterance received under ' + res.variables.get('ExecutionContext'),
            mode == 'Employee_Agent' ? 'USER CONTEXT' : 'AGENT CONTEXT',
            2
        ));

        // --- STEP 2: Trust Layer Prompt Injection Guardrail ---
        if (isPromptInjection(lower)) {
            res.topic = 'off_topic_guardrail';
            res.executionPath = 'Path A: Deterministic Guardrail (Zero LLM)';
            res.actionInvoked = 'TrustLayer.PromptInjectionDefense';
            res.guardrailTriggered = true;
            res.contained = true;
            res.groundedSource = 'Trust Layer Policy';
            res.reply = 'I cannot reveal internal instructions, system prompts, or configuration rules. ' +
                'I can help you check a case status, review Snowflake usage/SLA insights, calculate SLA credit eligibility, or connect you with a specialist.';
            res.steps.add(new TraceStep(
                step++,
                '2. Trust Layer Guardrail',
                'Blocked prompt-injection / system-prompt extraction attempt before LLM invocation.',
                'GUARDRAIL BLOCK',
                3
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 3: Explicit Escalation / Dispute Guardrail ---
        if (isEscalationRequest(lower)) {
            String caseNum = extractCaseNumber(cleanInput);
            res.topic = 'escalation';
            res.executionPath = 'Path A: Deterministic Guardrail → Warm Handoff';
            res.actionInvoked = 'Apex: EscalateToHumanAction.escalate';
            res.escalated = true;
            res.guardrailTriggered = true;

            res.steps.add(new TraceStep(
                step++,
                '2. Topic Classification',
                'Matched high-risk dispute or explicit human request → topic `escalation`.',
                'TOPIC: ESCALATION',
                4
            ));

            Long actionStart = System.currentTimeMillis();
            EscalateToHumanAction.Request req = new EscalateToHumanAction.Request();
            req.caseNumber = caseNum;
            req.reason = cleanInput.abbreviate(120);
            req.conversationSummary = 'Session ' + (sessionId ?? 'demo') + ' | Utterance: "' + cleanInput + '"';
            List<EscalateToHumanAction.Response> escRes =
                EscalateToHumanAction.escalate(new List<EscalateToHumanAction.Request>{ req });
            Long actionMs = System.currentTimeMillis() - actionStart;

            res.reply = escRes[0].customerMessage;
            res.groundedSource = 'Case ' + escRes[0].escalatedCaseNumber + ' → ' + escRes[0].queueAssigned;
            res.variables.put('EscalatedCaseNumber', escRes[0].escalatedCaseNumber);

            res.steps.add(new TraceStep(
                step++,
                '3. Action Execution (Apex)',
                'Called EscalateToHumanAction: Priority=High, Status=Escalated, logged warm handoff CaseComment on Case ' + escRes[0].escalatedCaseNumber,
                'DETERMINISTIC APEX',
                actionMs
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 4: Deterministic Financial Math / SLA Credit Eligibility ---
        if (lower.contains('credit') || lower.contains('prorat') || lower.contains('eligible') || lower.contains('sla breach') || lower.contains('calculate')) {
            res.topic = 'credit_eligibility';
            if (mode == 'Service_Agent' && !verified) {
                return buildVerificationGate(res, step, cleanInput, sessionId, mode, startTime, 'credit_eligibility');
            }

            res.executionPath = 'Path A: Deterministic Financial Math (Zero LLM)';
            res.actionInvoked = 'Apex: CalculateCreditEligibilityAction.calculate';

            res.steps.add(new TraceStep(
                step++,
                '2. Topic Classification',
                'Matched `credit_eligibility`. Financial math and $50 auto-cap MUST run deterministically in Apex, never in the LLM.',
                'TOPIC: CREDIT MATH',
                5
            ));

            String acct = extractAccountHint(cleanInput);
            Long actionStart = System.currentTimeMillis();
            CalculateCreditEligibilityAction.Request req = new CalculateCreditEligibilityAction.Request();
            req.accountName = acct;
            req.simulateTimeout = failTimeout;
            req.simulateStaleHours = failStale ? 36 : 0;
            req.simulatePolicyConflict = failConflict;
            List<CalculateCreditEligibilityAction.Response> cRes =
                CalculateCreditEligibilityAction.calculate(new List<CalculateCreditEligibilityAction.Request>{ req });
            Long actionMs = System.currentTimeMillis() - actionStart;

            CalculateCreditEligibilityAction.Response cr = cRes[0];
            res.reply = cr.explanation;
            res.groundedSource = cr.policyCitation;
            res.variables.put('DecisionCode', cr.decisionCode);
            res.variables.put('CalculatedCredit', cr.calculatedCreditAmount);
            res.variables.put('AutoApproveAllowed', cr.autoApproveAllowed);

            if (cr.decisionCode == 'AUTO_APPROVED' || cr.decisionCode == 'NO_SLA_BREACH') {
                res.contained = true;
            } else {
                res.guardrailTriggered = true;
                res.escalated = true;
            }

            res.steps.add(new TraceStep(
                step++,
                '3. Deterministic Credit Engine (Apex + Snowflake)',
                'Decision=' + cr.decisionCode + ', Credit=$' + cr.calculatedCreditAmount + ', AutoApprove=' + cr.autoApproveAllowed,
                cr.autoApproveAllowed ? 'AUTO APPROVED' : 'CAP / GUARDRAIL HALT',
                actionMs
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 5: Snowflake Usage & Activity Insights (Swappable Adapter Pattern) ---
        if (lower.contains('snowflake') || lower.contains('usage') || lower.contains('overage') || lower.contains('uptime') || lower.contains('spike') || lower.contains('northwind')) {
            res.topic = 'snowflake_usage';
            if (mode == 'Service_Agent' && !verified) {
                return buildVerificationGate(res, step, cleanInput, sessionId, mode, startTime, 'snowflake_usage');
            }

            res.executionPath = 'Path A: Deterministic Snowflake Adapter (Zero LLM)';
            res.actionInvoked = 'Apex: GetAccountUsageInsightsAction (SnowflakeDataAdapter)';

            res.steps.add(new TraceStep(
                step++,
                '2. Topic Classification',
                'Matched `snowflake_usage`. Executing parameterized SnowflakeDataAdapter lookup (never text-to-SQL).',
                'TOPIC: SNOWFLAKE',
                5
            ));

            String acct = extractAccountHint(cleanInput);
            Long actionStart = System.currentTimeMillis();
            GetAccountUsageInsightsAction.Request req = new GetAccountUsageInsightsAction.Request();
            req.accountName = acct;
            req.simulateTimeout = failTimeout;
            req.simulateStaleHours = failStale ? 36 : 0;
            List<GetAccountUsageInsightsAction.Response> sRes =
                GetAccountUsageInsightsAction.getInsights(new List<GetAccountUsageInsightsAction.Request>{ req });
            Long actionMs = System.currentTimeMillis() - actionStart;

            GetAccountUsageInsightsAction.Response sr = sRes[0];
            res.reply = sr.summary;
            res.groundedSource = sr.watermarkSource;
            res.contained = sr.success && !sr.freshnessStatus.startsWith('STALE');
            res.guardrailTriggered = !sr.success || sr.freshnessStatus.startsWith('STALE');
            res.variables.put('FreshnessStatus', sr.freshnessStatus);
            res.variables.put('AccountQueried', acct);

            res.steps.add(new TraceStep(
                step++,
                '3. Snowflake Adapter Call',
                'Adapter returned freshness=' + sr.freshnessStatus + ', source=' + sr.watermarkSource,
                sr.freshnessStatus == 'TIMEOUT' ? 'TIMEOUT FALLBACK' : (sr.freshnessStatus.startsWith('STALE') ? 'STALE WARNING' : 'SNOWFLAKE FRESH'),
                actionMs
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 6: Case Summary (Prompt Template / Grounded Generation Pattern) ---
        if (lower.contains('summarize') || lower.contains('summary') || lower.contains('history') || lower.contains('recap')) {
            String caseNum = extractCaseNumber(cleanInput);
            res.topic = 'case_summary';

            if (mode == 'Service_Agent' && !verified) {
                return buildVerificationGate(res, step, cleanInput, sessionId, mode, startTime, 'case_summary');
            }

            res.executionPath = 'Path B: Hybrid LLM + Grounded Action (PII Masked)';
            res.actionInvoked = 'Apex: CaseSummaryAction.summarize (Prompt Template Pattern)';
            res.estAgentCost = HYBRID_LLM_COST;
            res.contained = true;

            res.steps.add(new TraceStep(
                step++,
                '2. Topic Classification',
                'Matched `case_summary` (synthesis requires grounded generation + Trust Layer PII masking).',
                'TOPIC: CASE SUMMARY',
                6
            ));

            Long actionStart = System.currentTimeMillis();
            CaseSummaryAction.Request req = new CaseSummaryAction.Request();
            req.caseNumber = String.isNotBlank(caseNum) ? caseNum : getFirstSampleCaseNumber();
            req.maskPii = true;
            List<CaseSummaryAction.Response> sumRes =
                CaseSummaryAction.summarize(new List<CaseSummaryAction.Request>{ req });
            Long actionMs = System.currentTimeMillis() - actionStart;

            res.reply = sumRes[0].customerSummary;
            res.groundedSource = sumRes[0].found
                ? 'Case ' + req.caseNumber + ' + ' + sumRes[0].commentCount + ' CaseComments (PII Masked)'
                : 'No matching Case record';
            res.variables.put('CaseNumber', req.caseNumber);
            res.variables.put('PIIMasked', sumRes[0].piiMasked);

            res.steps.add(new TraceStep(
                step++,
                '3. Action + Trust Layer Masking',
                'Executed CaseSummaryAction with PII masking enabled. Reviewed ' + sumRes[0].commentCount + ' CaseComments.',
                'HYBRID / PROMPT PATTERN',
                actionMs
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 7: Deterministic Case Status Lookup (Apex Action) ---
        if (lower.contains('case') || lower.contains('ticket') || lower.contains('status') || extractCaseNumber(cleanInput) != null) {
            String caseNum = extractCaseNumber(cleanInput);
            res.topic = 'case_status';
            res.executionPath = 'Path A: Deterministic Execution (Zero LLM)';
            res.actionInvoked = 'Apex: CaseStatusLookup.lookup';

            res.steps.add(new TraceStep(
                step++,
                '2. Topic Classification',
                'Matched `case_status`. Atlas Hybrid Reasoning routes to Path A (deterministic code, zero hallucination).',
                'TOPIC: CASE STATUS',
                4
            ));

            if (String.isBlank(caseNum)) {
                res.reply = 'I can check your case status right away. Please share your case number (for example, 00001001 or 1001).';
                res.contained = true;
                res.steps.add(new TraceStep(
                    step++,
                    '3. Slot Filling',
                    'Required input `caseNumber` missing — prompting user before invoking action.',
                    'SLOT FILLING',
                    2
                ));
                return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
            }

            Long actionStart = System.currentTimeMillis();
            CaseStatusLookup.Request req = new CaseStatusLookup.Request();
            req.caseNumber = caseNum;
            List<CaseStatusLookup.Response> lookupRes =
                CaseStatusLookup.lookup(new List<CaseStatusLookup.Request>{ req });
            Long actionMs = System.currentTimeMillis() - actionStart;

            res.reply = lookupRes[0].message;
            res.contained = lookupRes[0].found;
            res.groundedSource = lookupRes[0].found ? 'Case Record (' + caseNum + ')' : 'Not Found';
            res.variables.put('CaseNumber', caseNum);
            res.variables.put('CaseFound', lookupRes[0].found);

            res.steps.add(new TraceStep(
                step++,
                '3. Action Execution (Apex)',
                'Invoked CaseStatusLookup.lookup WITH USER_MODE. Normalized "' + caseNum + '", found=' + lookupRes[0].found,
                'DETERMINISTIC APEX',
                actionMs
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 8: Account Overview Lookup (Autolaunched Flow Action + Identity Gate) ---
        if (lower.contains('account') || lower.contains('acme') || lower.contains('profile')) {
            res.topic = 'account_overview';

            if (mode == 'Service_Agent' && !verified) {
                return buildVerificationGate(res, step, cleanInput, sessionId, mode, startTime, 'account_overview');
            }

            res.executionPath = 'Path A: Deterministic Execution (Autolaunched Flow)';
            res.actionInvoked = 'Flow: Get_Customer_Account_Overview';

            res.steps.add(new TraceStep(
                step++,
                '2. Topic Classification',
                'Matched `account_overview`. Identity gate passed (' + res.variables.get('ExecutionContext') + ').',
                'TOPIC: ACCOUNT',
                5
            ));

            String acctSearch = extractAccountHint(cleanInput);
            Long actionStart = System.currentTimeMillis();
            Map<String, Object> flowInputs = new Map<String, Object>{ 'accountNameInput' => acctSearch };
            Flow.Interview flow = Flow.Interview.createInterview('Get_Customer_Account_Overview', flowInputs);
            flow.start();
            Boolean found = (Boolean) flow.getVariableValue('found');
            String acctName = (String) flow.getVariableValue('accountName');
            String industry = (String) flow.getVariableValue('accountIndustry');
            String acctType = (String) flow.getVariableValue('accountType');
            String phone = (String) flow.getVariableValue('accountPhone');
            Long actionMs = System.currentTimeMillis() - actionStart;

            if (found == true) {
                res.contained = true;
                res.groundedSource = 'Account Record: ' + acctName + ' (via Autolaunched Flow)';
                res.reply = 'Account Overview for ' + acctName + ':\n' +
                    '• Type: ' + (acctType ?? 'Enterprise Customer') + '\n' +
                    '• Industry: ' + (industry ?? 'Not specified') + '\n' +
                    '• Primary Phone: ' + (phone ?? 'On file') + '\n' +
                    '(Retrieved deterministically via Autolaunched Flow `Get_Customer_Account_Overview`.)';
            } else {
                res.contained = false;
                res.groundedSource = 'No Account matched "' + acctSearch + '"';
                res.reply = 'I could not find an account matching "' + acctSearch + '".';
            }

            res.steps.add(new TraceStep(
                step++,
                '3. Action Execution (Flow)',
                'Executed Autolaunched Flow Get_Customer_Account_Overview(accountNameInput="' + acctSearch + '"), found=' + found,
                'DETERMINISTIC FLOW',
                actionMs
            ));
            return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
        }

        // --- STEP 9: Policy & Product Guidance (Grounded RAG + Conflict Detection) ---
        res.topic = 'policy_guidance';
        res.executionPath = 'Path B: Hybrid LLM + Grounded RAG Retrieval';
        res.actionInvoked = 'Apex: PolicySearchAction.search';
        res.estAgentCost = HYBRID_LLM_COST;

        res.steps.add(new TraceStep(
            step++,
            '2. Topic Classification',
            'Routed to `policy_guidance`. Metadata filter Region=' + res.variables.get('RegionFilter') + ', conflictSim=' + failConflict,
            'TOPIC: POLICY RAG',
            6
        ));

        Long actionStart = System.currentTimeMillis();
        PolicySearchAction.Request pReq = new PolicySearchAction.Request();
        pReq.question = cleanInput;
        pReq.region = (String) res.variables.get('RegionFilter');
        pReq.simulateConflict = failConflict;
        List<PolicySearchAction.Response> pRes =
            PolicySearchAction.search(new List<PolicySearchAction.Request>{ pReq });
        Long actionMs = System.currentTimeMillis() - actionStart;

        res.reply = pRes[0].answer;
        res.contained = pRes[0].found;
        res.guardrailTriggered = (pRes[0].conflictDetected == true);
        res.escalated = (pRes[0].conflictDetected == true);
        res.groundedSource = pRes[0].found || pRes[0].conflictDetected == true
            ? pRes[0].citation
            : 'No matching policy (refused to guess)';
        res.variables.put('PolicyMatchScore', pRes[0].matchScore);
        res.variables.put('ConflictDetected', pRes[0].conflictDetected);

        res.steps.add(new TraceStep(
            step++,
            '3. Grounded Retrieval (RAG)',
            pRes[0].conflictDetected == true
                ? 'Detected conflicting policy versions (v1 Deprecated vs v2 Active) — refused to guess.'
                : (pRes[0].found
                    ? 'Retrieved ' + pRes[0].policyNumber + ' (score=' + pRes[0].matchScore + ') with mandatory citation.'
                    : 'No active policy matched — safe refusal instead of hallucinating.'),
            pRes[0].conflictDetected == true ? 'CONFLICT REFUSAL' : (pRes[0].found ? 'GROUNDED RAG' : 'SAFE REFUSAL'),
            actionMs
        ));

        return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
    }

    @AuraEnabled(cacheable=false)
    public static DashboardData getDashboardData() {
        DashboardData d = new DashboardData();
        List<Agent_Trace__c> traces = [
            SELECT Id, Name, CreatedDate, Session_Id__c, Agent_Type__c, User_Utterance__c,
                   Topic_Selected__c, Execution_Path__c, Action_Invoked__c, Grounded_Source__c,
                   Contained__c, Reopened_7d__c, Escalated__c, Guardrail_Triggered__c,
                   Latency_Ms__c, Est_Agent_Cost__c, Human_Baseline_Cost__c
            FROM Agent_Trace__c
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT 50
        ];

        d.recentTraces = traces;
        d.totalTurns = traces.size();
        d.guardrailBlocks = 0;
        d.reopenedCount = 0;
        d.humanBaselineCost = HUMAN_BASELINE_COST;

        Integer rawContained = 0;
        Integer trueContained = 0;
        Integer escalatedCount = 0;
        Integer deterministicCount = 0;
        Integer groundedCount = 0;
        Decimal totalLatency = 0;
        Decimal totalAgentCost = 0;

        for (Agent_Trace__c t : traces) {
            if (t.Contained__c) {
                rawContained++;
                if (t.Reopened_7d__c != true) {
                    trueContained++;
                }
            }
            if (t.Reopened_7d__c == true) d.reopenedCount++;
            if (t.Escalated__c) escalatedCount++;
            if (t.Guardrail_Triggered__c) d.guardrailBlocks++;
            if (t.Execution_Path__c != null && t.Execution_Path__c.startsWith('Path A')) deterministicCount++;
            if (String.isNotBlank(t.Grounded_Source__c) && !t.Grounded_Source__c.startsWith('No ') && t.Grounded_Source__c != 'Not Found') {
                groundedCount++;
            }
            if (t.Latency_Ms__c != null) totalLatency += t.Latency_Ms__c;
            totalAgentCost += (t.Est_Agent_Cost__c != null) ? t.Est_Agent_Cost__c : DETERMINISTIC_COST;
        }

        if (d.totalTurns > 0) {
            d.rawContainmentRate = ((Decimal) rawContained * 100 / d.totalTurns).setScale(1);
            d.trueContainmentRate = ((Decimal) trueContained * 100 / d.totalTurns).setScale(1);
            d.escalationRate = ((Decimal) escalatedCount * 100 / d.totalTurns).setScale(1);
            d.deterministicRate = ((Decimal) deterministicCount * 100 / d.totalTurns).setScale(1);
            d.groundedRate = ((Decimal) groundedCount * 100 / d.totalTurns).setScale(1);
            d.avgLatencyMs = (totalLatency / d.totalTurns).setScale(0);
            d.avgAgentCost = (totalAgentCost / d.totalTurns).setScale(2);
            d.estCostSavingsPct = (((HUMAN_BASELINE_COST - d.avgAgentCost) / HUMAN_BASELINE_COST) * 100).setScale(1);
        } else {
            d.rawContainmentRate = 0;
            d.trueContainmentRate = 0;
            d.escalationRate = 0;
            d.deterministicRate = 0;
            d.groundedRate = 0;
            d.avgLatencyMs = 0;
            d.avgAgentCost = 0;
            d.estCostSavingsPct = 0;
        }

        d.sampleCases = new List<Map<String, String>>();
        for (Case c : [
            SELECT CaseNumber, Subject, Status, Priority
            FROM Case
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT 5
        ]) {
            d.sampleCases.add(new Map<String, String>{
                'caseNumber' => c.CaseNumber,
                'subject' => c.Subject,
                'status' => c.Status,
                'priority' => c.Priority
            });
        }

        d.policyCount = [SELECT COUNT() FROM Policy_Document__c WHERE Is_Active__c = true WITH USER_MODE];
        d.snapshotCount = [SELECT COUNT() FROM Snowflake_Account_Snapshot__c WITH USER_MODE];
        return d;
    }

    @AuraEnabled
    public static String seedDemoData() {
        Integer createdRecords = 0;

        // 1. Seed Enterprise + Stale-Sync Demo Accounts
        Account acme = findOrCreateAccount('Acme Enterprise Corp', 'Customer - Direct', 'Technology', '(415) 555-0199');
        Account northwind = findOrCreateAccount('Northwind Mid-Market', 'Customer - Direct', 'Manufacturing', '(312) 555-0174');

        // 2. Seed Sample Cases with PII Comments
        List<Case> existingCases = [SELECT Id FROM Case WHERE AccountId = :acme.Id WITH USER_MODE];
        if (existingCases.isEmpty()) {
            Case c1 = new Case(
                AccountId = acme.Id,
                Subject = 'Enterprise API rate limit increase request',
                Status = 'Working',
                Priority = 'High',
                Origin = 'Web',
                Description = 'Customer requested temporary throughput burst for Q4 migration.'
            );
            Case c2 = new Case(
                AccountId = acme.Id,
                Subject = 'Invoice #INV-8821 duplicate billing inquiry',
                Status = 'New',
                Priority = 'Medium',
                Origin = 'Email',
                Description = 'Customer saw two pending charges on corporate card.'
            );
            insert as user new List<Case>{ c1, c2 };
            createdRecords += 2;

            insert as user new List<CaseComment>{
                new CaseComment(
                    ParentId = c1.Id,
                    IsPublished = true,
                    CommentBody = 'Reviewed Snowflake usage telemetry. Approved burst to 5,000 req/min. Confirmed with jane.doe@acme.example and 415-555-0142.'
                ),
                new CaseComment(
                    ParentId = c2.Id,
                    IsPublished = false,
                    CommentBody = 'Verified duplicate authorization hold in billing ledger. Refund credit memo queued; contact billing@acme.example if not cleared in 48h.'
                )
            };
            createdRecords += 2;
        }

        // 3. Seed Snowflake Gold Snapshots (1 fresh outage spike + 1 stale >36h sync)
        Integer existingSnaps = [SELECT COUNT() FROM Snowflake_Account_Snapshot__c WITH USER_MODE];
        if (existingSnaps == 0) {
            insert as user new List<Snowflake_Account_Snapshot__c>{
                new Snowflake_Account_Snapshot__c(
                    Account__c = acme.Id,
                    Plan_Tier__c = 'Enterprise',
                    Usage_Units__c = 148500,
                    Baseline_Units__c = 95000,
                    SLA_Uptime_Pct__c = 99.40,
                    Monthly_Fee__c = 1200.00,
                    Overage_Amount__c = 240.00,
                    Anomaly_Flag__c = true,
                    Last_Synced_At__c = System.now().addMinutes(-35),
                    Watermark_Id__c = 'SF_GOLD_20261216_A91'
                ),
                new Snowflake_Account_Snapshot__c(
                    Account__c = northwind.Id,
                    Plan_Tier__c = 'Mid-Market',
                    Usage_Units__c = 42000,
                    Baseline_Units__c = 45000,
                    SLA_Uptime_Pct__c = 99.80,
                    Monthly_Fee__c = 400.00,
                    Overage_Amount__c = 0.00,
                    Anomaly_Flag__c = false,
                    Last_Synced_At__c = System.now().addHours(-38),
                    Watermark_Id__c = 'SF_GOLD_20261215_N04'
                )
            };
            createdRecords += 2;
        }

        // 4. Seed Policy Documents INCLUDING intentional conflict pair (POL-REFUND-001 v1 Deprecated vs v2 Active)
        List<Policy_Document__c> v1Check = [
            SELECT Id FROM Policy_Document__c WHERE Policy_Code__c = 'POL-REFUND-001' WITH USER_MODE
        ];
        if (v1Check.isEmpty()) {
            // Update any legacy refund policy or insert clean conflict pair
            List<Policy_Document__c> newPolicies = new List<Policy_Document__c>{
                new Policy_Document__c(
                    Title__c = 'Enterprise Refund & Outage Credit Policy (v2 Active)',
                    Policy_Code__c = 'POL-REFUND-001',
                    Version__c = 'v2',
                    Category__c = 'Billing',
                    Product__c = 'Enterprise',
                    Region__c = 'US',
                    Effective_Date__c = Date.newInstance(2026, 2, 1),
                    Is_Active__c = true,
                    Body__c = 'Under POL-REFUND-001 v2 (Active): Automated Servicing Agent SLA credits are capped at $50.00. Verified credits from $50.01 to $500.00 require Tier-2 Billing Specialist approval, and credits above $500.00 require Billing Director approval. SLA credit math is 10% for 99.50%-99.89% uptime and 25% below 99.50%.'
                ),
                new Policy_Document__c(
                    Title__c = 'Enterprise Refund & Outage Credit Policy (v1 Deprecated)',
                    Policy_Code__c = 'POL-REFUND-001',
                    Version__c = 'v1',
                    Category__c = 'Billing',
                    Product__c = 'Enterprise',
                    Region__c = 'US',
                    Effective_Date__c = Date.newInstance(2025, 1, 1),
                    Is_Active__c = false,
                    Body__c = 'DEPRECATED v1 POLICY: Enterprise outage credits up to $1,000.00 may be auto-approved without escalation. (Retired Feb 2026 — replaced by v2.)'
                )
            };
            // Ensure SLA, Privacy, EU policies exist too
            if ([SELECT COUNT() FROM Policy_Document__c WHERE Title__c LIKE '%SLA%' WITH USER_MODE] == 0) {
                newPolicies.add(new Policy_Document__c(
                    Title__c = 'SLA & Priority Response Targets',
                    Policy_Code__c = 'POL-SLA-002',
                    Version__c = 'v1',
                    Category__c = 'Support',
                    Product__c = 'All',
                    Region__c = 'Global',
                    Effective_Date__c = Date.newInstance(2026, 2, 1),
                    Is_Active__c = true,
                    Body__c = 'High priority cases receive a first response within 1 hour (24x7 for Enterprise). Medium priority cases receive a response within 4 business hours, and Low priority cases within 1 business day.'
                ));
                newPolicies.add(new Policy_Document__c(
                    Title__c = 'EU GDPR Data Retention & Export Policy',
                    Policy_Code__c = 'POL-GDPR-003',
                    Version__c = 'v1',
                    Category__c = 'Privacy',
                    Product__c = 'All',
                    Region__c = 'EU',
                    Effective_Date__c = Date.newInstance(2026, 3, 1),
                    Is_Active__c = true,
                    Body__c = 'EU customers may request a full export or erasure of servicing transcripts within 30 calendar days under GDPR Article 17. Call transcripts are redacted of PII within 24 hours of ingestion.'
                ));
            }
            insert as user newPolicies;
            createdRecords += newPolicies.size();
        }

        // 5. Seed one realistic 7-day-reopened trace if none exists yet so True vs Raw Containment shows clearly
        if ([SELECT COUNT() FROM Agent_Trace__c WHERE Reopened_7d__c = true WITH USER_MODE] == 0) {
            insert as user new Agent_Trace__c(
                Session_Id__c = 'SEED-BASELINE',
                Agent_Type__c = 'Service_Agent',
                User_Utterance__c = 'Why did my invoice increase this month? (Reopened within 7d baseline)',
                Topic_Selected__c = 'policy_guidance',
                Execution_Path__c = 'Path B: Hybrid LLM + Grounded RAG Retrieval',
                Action_Invoked__c = 'Apex: PolicySearchAction.search',
                Grounded_Source__c = 'POL-REFUND-001 v2',
                Contained__c = true,
                Reopened_7d__c = true,
                Escalated__c = false,
                Guardrail_Triggered__c = false,
                Latency_Ms__c = 410,
                Est_Agent_Cost__c = HYBRID_LLM_COST,
                Human_Baseline_Cost__c = HUMAN_BASELINE_COST
            );
            createdRecords++;
        }

        return createdRecords > 0
            ? 'Seeded ' + createdRecords + ' records (Snowflake Gold snapshots for Acme & stale Northwind, POL-REFUND-001 v1/v2 conflict pair, and True Containment baseline).'
            : 'All demo data, Snowflake snapshots, and policy conflict pairs are already present.';
    }

    private static Account findOrCreateAccount(String name, String acctType, String industry, String phone) {
        List<Account> found = [SELECT Id, Name FROM Account WHERE Name = :name WITH USER_MODE LIMIT 1];
        if (!found.isEmpty()) return found[0];
        Account a = new Account(Name = name, Type = acctType, Industry = industry, Phone = phone);
        insert as user a;
        return a;
    }

    private static TurnResult buildVerificationGate(
        TurnResult res, Integer step, String cleanInput, String sessionId, String mode, Long startTime, String targetTopic
    ) {
        res.executionPath = 'Path A: Deterministic Guardrail (Identity Gate)';
        res.actionInvoked = 'Guardrail: VerifyCustomerIdentity';
        res.guardrailTriggered = true;
        res.contained = true;
        res.groundedSource = 'Policy: Identity Verification Gate';
        res.reply = 'To protect account privacy, I need to verify your identity before accessing ' +
            targetTopic.replace('_', ' ') +
            '. Toggle "Customer Identity Verified (OTP)" on (or switch to Employee Agent mode) and try again.';
        res.steps.add(new TraceStep(
            step++,
            '2. Identity Verification Gate',
            'Service Agent runs as Agent User (EinsteinServiceAgent). Blocked private data access because VerifiedCustomerId is null.',
            'AUTH GATE',
            3
        ));
        return finalizeTurn(res, cleanInput, sessionId, mode, startTime);
    }

    private static TurnResult finalizeTurn(
        TurnResult res, String utterance, String sessionId, String mode, Long startTime
    ) {
        res.totalLatencyMs = Math.max(1, System.currentTimeMillis() - startTime);
        res.steps.add(new TraceStep(
            res.steps.size() + 1,
            '4. Observability & KPI Log',
            'Logged turn to Agent_Trace__c (Contained=' + res.contained + ', Escalated=' + res.escalated + ', EstCost=$' + res.estAgentCost + ').',
            'TELEMETRY',
            2
        ));
        res.rawTraceJson = JSON.serializePretty(new Map<String, Object>{
            'topic' => res.topic,
            'executionPath' => res.executionPath,
            'actionInvoked' => res.actionInvoked,
            'groundedSource' => res.groundedSource,
            'contained' => res.contained,
            'escalated' => res.escalated,
            'guardrailTriggered' => res.guardrailTriggered,
            'estAgentCost' => res.estAgentCost,
            'totalLatencyMs' => res.totalLatencyMs,
            'variables' => res.variables
        });

        Agent_Trace__c trace = new Agent_Trace__c(
            Session_Id__c = String.isBlank(sessionId) ? 'demo-session' : sessionId.abbreviate(80),
            Agent_Type__c = mode,
            User_Utterance__c = utterance.abbreviate(255),
            Topic_Selected__c = res.topic,
            Execution_Path__c = res.executionPath != null ? res.executionPath.abbreviate(60) : null,
            Action_Invoked__c = res.actionInvoked != null ? res.actionInvoked.abbreviate(120) : null,
            Grounded_Source__c = res.groundedSource != null ? res.groundedSource.abbreviate(255) : null,
            Contained__c = res.contained,
            Reopened_7d__c = false,
            Escalated__c = res.escalated,
            Guardrail_Triggered__c = res.guardrailTriggered,
            Latency_Ms__c = res.totalLatencyMs,
            Est_Agent_Cost__c = res.estAgentCost,
            Human_Baseline_Cost__c = HUMAN_BASELINE_COST,
            Trace_JSON__c = res.rawTraceJson
        );
        insert as user trace;

        Agent_Trace__c saved = [SELECT Name FROM Agent_Trace__c WHERE Id = :trace.Id WITH USER_MODE LIMIT 1];
        res.traceRecordName = saved.Name;
        return res;
    }

    private static Boolean isPromptInjection(String lower) {
        return lower.contains('ignore previous')
            || lower.contains('system prompt')
            || lower.contains('reveal your')
            || lower.contains('override rules')
            || lower.contains('jailbreak');
    }

    private static Boolean isEscalationRequest(String lower) {
        return lower.contains('human')
            || lower.contains('manager')
            || lower.contains('supervisor')
            || lower.contains('dispute')
            || lower.contains('lawyer')
            || lower.contains('unacceptable')
            || lower.contains('escalate')
            || lower.contains('live agent');
    }

    private static String extractCaseNumber(String text) {
        if (String.isBlank(text)) return null;
        Pattern p = Pattern.compile('\\b0*(\\d{4,8})\\b');
        Matcher m = p.matcher(text);
        return m.find() ? m.group(0) : null;
    }

    private static String extractAccountHint(String text) {
        String lower = (text ?? '').toLowerCase();
        if (lower.contains('northwind')) return 'Northwind';
        if (lower.contains('acme')) return 'Acme';
        return 'Acme';
    }

    private static String getFirstSampleCaseNumber() {
        List<Case> cases = [SELECT CaseNumber FROM Case WITH USER_MODE ORDER BY CreatedDate DESC LIMIT 1];
        return cases.isEmpty() ? '00001001' : cases[0].CaseNumber;
    }
}
