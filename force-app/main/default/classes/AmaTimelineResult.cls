@JsonAccess(serializable='always' deserializable='always')
global class AmaTimelineResult {
    @AuraEnabled global String title;
    @AuraEnabled global String subtitle;
    @AuraEnabled global String objectApiName;
    @AuraEnabled global String soqlExecuted;
    @AuraEnabled global String errorMessage;
    @AuraEnabled global List<TimelineItem> events;

    @JsonAccess(serializable='always' deserializable='always')
    global class TimelineItem {
        @AuraEnabled global String recordId;
        @AuraEnabled global String dateLabel;
        @AuraEnabled global String headline;
        @AuraEnabled global String detail;
        @AuraEnabled global String statusBadge;
        @AuraEnabled global String tone;
    }

    global AmaTimelineResult() {
        this.events = new List<TimelineItem>();
    }
}
