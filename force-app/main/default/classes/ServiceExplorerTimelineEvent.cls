/**
 * Top-level Custom Lightning Type model: an actual dated timeline milestone.
 * Never populated with invented intermediate events; estimated dates are explicitly marked.
 */
@JsonAccess(serializable='always' deserializable='always')
global class ServiceExplorerTimelineEvent {
    @AuraEnabled global String eventLabel;
    @AuraEnabled global String eventDate;
    @AuraEnabled global String source;
    @AuraEnabled global Boolean isEstimated;

    global ServiceExplorerTimelineEvent() {}

    global ServiceExplorerTimelineEvent(String eventLabel, String eventDate, String source, Boolean isEstimated) {
        this.eventLabel = eventLabel;
        this.eventDate = eventDate;
        this.source = source;
        this.isEstimated = isEstimated == true;
    }
}
