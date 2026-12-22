/**
 * Customer-audience PresentServiceExplorerResult invocable action.
 * Returns the Custom Lightning Type (`c__serviceExplorerResult`) built 100% server-side
 * from verified Salesforce records and authorized carrier statuses — never trusting model-supplied facts.
 */
@JsonAccess(serializable='always' deserializable='always')
global with sharing class CustomerPresentExplorerResultAction {

    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Entity Type' description='Primary entity to display: Case, ReturnOrder, Order, or Asset.')
        global String entityType;

        @InvocableVariable(label='Authorized Public References' description='Comma-separated or JSON array of ordered public references (e.g., CaseNumbers) returned by QueryServiceRecords.')
        global String publicReferences;

        @InvocableVariable(label='Display Fields' description='Comma-separated list of approved field API names to show on each card.')
        global String displayFields;

        @InvocableVariable(label='Include Carrier Status' description='Set true ONLY when combining Salesforce records with live carrier status for this question.')
        global Boolean includeCarrierStatus;

        @InvocableVariable(label='Include Timeline' description='Set true to display a dated vertical timeline from verified record timestamps.')
        global Boolean includeTimeline;

        @InvocableVariable(label='Heading' description='Short plain-text heading describing the result.')
        global String heading;

        @InvocableVariable(label='Clarification Prompt' description='Optional clarifying question if the request is ambiguous.')
        global String clarificationPrompt;

        @InvocableVariable(label='Clarification Options' description='Optional comma-separated human-readable choices.')
        global String clarificationOptions;

        @InvocableVariable(label='Messaging Session Id (System Linked)')
        global String messagingSessionId;

        @InvocableVariable(label='Messaging End User Id (System Linked)')
        global String messagingEndUserId;

        @InvocableVariable(label='Verified Contact Id (System Linked)')
        global String verifiedContactId;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Display Result' description='Structured customer-safe display card payload rendered by c/serviceExplorerCard.')
        global ServiceExplorerDisplayResult displayResult;
    }

    @InvocableMethod(
        label='Customer Present Service Explorer Result'
        description='Render one final validated visual card/list/combined result for the customer from authorized record references.'
        category='Customer Service Data Explorer'
    )
    global static List<Response> present(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null) return out;
        for (Request req : requests) {
            Response r = new Response();
            ServiceDataAuthService.AuthContext auth = ServiceDataAuthService.resolveCustomer(
                req != null ? req.messagingSessionId : null,
                req != null ? req.messagingEndUserId : null,
                req != null ? req.verifiedContactId : null
            );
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
