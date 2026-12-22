@JsonAccess(serializable='always' deserializable='always')
global with sharing class AmaRenderRecordSpotlightAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Object API Name' description='Any accessible Salesforce object API name, e.g., Account, Opportunity, Case, Contact.' required=true)
        global String objectApiName;

        @InvocableVariable(label='Search Field' description='Optional field API name to match against (defaults to Name/CaseNumber/Subject).')
        global String searchField;

        @InvocableVariable(label='Search Value' description='Optional partial or exact text/ID to locate the record (if blank, shows most recently modified record).')
        global String searchValue;

        @InvocableVariable(label='Fields CSV' description='Optional comma-separated field API names to show in the spotlight grid.')
        global String fieldsCsv;

        @InvocableVariable(label='Title' description='Optional custom spotlight heading.')
        global String title;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Spotlight Result' description='360-degree record spotlight card rendered by c/amaRecordSpotlightCard.')
        global AmaRecordSpotlightResult spotlightResult;
    }

    @InvocableMethod(
        label='AMA Render Record Spotlight'
        description='Dynamically fetch a single Salesforce record and render a rich 360-degree spotlight LWC card with key fields and navigation.'
        category='Ask Me Anything'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.spotlightResult = AmaDynamicAnalyticsService.buildRecordSpotlight(
                req != null ? req.objectApiName : null,
                req != null ? req.searchField : null,
                req != null ? req.searchValue : null,
                req != null ? req.fieldsCsv : null,
                req != null ? req.title : null
            );
            out.add(r);
        }
        return out;
    }
}
