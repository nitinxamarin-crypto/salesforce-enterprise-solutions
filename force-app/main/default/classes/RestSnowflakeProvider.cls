/**
 * Production-Shaped Snowflake SQL REST API Provider (Template).
 *
 * Uses a Named Credential (`callout:Snowflake_SQL_API`) so no credentials or keys
 * ever live in Apex. Executes a fixed, parameterized curated-view query (never
 * LLM-generated SQL) with a strict timeout and graceful circuit-breaker error DTO.
 */
public with sharing class RestSnowflakeProvider extends SnowflakeDataAdapter {

    private static final String ENDPOINT = 'callout:Snowflake_SQL_API/api/v2/statements';
    private static final Integer TIMEOUT_MS = 5000;

    public override SnowflakeDataAdapter.SnowflakeSnapshotDTO getAccountSnapshot(
        String accountName,
        SnowflakeDataAdapter.FailureFlags flags
    ) {
        SnowflakeDataAdapter.SnowflakeSnapshotDTO dto = new SnowflakeDataAdapter.SnowflakeSnapshotDTO();
        dto.providerName = 'RestSnowflakeProvider (Named Credential)';

        HttpRequest req = new HttpRequest();
        req.setEndpoint(ENDPOINT);
        req.setMethod('POST');
        req.setTimeout(TIMEOUT_MS);
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('Accept', 'application/json');

        // Parameterized statement against a curated read-only Gold view (least privilege).
        Map<String, Object> payload = new Map<String, Object>{
            'statement' => 'SELECT PLAN_TIER, USAGE_UNITS, BASELINE_UNITS, SLA_UPTIME_PCT, MONTHLY_FEE, OVERAGE_AMOUNT, LAST_SYNCED_AT, WATERMARK_ID FROM SERVICING_GOLD.V_ACCOUNT_SNAPSHOT WHERE ACCOUNT_NAME = ? LIMIT 1',
            'timeout' => 5,
            'bindings' => new Map<String, Object>{
                '1' => new Map<String, String>{ 'type' => 'TEXT', 'value' => accountName }
            }
        };
        req.setBody(JSON.serialize(payload));

        try {
            HttpResponse res = new Http().send(req);
            if (res.getStatusCode() == 200) {
                Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                List<Object> dataRows = (List<Object>) parsed.get('data');
                if (dataRows != null && !dataRows.isEmpty()) {
                    List<Object> row = (List<Object>) dataRows[0];
                    dto.found = true;
                    dto.accountName = accountName;
                    dto.planTier = String.valueOf(row[0]);
                    dto.usageUnits = Decimal.valueOf(String.valueOf(row[1]));
                    dto.baselineUnits = Decimal.valueOf(String.valueOf(row[2]));
                    dto.slaUptimePct = Decimal.valueOf(String.valueOf(row[3]));
                    dto.monthlyFee = Decimal.valueOf(String.valueOf(row[4]));
                    dto.overageAmount = Decimal.valueOf(String.valueOf(row[5]));
                    dto.watermarkId = String.valueOf(row[7]);
                    dto.lastSyncedAt = System.now();
                    dto.isStale = false;
                    return dto;
                }
                dto.found = false;
                dto.errorMessage = 'No Snowflake row returned for ' + accountName;
                return dto;
            }
            dto.timedOut = (res.getStatusCode() == 504 || res.getStatusCode() == 408);
            dto.errorMessage = 'Snowflake REST API returned HTTP ' + res.getStatusCode();
        } catch (CalloutException ex) {
            dto.timedOut = true;
            dto.errorMessage = 'Snowflake callout failed: ' + ex.getMessage();
        }
        return dto;
    }
}
