@JsonAccess(serializable='always' deserializable='always')
global class AmaDataTableResult {
    @AuraEnabled global String title;
    @AuraEnabled global String subtitle;
    @AuraEnabled global String objectApiName;
    @AuraEnabled global Integer totalCount;
    @AuraEnabled global String soqlExecuted;
    @AuraEnabled global String errorMessage;
    @AuraEnabled global List<ColumnDef> columns;
    @AuraEnabled global List<RowItem> rows;

    @JsonAccess(serializable='always' deserializable='always')
    global class ColumnDef {
        @AuraEnabled global String apiName;
        @AuraEnabled global String label;
        @AuraEnabled global String dataType;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class RowItem {
        @AuraEnabled global String recordId;
        @AuraEnabled global String primaryLabel;
        @AuraEnabled global List<CellValue> cells;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class CellValue {
        @AuraEnabled global String apiName;
        @AuraEnabled global String label;
        @AuraEnabled global String value;
        @AuraEnabled global Boolean isStatus;
        @AuraEnabled global String tone;
    }

    global AmaDataTableResult() {
        this.columns = new List<ColumnDef>();
        this.rows = new List<RowItem>();
        this.totalCount = 0;
    }
}
