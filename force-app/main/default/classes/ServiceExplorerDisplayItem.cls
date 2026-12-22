/**
 * Top-level Custom Lightning Type model: a single customer-safe displayed record card
 * (Salesforce-only or combined Salesforce + Carrier result). Never carries raw 18-char Salesforce IDs.
 */
@JsonAccess(serializable='always' deserializable='always')
global class ServiceExplorerDisplayItem {
    @AuraEnabled global Integer position;
    @AuraEnabled global String entityType;
    @AuraEnabled global String title;
    @AuraEnabled global String publicRef;
    @AuraEnabled global String secondaryRef;
    @AuraEnabled global String crmStatus;
    @AuraEnabled global String crmStatusVariant; // info, success, warning, neutral
    @AuraEnabled global Boolean hasCarrierInfo;
    @AuraEnabled global String carrierName;
    @AuraEnabled global String carrierStatus;
    @AuraEnabled global String carrierStatusVariant;
    @AuraEnabled global String trackingNumber;
    @AuraEnabled global String carrierLastUpdate;
    @AuraEnabled global String carrierLocation;
    @AuraEnabled global String carrierOutcome; // SUCCESS, NO_MATCH, UNAVAILABLE
    @AuraEnabled global String carrierNote;
    @AuraEnabled global Boolean isSimulatedCarrier;
    @AuraEnabled global List<ServiceExplorerFieldFact> facts;
    @AuraEnabled global List<ServiceExplorerTimelineEvent> timeline;
    @AuraEnabled global String followUpLabel;
    @AuraEnabled global String followUpPrompt;

    global ServiceExplorerDisplayItem() {
        this.hasCarrierInfo = false;
        this.isSimulatedCarrier = false;
        this.facts = new List<ServiceExplorerFieldFact>();
        this.timeline = new List<ServiceExplorerTimelineEvent>();
    }
}
