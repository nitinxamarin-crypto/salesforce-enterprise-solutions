/**
 * Mock Snowflake Provider backed by Snowflake_Account_Snapshot__c.
 *
 * Mirrors a curated Snowflake Gold table and supports live failure-mode simulation
 * (warehouse timeout & stale sync watermarks) so failure handling can be demoed live.
 */
public with sharing class MockSnowflakeProvider extends SnowflakeDataAdapter {

    public override SnowflakeDataAdapter.SnowflakeSnapshotDTO getAccountSnapshot(
        String accountName,
        SnowflakeDataAdapter.FailureFlags flags
    ) {
        SnowflakeDataAdapter.FailureFlags cfg = (flags == null)
            ? new SnowflakeDataAdapter.FailureFlags()
            : flags;

        SnowflakeDataAdapter.SnowflakeSnapshotDTO dto = new SnowflakeDataAdapter.SnowflakeSnapshotDTO();
        dto.providerName = 'MockSnowflakeProvider (Gold Snapshot)';

        if (cfg.simulateTimeout == true) {
            dto.timedOut = true;
            dto.errorMessage = 'Snowflake SQL Warehouse timed out after 5000ms (simulated failure mode).';
            return dto;
        }

        String search = '%' + (String.isBlank(accountName) ? 'Acme' : accountName.trim()) + '%';
        List<Snowflake_Account_Snapshot__c> rows = [
            SELECT Account__r.Name, Plan_Tier__c, Usage_Units__c, Baseline_Units__c,
                   SLA_Uptime_Pct__c, Monthly_Fee__c, Overage_Amount__c, Anomaly_Flag__c,
                   Last_Synced_At__c, Watermark_Id__c
            FROM Snowflake_Account_Snapshot__c
            WHERE Account__r.Name LIKE :search
            WITH USER_MODE
            ORDER BY Last_Synced_At__c DESC NULLS LAST
            LIMIT 1
        ];

        if (rows.isEmpty()) {
            dto.found = false;
            dto.errorMessage = 'No Snowflake Gold snapshot found for account matching "' + accountName + '".';
            return dto;
        }

        Snowflake_Account_Snapshot__c r = rows[0];
        dto.found = true;
        dto.accountName = r.Account__r != null ? r.Account__r.Name : accountName;
        dto.planTier = r.Plan_Tier__c;
        dto.usageUnits = r.Usage_Units__c;
        dto.baselineUnits = r.Baseline_Units__c;
        dto.slaUptimePct = r.SLA_Uptime_Pct__c;
        dto.monthlyFee = r.Monthly_Fee__c;
        dto.overageAmount = r.Overage_Amount__c;
        dto.anomalyFlag = r.Anomaly_Flag__c == true;
        dto.watermarkId = r.Watermark_Id__c;

        DateTime effectiveSync = (r.Last_Synced_At__c != null) ? r.Last_Synced_At__c : System.now();
        if (cfg.simulateStaleHours != null && cfg.simulateStaleHours > 0) {
            effectiveSync = System.now().addHours(-cfg.simulateStaleHours);
        }
        dto.lastSyncedAt = effectiveSync;

        Long ageMs = System.now().getTime() - effectiveSync.getTime();
        dto.dataAgeHours = Integer.valueOf(Math.max(0, ageMs / 3600000));
        Integer threshold = (cfg.staleThresholdHours != null && cfg.staleThresholdHours > 0)
            ? cfg.staleThresholdHours
            : 24;
        dto.isStale = dto.dataAgeHours > threshold;

        return dto;
    }
}
