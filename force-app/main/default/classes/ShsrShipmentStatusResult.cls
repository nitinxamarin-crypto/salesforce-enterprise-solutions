/**
 * Apex-backed Custom Lightning Type payload for structured shipment status
 * rendered in both Lightning Desktop (`lightningDesktopGenAi`) and Enhanced Web Chat v2 (`enhancedWebChat`).
 */
@JsonAccess(serializable='always' deserializable='always')
global class ShsrShipmentStatusResult {
    @AuraEnabled global String heading;
    @AuraEnabled global String audience;
    @AuraEnabled global String providerName;
    @AuraEnabled global Boolean isSimulated;
    @AuraEnabled global Boolean hasUnavailableOrStale;
    @AuraEnabled global String guidanceNote;
    @AuraEnabled global String errorMessage;
    @AuraEnabled global List<ShipmentItem> items;

    @JsonAccess(serializable='always' deserializable='always')
    global class ShipmentItem {
        @AuraEnabled global String referenceNumber;
        @AuraEnabled global String orderNumber;
        @AuraEnabled global String caseNumber;
        @AuraEnabled global String carrierName;
        @AuraEnabled global String trackingNumber;
        @AuraEnabled global String carrierStatus;
        @AuraEnabled global String providerOutcome;
        @AuraEnabled global String lastEventTimestampUtc;
        @AuraEnabled global String lastLocation;
        @AuraEnabled global String estimatedDeliveryDate;
        @AuraEnabled global String actualDeliveryDate;
        @AuraEnabled global String statusNote;
        @AuraEnabled global Boolean hasCarrierPickup;
        @AuraEnabled global String statusTone;
    }

    global ShsrShipmentStatusResult() {
        this.items = new List<ShipmentItem>();
        this.isSimulated = true;
        this.hasUnavailableOrStale = false;
    }
}
