@JsonAccess(serializable='always' deserializable='always')
global with sharing class ShsrRetrievePolicyAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Policy Query' description='Keywords describing the policy topic (e.g., shipping label tracking handoff commitment SLA).')
        global String queryText;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Policy Guidance JSON' description='Approved active Policy_Document__c records with IDs and excerpts, clearly marked distinct from live transaction facts.')
        global String policyJson;
    }

    @InvocableMethod(
        label='SHSR Retrieve Approved Policy Guidance'
        description='Retrieve approved active Policy_Document__c guidance with source IDs. Keep policy guidance distinct from live shipment or case facts.'
        category='Service Handoff and Shift Review'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.policyJson = JSON.serialize(
                ShsrEvidenceService.searchApprovedPolicies(req != null ? req.queryText : null)
            );
            out.add(r);
        }
        return out;
    }
}
