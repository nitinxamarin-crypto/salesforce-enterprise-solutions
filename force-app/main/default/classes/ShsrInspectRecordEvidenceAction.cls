@JsonAccess(serializable='always' deserializable='always')
global with sharing class ShsrInspectRecordEvidenceAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Record ID or CaseNumber' description='Current Salesforce Case ID, CaseNumber, or Account ID.' required=true)
        global String recordIdOrRef;

        @InvocableVariable(label='Object API Name' description='Optional object API name (Case or Account).')
        global String objectApiName;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Handoff Evidence JSON' description='Structured, source-linked handoff brief, verified CaseHistory transfer boundary, emails, notes, tasks, commitments, and suggested missing-fact checks.')
        global String evidenceJson;
    }

    @InvocableMethod(
        label='SHSR Inspect Record Evidence'
        description='Read authorized Case or Account details, verified CaseHistory ownership transfer timestamp (never substituting LastModifiedDate), permitted EmailMessage/CaseComment/Task evidence, commitments, and missing-fact suggestions.'
        category='Service Handoff and Shift Review'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            ShsrEvidenceService.HandoffBrief brief = ShsrEvidenceService.getRecordHandoffContext(
                req != null ? req.recordIdOrRef : null,
                req != null ? req.objectApiName : null
            );
            r.evidenceJson = JSON.serialize(brief);
            out.add(r);
        }
        return out;
    }
}
