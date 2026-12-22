@JsonAccess(serializable='always' deserializable='always')
global with sharing class AmaRenderDataTableAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Object API Name' description='Any accessible Salesforce object API name, e.g., Opportunity, Case, Account, Contact, Lead, Order, Product2, or custom __c / __mdt.' required=true)
        global String objectApiName;

        @InvocableVariable(label='Fields CSV' description='Optional comma-separated field API names to display as columns.')
        global String fieldsCsv;

        @InvocableVariable(label='WHERE Clause' description='Optional SOQL WHERE filter without the WHERE keyword, e.g., IsClosed = false or Amount > 10000.')
        global String whereClause;

        @InvocableVariable(label='ORDER BY Clause' description='Optional ORDER BY expression, e.g., Amount DESC or CreatedDate DESC.')
        global String orderByClause;

        @InvocableVariable(label='Row Limit' description='Optional maximum number of rows (default 15, max 50).')
        global Integer rowLimit;

        @InvocableVariable(label='Title' description='Concise card heading.')
        global String title;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Table Result' description='Interactive sortable data table rendered by c/amaDataTableCard.')
        global AmaDataTableResult tableResult;
    }

    @InvocableMethod(
        label='AMA Render Data Table'
        description='Dynamically query any accessible Salesforce object and render an interactive, searchable, sortable data table LWC card.'
        category='Ask Me Anything'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.tableResult = AmaDynamicAnalyticsService.buildDataTable(
                req != null ? req.objectApiName : null,
                req != null ? req.fieldsCsv : null,
                req != null ? req.whereClause : null,
                req != null ? req.orderByClause : null,
                req != null ? req.rowLimit : 15,
                req != null ? req.title : null
            );
            out.add(r);
        }
        return out;
    }
}
