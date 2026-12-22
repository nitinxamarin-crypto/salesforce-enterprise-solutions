@JsonAccess(serializable='always' deserializable='always')
global with sharing class ShsrCreateFollowUpTaskAction {
    @JsonAccess(serializable='always' deserializable='always')
    global class Request {
        @InvocableVariable(label='Case ID' description='Salesforce Case ID for the follow-up Task.' required=true)
        global String caseId;

        @InvocableVariable(label='Subject' description='Concise Task subject.' required=true)
        global String subject;

        @InvocableVariable(label='Description' description='Detailed follow-up instructions.')
        global String description;

        @InvocableVariable(label='Activity Date ISO' description='Due date in YYYY-MM-DD format (defaults to today).')
        global String activityDateIso;

        @InvocableVariable(label='Idempotency Key' description='Deterministic key so retries cannot create duplicate tasks.')
        global String idempotencyKey;

        @InvocableVariable(label='Confirmed' description='MUST be true ONLY after explicit rep confirmation. If false, no Task is created.' required=true)
        global Boolean confirmed;
    }

    @JsonAccess(serializable='always' deserializable='always')
    global class Response {
        @InvocableVariable(label='Task Result JSON' description='Task creation/deduplication outcome JSON.')
        global String taskResultJson;
    }

    @InvocableMethod(
        label='SHSR Create Confirmed Follow-Up Task'
        description='Create an idempotent follow-up Task ONLY after explicit user confirmation (confirmed=true). Retries return the single existing Task without creating duplicates.'
        category='Service Handoff and Shift Review'
    )
    global static List<Response> run(List<Request> requests) {
        List<Response> out = new List<Response>();
        for (Request req : requests) {
            Response r = new Response();
            r.taskResultJson = JSON.serialize(
                ShsrEvidenceService.createConfirmedFollowUpTask(
                    req != null ? req.caseId : null,
                    req != null ? req.subject : null,
                    req != null ? req.description : null,
                    req != null ? req.activityDateIso : null,
                    req != null ? req.idempotencyKey : null,
                    req != null && req.confirmed == true
                )
            );
            out.add(r);
        }
        return out;
    }
}
