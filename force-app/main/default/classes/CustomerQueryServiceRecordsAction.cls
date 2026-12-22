/**
 * Customer-audience QueryServiceRecords invocable action.
 * Identity inputs MUST be bound from trusted linked session variables in Agent Script, never from user text.
 */
public with sharing class CustomerQueryServiceRecordsAction {
    public class Request {
        @InvocableVariable(label='Structured Query Plan JSON' description='Validated JSON plan with entity, fields, filters [{field,operator,value}], sortBy, sortDirection, limit, and optional relatedLookups.' required=true)
        public String queryPlanJson;

        @InvocableVariable(label='Messaging Session Id (System Linked)' description='Trusted server-side MessagingSession Id.')
        public String messagingSessionId;

        @InvocableVariable(label='Messaging End User Id (System Linked)' description='Trusted server-side MessagingEndUser Id.')
        public String messagingEndUserId;

        @InvocableVariable(label='Verified Contact Id (System Linked)' description='Trusted server-side verified Contact Id.')
        public String verifiedContactId;
    }

    public class Response {
        @InvocableVariable(label='Query Result JSON' description='Customer-entitled query result JSON with safe public references and stable display positions (intermediate; do not show raw JSON to the customer).')
        public String resultJson;
    }

    @InvocableMethod(
        label='Customer Query Service Records'
        description='Execute a validated structured query plan scoped strictly to the verified customer session. Never accepts raw SOQL.'
        category='Customer Service Data Explorer'
    )
    public static List<Response> query(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null) return out;
        for (Request req : requests) {
            Response r = new Response();
            ServiceDataAuthService.AuthContext auth = ServiceDataAuthService.resolveCustomer(
                req != null ? req.messagingSessionId : null,
                req != null ? req.messagingEndUserId : null,
                req != null ? req.verifiedContactId : null
            );
            ServiceDataQueryEngine.QueryOutcome outcome =
                ServiceDataQueryEngine.executePlanJson(req != null ? req.queryPlanJson : null, auth);
            r.resultJson = JSON.serialize(outcome);
            out.add(r);
        }
        return out;
    }
}
