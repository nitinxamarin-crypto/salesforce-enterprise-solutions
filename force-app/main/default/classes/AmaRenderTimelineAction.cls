@JsonAccess(serializable='always' deserializable='always')
global with sharing class AmaRenderTimelineAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Object API Name' description='Any accessible Salesforce object API name, e.g., Case, Opportunity, Order, Task, Account.' required=true)
        global String objectApiName;

        @InvocableVariable(label='Date Field' description='Optional date/datetime field API name to order by (defaults to CreatedDate).')
        global String dateField;

        @InvocableVariable(label='Title Field' description='Optional field API name for each event headline (defaults to Name/CaseNumber/Subject).')
        global String titleField;

        @InvocableVariable(label='Detail Field' description='Optional field API name for each event subtitle/description.')
        global String detailField;

        @InvocableVariable(label='Status Field' description='Optional field API name for each event status badge.')
        global String statusField;

        @InvocableVariable(label='WHERE Clause' description='Optional SOQL WHERE filter without the WHERE keyword.')
        global String whereClause;

        @InvocableVariable(label='Row Limit' description='Optional maximum number of timeline events (default 8, max 20).')
        global Integer rowLimit;

        @InvocableVariable(label='Title' description='Concise timeline heading.')
        global String title;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Timeline Result' description='Chronological activity timeline card rendered by c/amaTimelineCard.')
        global AmaTimelineResult timelineResult;
    }

    @InvocableMethod(
        label='AMA Render Timeline'
        description='Dynamically query chronological Salesforce records or milestones and render a visual vertical timeline LWC card.'
        category='Ask Me Anything'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.timelineResult = AmaDynamicAnalyticsService.buildTimeline(
                req != null ? req.objectApiName : null,
                req != null ? req.dateField : null,
                req != null ? req.titleField : null,
                req != null ? req.detailField : null,
                req != null ? req.statusField : null,
                req != null ? req.whereClause : null,
                req != null ? req.rowLimit : 8,
                req != null ? req.title : null
            );
            out.add(r);
        }
        return out;
    }
}
