@JsonAccess(serializable='always' deserializable='always')
global class AmaBarChartResult {
    @AuraEnabled global String title;
    @AuraEnabled global String subtitle;
    @AuraEnabled global String objectApiName;
    @AuraEnabled global String metricLabel;
    @AuraEnabled global String totalLabel;
    @AuraEnabled global String soqlExecuted;
    @AuraEnabled global String errorMessage;
    @AuraEnabled global List<ChartBar> bars;

    @JsonAccess(serializable='always' deserializable='always')
    global class ChartBar {
        @AuraEnabled global String label;
        @AuraEnabled global Decimal rawValue;
        @AuraEnabled global String formattedValue;
        @AuraEnabled global Decimal percentOfMax;
        @AuraEnabled global Decimal percentOfTotal;
        @AuraEnabled global String tone;
    }

    global AmaBarChartResult() {
        this.bars = new List<ChartBar>();
    }
}
