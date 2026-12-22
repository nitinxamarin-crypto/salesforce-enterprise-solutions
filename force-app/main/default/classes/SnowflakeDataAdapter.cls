/**
 * Swappable Snowflake Integration Adapter Interface.
 *
 * Isolates Agentforce actions from how Snowflake data is fetched so the org can
 * move from Mock -> Snowflake SQL REST API -> Data Cloud Zero-Copy without
 * changing any agent topic or action contract.
 *
 * Note: Always uses parameterized lookups (never free-form LLM text-to-SQL).
 */
public abstract class SnowflakeDataAdapter {

    public abstract SnowflakeSnapshotDTO getAccountSnapshot(String accountName, FailureFlags flags);

    public class FailureFlags {
        public Boolean simulateTimeout = false;
        public Integer simulateStaleHours = 0;
        public Integer staleThresholdHours = 24;
    }

    public class SnowflakeSnapshotDTO {
        public Boolean found = false;
        public Boolean timedOut = false;
        public Boolean isStale = false;
        public Integer dataAgeHours = 0;
        public String providerName;
        public String accountName;
        public String planTier;
        public Decimal usageUnits;
        public Decimal baselineUnits;
        public Decimal slaUptimePct;
        public Decimal monthlyFee;
        public Decimal overageAmount;
        public Boolean anomalyFlag = false;
        public DateTime lastSyncedAt;
        public String watermarkId;
        public String errorMessage;
    }
}
