/**
 * Top-level Custom Lightning Type model bound to LightningTypeBundle `serviceExplorerResult`.
 * Built 100% server-side from validated Salesforce records and authorized carrier lookups.
 */
@JsonAccess(serializable='always' deserializable='always')
global class ServiceExplorerDisplayResult {
    @AuraEnabled global String outcomeType; // SINGLE, LIST, COMBINED, PARTIAL, EMPTY, CLARIFICATION, UNAUTHORIZED
    @AuraEnabled global String audienceLabel; // Customer or Employee
    @AuraEnabled global String heading;
    @AuraEnabled global String summary;
    @AuraEnabled global Integer totalCount;
    @AuraEnabled global Integer displayedCount;
    @AuraEnabled global Boolean truncated;
    @AuraEnabled global Boolean hasPartialWarning;
    @AuraEnabled global String partialWarningMessage;
    @AuraEnabled global String clarificationPrompt;
    @AuraEnabled global List<String> clarificationOptions;
    @AuraEnabled global List<ServiceExplorerDisplayItem> items;
    @AuraEnabled global String textFallback;

    global ServiceExplorerDisplayResult() {
        this.totalCount = 0;
        this.displayedCount = 0;
        this.truncated = false;
        this.hasPartialWarning = false;
        this.clarificationOptions = new List<String>();
        this.items = new List<ServiceExplorerDisplayItem>();
    }
}
