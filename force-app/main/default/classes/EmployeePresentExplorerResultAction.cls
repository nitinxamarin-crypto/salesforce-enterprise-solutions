/**
 * Employee-audience PresentServiceExplorerResult invocable action.
 * Returns Custom Lightning Type (`c__serviceExplorerResult`) rendered in `lightningDesktopGenAi`.
 */
@JsonAccess(serializable='always' deserializable='always')
global with sharing class EmployeePresentExplorerResultAction {

    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Entity Type' description='Primary entity: Case, ReturnOrder, Order, Asset, Account, or Contact.')
        global String entityType;

        @InvocableVariable(label='Authorized Public References' description='Comma-separated or JSON array of ordered public references returned by QueryServiceRecords.')
        global String publicReferences;

        @InvocableVariable(label='Display Fields' description='Comma-separated list of approved field API names to show.')
        global String displayFields;

        @InvocableVariable(label='Include Carrier Status' description='Set true ONLY when combining Salesforce records with live carrier status.')
        global Boolean includeCarrierStatus;

        @InvocableVariable(label='Include Timeline' description='Set true to display verified dated timeline events.')
        global Boolean includeTimeline;

        @InvocableVariable(label='Heading' description='Short plain-text heading.')
        global String heading;

        @InvocableVariable(label='Clarification Prompt')
        global String clarificationPrompt;

        @InvocableVariable(label='Clarification Options')
        global String clarificationOptions;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Display Result' description='Structured employee display card payload rendered by c/serviceExplorerCard.')
        global ServiceExplorerDisplayResult displayResult;
    }

    @InvocableMethod(
        label='Employee Present Service Explorer Result'
        description='Render one final validated visual card/list/combined result in Lightning for the signed-in employee.'
        category='Employee Service Data Explorer'
    )
    global static List<Response> present(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null) return out;
        ServiceDataAuthService.AuthContext auth = ServiceDataAuthService.resolveEmployee();
        for (Request req : requests) {
            Response r = new Response();
            r.displayResult = ServiceDataPresenterService.buildDisplayResult(
                req != null ? req.entityType : null,
                CustomerLookupCarrierAction.parseRefList(req != null ? req.publicReferences : null),
                CustomerLookupCarrierAction.parseRefList(req != null ? req.displayFields : null),
                req != null && req.includeCarrierStatus == true,
                req != null && req.includeTimeline == true,
                req != null ? req.heading : null,
                req != null ? req.clarificationPrompt : null,
                CustomerLookupCarrierAction.parseRefList(req != null ? req.clarificationOptions : null),
                auth
            );
            out.add(r);
        }
        return out;
    }
}
