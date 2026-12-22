/**
 * Top-level Custom Lightning Type model: a single validated label/value fact displayed on a card.
 */
@JsonAccess(serializable='always' deserializable='always')
global class ServiceExplorerFieldFact {
    @AuraEnabled global String label;
    @AuraEnabled global String value;
    @AuraEnabled global String source; // Salesforce or Carrier (Simulated)

    global ServiceExplorerFieldFact() {}

    global ServiceExplorerFieldFact(String label, String value, String source) {
        this.label = label;
        this.value = value;
        this.source = source;
    }
}
