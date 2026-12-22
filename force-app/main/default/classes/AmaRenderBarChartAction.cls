@JsonAccess(serializable='always' deserializable='always')
global with sharing class AmaRenderBarChartAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Object API Name' description='Any accessible Salesforce object API name, e.g., Opportunity, Case, Account, Lead.' required=true)
        global String objectApiName;

        @InvocableVariable(label='Group By Field' description='Groupable field API name, e.g., StageName, Status, Priority, Industry, Type.')
        global String groupByField;

        @InvocableVariable(label='Aggregate Function' description='COUNT, SUM, or AVG (defaults to COUNT).')
        global String aggregateFunc;

        @InvocableVariable(label='Aggregate Field' description='Numeric/currency field API name when using SUM or AVG, e.g., Amount.')
        global String aggregateField;

        @InvocableVariable(label='WHERE Clause' description='Optional SOQL WHERE filter without the WHERE keyword.')
        global String whereClause;

        @InvocableVariable(label='Title' description='Concise chart heading.')
        global String title;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Chart Result' description='Visual horizontal bar chart card rendered by c/amaBarChartCard.')
        global AmaBarChartResult chartResult;
    }

    @InvocableMethod(
        label='AMA Render Bar Chart'
        description='Dynamically execute a GROUP BY aggregate query on any Salesforce object and render a visual bar chart LWC card.'
        category='Ask Me Anything'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.chartResult = AmaDynamicAnalyticsService.buildBarChart(
                req != null ? req.objectApiName : null,
                req != null ? req.groupByField : null,
                req != null ? req.aggregateFunc : 'COUNT',
                req != null ? req.aggregateField : null,
                req != null ? req.whereClause : null,
                req != null ? req.title : null
            );
            out.add(r);
        }
        return out;
    }
}
