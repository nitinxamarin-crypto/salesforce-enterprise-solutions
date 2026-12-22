@JsonAccess(serializable='always' deserializable='always')
global class AmaKpiMetricsResult {
    @AuraEnabled global String title;
    @AuraEnabled global String subtitle;
    @AuraEnabled global String objectApiName;
    @AuraEnabled global String summaryNote;
    @AuraEnabled global String soqlExecuted;
    @AuraEnabled global String errorMessage;
    @AuraEnabled global List<KpiTile> tiles;

    @JsonAccess(serializable='always' deserializable='always')
    global class KpiTile {
        @AuraEnabled global String label;
        @AuraEnabled global String formattedValue;
        @AuraEnabled global String badgeText;
        @AuraEnabled global String tone;
        @AuraEnabled global String caption;
    }

    global AmaKpiMetricsResult() {
        this.tiles = new List<KpiTile>();
    }
}
