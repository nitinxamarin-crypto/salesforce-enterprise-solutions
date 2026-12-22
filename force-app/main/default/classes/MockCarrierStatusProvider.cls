/**
 * Simulated external carrier API backed by Mock_Carrier_Event__mdt.
 * Live carrier status exists ONLY here (never duplicated on Salesforce Case/Order records)
 * so cross-source orchestration is genuinely required at runtime.
 */
public with sharing class MockCarrierStatusProvider implements ICarrierStatusProvider {
    @TestVisible
    private static Boolean simulateGlobalOutage = false;

    public String getProviderName() {
        return 'ApexParcel Express (Simulated)';
    }

    public Boolean isSimulated() {
        return true;
    }

    public Map<String, CarrierStatusRecord> lookupBatch(List<String> lookupReferences) {
        Map<String, CarrierStatusRecord> out = new Map<String, CarrierStatusRecord>();
        if (lookupReferences == null || lookupReferences.isEmpty()) {
            return out;
        }

        // Index CMDT fixtures by uppercase Lookup_Reference__c (zero SOQL via getAll()).
        Map<String, Mock_Carrier_Event__mdt> fixturesByRef = new Map<String, Mock_Carrier_Event__mdt>();
        if (!simulateGlobalOutage) {
            for (Mock_Carrier_Event__mdt ev : Mock_Carrier_Event__mdt.getAll().values()) {
                if (String.isNotBlank(ev.Lookup_Reference__c)) {
                    fixturesByRef.put(ev.Lookup_Reference__c.trim().toUpperCase(), ev);
                }
            }
        }

        String nowIso = Datetime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');

        for (String rawRef : lookupReferences) {
            if (String.isBlank(rawRef)) continue;
            String key = rawRef.trim().toUpperCase();
            CarrierStatusRecord rec = new CarrierStatusRecord();
            rec.lookupReference = rawRef.trim();
            rec.isSimulated = true;
            rec.carrierName = getProviderName();

            if (simulateGlobalOutage) {
                rec.providerOutcome = 'UNAVAILABLE';
                rec.carrierStatus = 'Unavailable';
                rec.lastUpdateUtc = nowIso;
                rec.statusNote = 'Simulated external carrier outage: live tracking could not be reached.';
                out.put(key, rec);
                continue;
            }

            Mock_Carrier_Event__mdt m = fixturesByRef.get(key);
            if (m == null) {
                rec.providerOutcome = 'NO_MATCH';
                rec.carrierStatus = 'Not Found';
                rec.lastUpdateUtc = nowIso;
                rec.statusNote = 'No carrier tracking record exists for fulfillment reference ' + rec.lookupReference + '.';
            } else {
                rec.carrierName = String.isNotBlank(m.Carrier_Name__c) ? m.Carrier_Name__c : getProviderName();
                rec.trackingNumber = m.Tracking_Number__c;
                rec.carrierStatus = m.Carrier_Status__c;
                rec.lastUpdateUtc = String.isNotBlank(m.Last_Update_Utc__c) ? m.Last_Update_Utc__c : nowIso;
                rec.estimatedDeliveryDate = m.Estimated_Delivery_Date__c;
                rec.actualDeliveryDate = m.Actual_Delivery_Date__c;
                rec.lastLocation = m.Last_Location__c;
                rec.providerOutcome = String.isNotBlank(m.Simulated_Outcome__c) ? m.Simulated_Outcome__c.toUpperCase() : 'SUCCESS';
                rec.statusNote = m.Status_Note__c;
            }
            out.put(key, rec);
        }
        return out;
    }
}
