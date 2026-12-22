/**
 * Normalized external carrier lookup response per fulfillment reference.
 */
public with sharing class CarrierStatusRecord {
    @AuraEnabled public String lookupReference;
    @AuraEnabled public String carrierName;
    @AuraEnabled public String trackingNumber;
    @AuraEnabled public String carrierStatus;
    @AuraEnabled public String lastUpdateUtc;
    @AuraEnabled public Date estimatedDeliveryDate;
    @AuraEnabled public Date actualDeliveryDate;
    @AuraEnabled public String lastLocation;
    @AuraEnabled public String providerOutcome; // SUCCESS, NO_MATCH, UNAVAILABLE
    @AuraEnabled public String statusNote;
    @AuraEnabled public Boolean isSimulated;
}
