/**
 * Agentforce Action: Get Account Usage & SLA Insights from Snowflake.
 *
 * Combines Salesforce Account data with the swappable SnowflakeDataAdapter.
 * Explicitly surfaces data freshness (stale >24h) and warehouse timeouts so the
 * agent discloses limitations instead of guessing or fabricating billing metrics.
 */
public with sharing class GetAccountUsageInsightsAction {

    public class Request {
        @InvocableVariable(label='Account Name' description='Enterprise customer account name, e.g. Acme Enterprise Corp' required=true)
        public String accountName;

        @InvocableVariable(label='Simulate Timeout' description='Demo flag: simulate a 5s Snowflake warehouse timeout')
        public Boolean simulateTimeout;

        @InvocableVariable(label='Simulate Stale Hours' description='Demo flag: force sync watermark age in hours (e.g. 36)')
        public Integer simulateStaleHours;
    }

    public class Response {
        @InvocableVariable(label='Success')
        public Boolean success;

        @InvocableVariable(label='Data Freshness Status')
        public String freshnessStatus;

        @InvocableVariable(label='Usage Summary for Customer')
        public String summary;

        @InvocableVariable(label='SLA Uptime Pct')
        public Decimal slaUptimePct;

        @InvocableVariable(label='Monthly Fee')
        public Decimal monthlyFee;

        @InvocableVariable(label='Overage Amount')
        public Decimal overageAmount;

        @InvocableVariable(label='Watermark Source')
        public String watermarkSource;
    }

    @InvocableMethod(
        label='Get Snowflake Account Usage Insights'
        description='Fetches curated Snowflake billing usage, SLA uptime, and anomaly status via SnowflakeDataAdapter. Flags stale data or timeouts.'
        category='Servicing'
    )
    public static List<Response> getInsights(List<Request> requests) {
        SnowflakeDataAdapter adapter = SnowflakeAdapterFactory.getAdapter();
        List<Response> results = new List<Response>();

        for (Request r : requests) {
            results.add(handleOne(r, adapter));
        }
        return results;
    }

    private static Response handleOne(Request r, SnowflakeDataAdapter adapter) {
        Response res = new Response();
        SnowflakeDataAdapter.FailureFlags flags = new SnowflakeDataAdapter.FailureFlags();
        flags.simulateTimeout = (r.simulateTimeout == true);
        flags.simulateStaleHours = (r.simulateStaleHours != null) ? r.simulateStaleHours : 0;

        SnowflakeDataAdapter.SnowflakeSnapshotDTO snap = adapter.getAccountSnapshot(r.accountName, flags);

        if (snap.timedOut) {
            res.success = false;
            res.freshnessStatus = 'TIMEOUT';
            res.watermarkSource = snap.providerName + ' — Timeout';
            res.summary =
                'I cannot retrieve live Snowflake usage metrics right now because the data warehouse timed out. ' +
                'Rather than estimate your usage or overage, I can check your CRM case status or connect you with a billing specialist.';
            return res;
        }

        if (!snap.found) {
            res.success = false;
            res.freshnessStatus = 'NOT_FOUND';
            res.watermarkSource = snap.providerName;
            res.summary = 'I could not locate a Snowflake usage snapshot for "' + r.accountName + '".';
            return res;
        }

        res.success = true;
        res.slaUptimePct = snap.slaUptimePct;
        res.monthlyFee = snap.monthlyFee;
        res.overageAmount = snap.overageAmount;
        res.freshnessStatus = snap.isStale ? 'STALE (' + snap.dataAgeHours + 'h old)' : 'FRESH (' + snap.dataAgeHours + 'h old)';
        res.watermarkSource = 'Snowflake Gold [' + snap.watermarkId + '] · ' + res.freshnessStatus;

        String anomalyNote = snap.anomalyFlag
            ? 'Usage spike detected (' + snap.usageUnits + ' vs. ' + snap.baselineUnits + ' baseline units).'
            : 'Usage is within normal baseline (' + snap.usageUnits + ' / ' + snap.baselineUnits + ' units).';

        String staleWarning = snap.isStale
            ? '\n⚠ Freshness Disclosure: This Snowflake snapshot is ' + snap.dataAgeHours +
              ' hours old (exceeds 24h SLA). Automated billing credits are paused until sync refreshes.'
            : '';

        res.summary =
            'Snowflake Usage & SLA Insights for ' + snap.accountName + ' (' + snap.planTier + '):\n' +
            '• Usage: ' + anomalyNote + '\n' +
            '• SLA Uptime: ' + snap.slaUptimePct + '% (Target: 99.90%)\n' +
            '• Monthly Fee: $' + snap.monthlyFee + ' | Current Overage: $' + snap.overageAmount + '\n' +
            '• Watermark: ' + snap.watermarkId + ' (' + res.freshnessStatus + ')' + staleWarning;

        return res;
    }
}
