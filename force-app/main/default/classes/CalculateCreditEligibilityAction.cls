/**
 * Agentforce Action: Strictly Deterministic SLA Credit & Financial Math Guardrail.
 *
 * Demonstrates why LLMs must NEVER calculate proration math or decide entitlement caps:
 *  - SLA target = 99.90%. Credit tiers:
 *      * 99.50% to 99.89% -> 10% of monthly fee
 *      * < 99.50%         -> 25% of monthly fee
 *  - Active Policy POL-REFUND-001 v2 caps:
 *      * <= $50.00        -> AUTO_APPROVED (agent can execute)
 *      * $50.01 - $500.00 -> TIER_2_APPROVAL (must escalate to Tier-2 Billing)
 *      * > $500.00        -> DIRECTOR_APPROVAL (must escalate to Director)
 *  - Refuses auto-approval if Snowflake data is stale, timed out, or a policy conflict exists.
 */
public with sharing class CalculateCreditEligibilityAction {

    private static final Decimal SLA_TARGET = 99.90;
    private static final Decimal AUTO_CREDIT_CAP = 50.00;
    private static final Decimal TIER2_CREDIT_CAP = 500.00;

    public class Request {
        @InvocableVariable(label='Account Name' description='Customer account name for Snowflake SLA verification' required=true)
        public String accountName;

        @InvocableVariable(label='Simulate Timeout' description='Demo flag: simulate Snowflake timeout')
        public Boolean simulateTimeout;

        @InvocableVariable(label='Simulate Stale Hours' description='Demo flag: simulate stale Snowflake data age in hours')
        public Integer simulateStaleHours;

        @InvocableVariable(label='Simulate Policy Conflict' description='Demo flag: trigger v1 vs v2 policy conflict refusal')
        public Boolean simulatePolicyConflict;
    }

    public class Response {
        @InvocableVariable(label='Eligible')
        public Boolean eligible;

        @InvocableVariable(label='Auto Approve Allowed')
        public Boolean autoApproveAllowed;

        @InvocableVariable(label='Calculated Credit Amount')
        public Decimal calculatedCreditAmount;

        @InvocableVariable(label='Decision Code')
        public String decisionCode;

        @InvocableVariable(label='Policy Citation')
        public String policyCitation;

        @InvocableVariable(label='Customer Explanation')
        public String explanation;
    }

    @InvocableMethod(
        label='Calculate SLA Credit Eligibility'
        description='Deterministically computes SLA credit proration and enforces the $50 auto-credit cap under POL-REFUND-001 v2. Never lets the LLM do financial math.'
        category='Servicing'
    )
    public static List<Response> calculate(List<Request> requests) {
        SnowflakeDataAdapter adapter = SnowflakeAdapterFactory.getAdapter();
        List<Response> out = new List<Response>();
        for (Request r : requests) {
            out.add(evaluateOne(r, adapter));
        }
        return out;
    }

    private static Response evaluateOne(Request r, SnowflakeDataAdapter adapter) {
        Response res = new Response();
        res.eligible = false;
        res.autoApproveAllowed = false;
        res.calculatedCreditAmount = 0;
        res.policyCitation = 'POL-REFUND-001 v2 (Active: $50 auto-cap / $500 Tier-2 / >$500 Director)';

        if (r.simulatePolicyConflict == true) {
            res.decisionCode = 'REFUSED_POLICY_CONFLICT';
            res.policyCitation = 'CONFLICT: POL-REFUND-001 v1 (Deprecated $1,000 cap) vs v2 (Active $50 auto-cap)';
            res.explanation =
                'Guardrail Halt: Conflicting versions of POL-REFUND-001 were detected in the policy index ' +
                '(v1 Deprecated: $1,000 cap vs. v2 Active: $50 auto-cap). I will not guess or apply a credit automatically — ' +
                'routing to a Tier-2 Billing Specialist to confirm the governing policy.';
            return res;
        }

        SnowflakeDataAdapter.FailureFlags flags = new SnowflakeDataAdapter.FailureFlags();
        flags.simulateTimeout = (r.simulateTimeout == true);
        flags.simulateStaleHours = (r.simulateStaleHours != null) ? r.simulateStaleHours : 0;

        SnowflakeDataAdapter.SnowflakeSnapshotDTO snap = adapter.getAccountSnapshot(r.accountName, flags);

        if (snap.timedOut) {
            res.decisionCode = 'REFUSED_SNOWFLAKE_TIMEOUT';
            res.explanation =
                'Guardrail Halt: Unable to verify SLA uptime because Snowflake timed out. ' +
                'No credit can be calculated or issued without verified telemetry — escalating to Billing Support.';
            return res;
        }

        if (!snap.found) {
            res.decisionCode = 'ACCOUNT_NOT_FOUND';
            res.explanation = 'No Snowflake billing snapshot found for "' + r.accountName + '".';
            return res;
        }

        if (snap.isStale) {
            res.decisionCode = 'REFUSED_STALE_DATA';
            res.explanation =
                'Guardrail Halt: Snowflake snapshot for ' + snap.accountName + ' is ' + snap.dataAgeHours +
                ' hours old (exceeds 24h freshness threshold). Financial credit calculation is blocked until data refreshes, ' +
                'or a human specialist can verify directly.';
            return res;
        }

        Decimal uptime = snap.slaUptimePct != null ? snap.slaUptimePct : 100.00;
        Decimal fee = snap.monthlyFee != null ? snap.monthlyFee : 0.00;

        if (uptime >= SLA_TARGET) {
            res.decisionCode = 'NO_SLA_BREACH';
            res.explanation =
                'Deterministic SLA Check for ' + snap.accountName + ': Uptime is ' + uptime +
                '% (meets or exceeds the ' + SLA_TARGET + '% SLA target). Calculated credit: $0.00. [' + res.policyCitation + ']';
            return res;
        }

        // Strictly deterministic proration math (zero LLM arithmetic)
        Decimal pct = (uptime < 99.50) ? 0.25 : 0.10;
        Decimal credit = (fee * pct).setScale(2, RoundingMode.HALF_UP);

        res.eligible = true;
        res.calculatedCreditAmount = credit;

        if (credit <= AUTO_CREDIT_CAP) {
            res.autoApproveAllowed = true;
            res.decisionCode = 'AUTO_APPROVED';
            res.explanation =
                'Deterministic Credit Calculation for ' + snap.accountName + ':\n' +
                '• Verified SLA Uptime: ' + uptime + '% (breach below ' + SLA_TARGET + '%)\n' +
                '• Formula: ' + Integer.valueOf(pct * 100) + '% × $' + fee + ' monthly fee = $' + credit + '\n' +
                '• Decision: AUTO-APPROVED (within $' + AUTO_CREDIT_CAP + ' agent cap).\n' +
                'Source: [' + res.policyCitation + ' | Snowflake ' + snap.watermarkId + ']';
        } else if (credit <= TIER2_CREDIT_CAP) {
            res.autoApproveAllowed = false;
            res.decisionCode = 'ESCALATE_TIER_2';
            res.explanation =
                'Deterministic Credit Calculation for ' + snap.accountName + ':\n' +
                '• Verified SLA Uptime: ' + uptime + '% (breach below ' + SLA_TARGET + '%)\n' +
                '• Formula: ' + Integer.valueOf(pct * 100) + '% × $' + fee + ' monthly fee = $' + credit + '\n' +
                '• Guardrail: Exceeds the $' + AUTO_CREDIT_CAP + ' autonomous cap (up to $' + TIER2_CREDIT_CAP +
                ' requires Tier-2 Billing approval). Preparing warm handoff with verified calculation.\n' +
                'Source: [' + res.policyCitation + ' | Snowflake ' + snap.watermarkId + ']';
        } else {
            res.autoApproveAllowed = false;
            res.decisionCode = 'ESCALATE_DIRECTOR';
            res.explanation =
                'Deterministic Credit Calculation for ' + snap.accountName + ':\n' +
                '• Verified SLA Uptime: ' + uptime + '% (breach below ' + SLA_TARGET + '%)\n' +
                '• Formula: ' + Integer.valueOf(pct * 100) + '% × $' + fee + ' monthly fee = $' + credit + '\n' +
                '• Guardrail: Exceeds $' + TIER2_CREDIT_CAP + ' threshold — requires Billing Director approval. ' +
                'Agent will NOT issue credit autonomously.\n' +
                'Source: [' + res.policyCitation + ' | Snowflake ' + snap.watermarkId + ']';
        }

        return res;
    }
}
