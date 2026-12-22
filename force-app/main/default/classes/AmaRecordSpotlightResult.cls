@JsonAccess(serializable='always' deserializable='always')
global class AmaRecordSpotlightResult {
    @AuraEnabled global String title;
    @AuraEnabled global String subtitle;
    @AuraEnabled global String objectApiName;
    @AuraEnabled global String objectLabel;
    @AuraEnabled global String recordId;
    @AuraEnabled global String statusBadge;
    @AuraEnabled global String statusTone;
    @AuraEnabled global String soqlExecuted;
    @AuraEnabled global String errorMessage;
    @AuraEnabled global List<FieldItem> fields;
    @AuraEnabled global List<RelatedChip> relatedItems;

    @JsonAccess(serializable='always' deserializable='always')
    global class FieldItem {
        @AuraEnabled global String apiName;
        @AuraEnabled global String label;
        @AuraEnabled global String value;
        @AuraEnabled global String dataType;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class RelatedChip {
        @AuraEnabled global String label;
        @AuraEnabled global String value;
        @AuraEnabled global String tone;
    }

    global AmaRecordSpotlightResult() {
        this.fields = new List<FieldItem>();
        this.relatedItems = new List<RelatedChip>();
    }
}
