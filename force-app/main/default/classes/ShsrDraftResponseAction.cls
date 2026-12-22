@JsonAccess(serializable='always' deserializable='always')
global with sharing class ShsrDraftResponseAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Case ID or CaseNumber' description='Case ID or CaseNumber to draft a response for.' required=true)
        global String caseId;

        @InvocableVariable(label='Draft Type' description='CUSTOMER_REPLY (draft-only, no internal notes, no unsupported delivery date) or INTERNAL_HANDOFF.')
        global String draftType;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Draft JSON' description='Draft-only customer email or internal handoff brief with applied guardrails and source citations. Never sends email.')
        global String draftJson;
    }

    @InvocableMethod(
        label='SHSR Prepare Draft Response or Handoff Brief'
        description='Prepare a draft-only customer reply (excluding internal notes and unsupported delivery dates, sending no email) or an internal handoff/escalation brief.'
        category='Service Handoff and Shift Review'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.draftJson = JSON.serialize(
                ShsrEvidenceService.buildDraft(
                    req != null ? req.caseId : null,
                    req != null ? req.draftType : 'CUSTOMER_REPLY'
                )
            );
            out.add(r);
        }
        return out;
    }
}
