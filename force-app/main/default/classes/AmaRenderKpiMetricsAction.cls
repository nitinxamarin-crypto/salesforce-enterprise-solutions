@JsonAccess(serializable='always' deserializable='always')
global with sharing class AmaRenderKpiMetricsAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Object API Name' description='Any accessible Salesforce object API name, e.g., Opportunity, Case, Account, Order.' required=true)
        global String objectApiName;

        @InvocableVariable(label='Group By Field' description='Optional picklist/groupable field for breakdown tiles when no numeric field is summed.')
        global String groupByField;

        @InvocableVariable(label='Sum Field' description='Optional numeric/currency field API name to compute SUM, AVG, and MAX (e.g., Amount, AnnualRevenue).')
        global String sumField;

        @InvocableVariable(label='WHERE Clause' description='Optional SOQL WHERE filter without the WHERE keyword.')
        global String whereClause;

        @InvocableVariable(label='Title' description='Concise KPI dashboard heading.')
        global String title;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='KPI Result' description='Executive KPI dashboard card rendered by c/amaKpiMetricsCard.')
        global AmaKpiMetricsResult kpiResult;
    }

    @InvocableMethod(
        label='AMA Render KPI Metrics'
        description='Dynamically aggregate counts, sums, averages, and peaks for any Salesforce object and render an executive KPI dashboard LWC card.'
        category='Ask Me Anything'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.kpiResult = AmaDynamicAnalyticsService.buildKpiMetrics(
                req != null ? req.objectApiName : null,
                req != null ? req.groupByField : null,
                req != null ? req.sumField : null,
                req != null ? req.whereClause : null,
                req != null ? req.title : null
            );
            out.add(r);
        }
        return out;
    }
}
