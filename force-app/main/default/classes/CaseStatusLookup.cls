/**
 * Case 3 (Apex action) for the Servicing Agent POC.
 *
 * A deterministic, invocable lookup that an Agentforce agent action (or a Flow)
 * can call. The answer comes from the Case record, never from an LLM, so the
 * agent can quote it as fact.
 *
 * Inputs and outputs are wrapped in @InvocableVariable classes so they map
 * cleanly to an agent action's inputs/outputs.
 */
public with sharing class CaseStatusLookup {

    public class Request {
        @InvocableVariable(label='Case Number' description='The customer-facing case number, e.g. 00001001' required=true)
        public String caseNumber;
    }

    public class Response {
        @InvocableVariable(label='Found')
        public Boolean found;

        @InvocableVariable(label='Status')
        public String status;

        @InvocableVariable(label='Priority')
        public String priority;

        @InvocableVariable(label='Subject')
        public String subject;

        @InvocableVariable(label='Last Modified')
        public String lastModified;

        @InvocableVariable(label='Message for Customer')
        public String message;
    }

    @InvocableMethod(
        label='Lookup Case Status'
        description='Returns the current status of a support case by case number. Deterministic: reads the Case record.'
        category='Servicing'
    )
    public static List<Response> lookup(List<Request> requests) {
        // Collect the normalized case numbers so we can answer a bulk call with one query.
        Set<String> numbers = new Set<String>();
        for (Request r : requests) {
            if (String.isNotBlank(r.caseNumber)) {
                numbers.add(normalize(r.caseNumber));
            }
        }

        Map<String, Case> byNumber = new Map<String, Case>();
        if (!numbers.isEmpty()) {
            for (Case c : [
                SELECT CaseNumber, Status, Priority, Subject, LastModifiedDate
                FROM Case
                WHERE CaseNumber IN :numbers
                WITH USER_MODE
            ]) {
                byNumber.put(c.CaseNumber, c);
            }
        }

        List<Response> responses = new List<Response>();
        for (Request r : requests) {
            responses.add(buildResponse(r, byNumber));
        }
        return responses;
    }

    private static Response buildResponse(Request r, Map<String, Case> byNumber) {
        Response out = new Response();
        String key = String.isBlank(r.caseNumber) ? null : normalize(r.caseNumber);
        Case c = (key == null) ? null : byNumber.get(key);

        if (c == null) {
            out.found = false;
            out.message = 'I could not find a case with number ' + (r.caseNumber ?? '(blank)') +
                '. Please check the number, or I can help you open a new case.';
            return out;
        }

        out.found = true;
        out.status = c.Status;
        out.priority = c.Priority;
        out.subject = c.Subject;
        out.lastModified = c.LastModifiedDate.format('MMM d, yyyy h:mm a');
        out.message = 'Case ' + c.CaseNumber + ' (' + c.Subject + ') is currently "' + c.Status +
            '" with ' + c.Priority + ' priority. Last updated ' + out.lastModified + '.';
        return out;
    }

    /**
     * Case numbers are 8-digit auto-numbers that customers often type without
     * leading zeros (e.g. "1001"). Pad them so the lookup matches.
     */
    public static String normalize(String raw) {
        String digits = raw.replaceAll('[^0-9]', '');
        if (String.isBlank(digits)) {
            return raw.trim();
        }
        while (digits.length() < 8) {
            digits = '0' + digits;
        }
        return digits;
    }
}
