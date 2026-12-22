@JsonAccess(serializable='always' deserializable='always')
global with sharing class ShsrShiftReviewAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Scope Filter' description='ALL_OPEN, DUE_BEFORE_SHIFT_END, TRANSFERRED_ONLY, or TRANSFERRED_BEFORE_SHIFT_END.')
        global String scopeFilter;

        @InvocableVariable(label='Refresh Index First' description='Set true to idempotently refresh the Service_Commitment__c index against live outbound emails before ranking.')
        global Boolean refreshFirst;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Shift Review JSON' description='Ranked end-of-shift commitment review with explicit timezone, shift end boundary, asOf timestamp, completeness flag, explainable ranking reasons, and source IDs.')
        global String shiftReviewJson;
    }

    @InvocableMethod(
        label='SHSR Run End-of-Shift Commitment Review'
        description='Run a deterministic, user-permission-enforced end-of-shift commitment review across accessible cases with explicit timezone, shift boundary, completeness status, and explainable ranking reasons.'
        category='Service Handoff and Shift Review'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.shiftReviewJson = JSON.serialize(
                ShsrCommitmentIndexService.runShiftReview(
                    req != null ? req.scopeFilter : 'DUE_BEFORE_SHIFT_END',
                    req != null && req.refreshFirst == true
                )
            );
            out.add(r);
        }
        return out;
    }
}
