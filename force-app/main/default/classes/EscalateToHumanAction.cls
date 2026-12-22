/**
 * Escalation Guardrail Action (Warm Handoff Pattern).
 *
 * When a customer requests a human, expresses high frustration, or raises a
 * regulated/dispute issue, the agent must NOT guess or loop. This action:
 *  1. Escalates the referenced Case (or creates a High-priority Case if none exists)
 *  2. Attaches an internal CaseComment with full conversation context so the
 *     human agent has zero cold-transfer friction (protects AHT & CSAT).
 */
public with sharing class EscalateToHumanAction {

    public class Request {
        @InvocableVariable(label='Case Number' description='Optional existing case number to escalate')
        public String caseNumber;

        @InvocableVariable(label='Escalation Reason' description='Why the conversation is being escalated' required=true)
        public String reason;

        @InvocableVariable(label='Conversation Summary' description='Context passed to the human specialist')
        public String conversationSummary;
    }

    public class Response {
        @InvocableVariable(label='Escalated Case Number')
        public String escalatedCaseNumber;

        @InvocableVariable(label='Case Id')
        public Id caseId;

        @InvocableVariable(label='Queue Assigned')
        public String queueAssigned;

        @InvocableVariable(label='Customer Message')
        public String customerMessage;
    }

    @InvocableMethod(
        label='Escalate to Human Specialist'
        description='Performs a warm handoff to a human specialist with full context logged on the Case.'
        category='Servicing'
    )
    public static List<Response> escalate(List<Request> requests) {
        Set<String> numbers = new Set<String>();
        for (Request r : requests) {
            if (String.isNotBlank(r.caseNumber)) {
                numbers.add(CaseStatusLookup.normalize(r.caseNumber));
            }
        }

        Map<String, Case> existing = new Map<String, Case>();
        if (!numbers.isEmpty()) {
            for (Case c : [
                SELECT Id, CaseNumber, Status, Priority, Subject
                FROM Case
                WHERE CaseNumber IN :numbers
                WITH USER_MODE
            ]) {
                existing.put(c.CaseNumber, c);
            }
        }

        List<Case> toUpdate = new List<Case>();
        List<Case> toInsert = new List<Case>();
        Map<Integer, Case> indexToCase = new Map<Integer, Case>();

        for (Integer i = 0; i < requests.size(); i++) {
            Request r = requests[i];
            String key = String.isBlank(r.caseNumber) ? null : CaseStatusLookup.normalize(r.caseNumber);
            Case c = (key != null) ? existing.get(key) : null;

            if (c != null) {
                c.Priority = 'High';
                c.Status = 'Escalated';
                toUpdate.add(c);
                indexToCase.put(i, c);
            } else {
                Case created = new Case(
                    Subject = 'Agent Escalation: ' + (String.isNotBlank(r.reason) ? r.reason.abbreviate(80) : 'Customer Request'),
                    Status = 'Escalated',
                    Priority = 'High',
                    Origin = 'Web',
                    Description = r.conversationSummary
                );
                toInsert.add(created);
                indexToCase.put(i, created);
            }
        }

        if (!toUpdate.isEmpty()) {
            update as user toUpdate;
        }
        if (!toInsert.isEmpty()) {
            insert as user toInsert;
            Map<Id, Case> requeried = new Map<Id, Case>([
                SELECT Id, CaseNumber FROM Case WHERE Id IN :toInsert WITH USER_MODE
            ]);
            for (Integer idx : indexToCase.keySet()) {
                Case c = indexToCase.get(idx);
                if (requeried.containsKey(c.Id)) {
                    indexToCase.put(idx, requeried.get(c.Id));
                }
            }
        }

        List<CaseComment> handoffNotes = new List<CaseComment>();
        List<Response> responses = new List<Response>();

        for (Integer i = 0; i < requests.size(); i++) {
            Request r = requests[i];
            Case c = indexToCase.get(i);

            handoffNotes.add(new CaseComment(
                ParentId = c.Id,
                IsPublished = false,
                CommentBody = '[AGENT WARM HANDOFF]\nReason: ' + r.reason +
                    '\nSummary: ' + (r.conversationSummary ?? 'Customer requested live specialist.')
            ));

            Response res = new Response();
            res.caseId = c.Id;
            res.escalatedCaseNumber = c.CaseNumber;
            res.queueAssigned = 'Tier-2 Servicing & Disputes Queue';
            res.customerMessage =
                'I am connecting you with a specialist in our ' + res.queueAssigned +
                '. I have attached our conversation summary to Case ' + c.CaseNumber +
                ' so you will not have to repeat yourself.';
            responses.add(res);
        }

        if (!handoffNotes.isEmpty()) {
            insert as user handoffNotes;
        }

        return responses;
    }
}
