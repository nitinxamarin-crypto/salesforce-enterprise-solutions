/**
 * Factory for swapping Snowflake providers with zero code changes in Agent Actions.
 */
public with sharing class SnowflakeAdapterFactory {

    @TestVisible
    private static String activeMode = 'MOCK';

    public static SnowflakeDataAdapter getAdapter(String modeOverride) {
        String mode = String.isNotBlank(modeOverride) ? modeOverride : activeMode;
        if (mode != null && mode.equalsIgnoreCase('REST')) {
            return new RestSnowflakeProvider();
        }
        return new MockSnowflakeProvider();
    }

    public static SnowflakeDataAdapter getAdapter() {
        return getAdapter(activeMode);
    }
}
