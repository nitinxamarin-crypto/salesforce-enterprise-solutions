/**
 * Factory for ICarrierStatusProvider.
 * To connect a live carrier API later, implement ICarrierStatusProvider using a Named Credential
 * callout and return it here — no agent action or LWC changes required.
 */
public with sharing class CarrierStatusProviderFactory {
    @TestVisible
    private static ICarrierStatusProvider testProvider;

    public static ICarrierStatusProvider getProvider() {
        if (testProvider != null) {
            return testProvider;
        }
        return new MockCarrierStatusProvider();
    }
}
