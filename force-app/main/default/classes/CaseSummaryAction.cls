/**
 * Case History & Activity Summary Action (Prompt Template / Grounded Generation Pattern).
 *
 * Collects a Case, its Account, and recent CaseComments, masks PII (emails/phones)
 * to mirror the Einstein Trust Layer masking pattern, and produces both:
 *  - a customer-ready status summary
 *  - an internal handoff brief for human agents
 *
 * In an Agentforce-licensed org, this feeds a Flex Prompt Template for natural
 * language synthesis while keeping grounding & PII masking deterministic.
 */
public with sharing class CaseSummaryAction {

    public class Request {
        @InvocableVariable(label='Case Number' description='Case number to summarize, e.g. 00001001' required=true)
        public String caseNumber;

        @InvocableVariable(label='Mask PII' description='When true, masks emails and phone numbers like Einstein Trust Layer')
        public Boolean maskPii;
    }

    public class Response {
        @InvocableVariable(label='Found')
        public Boolean found;

        @InvocableVariable(label='Customer Summary')
        public String customerSummary;

        @InvocableVariable(label='Internal Handoff Brief')
        public String internalBrief;

        @InvocableVariable(label='Comment Count')
        public Integer commentCount;

        @InvocableVariable(label='PII Masked')
        public Boolean piiMasked;
    }

    @InvocableMethod(
        label='Summarize Case History'
        description='Synthesizes Case details and recent comments into a customer update with optional PII masking.'
        category='Servicing'
    )
    public static List<Response> summarize(List<Request> requests) {
        Set<String> numbers = new Set<String>();
        for (Request r : requests) {
            if (String.isNotBlank(r.caseNumber)) {
                numbers.add(CaseStatusLookup.normalize(r.caseNumber));
            }
        }

        Map<String, Case> byNumber = new Map<String, Case>();
        if (!numbers.isEmpty()) {
            for (Case c : [
                SELECT Id, CaseNumber, Subject, Status, Priority, Description,
                       Account.Name, Contact.Name, LastModifiedDate,
                       (SELECT CommentBody, CreatedDate, IsPublished
                        FROM CaseComments
                        ORDER BY CreatedDate DESC
                        LIMIT 5)
                FROM Case
                WHERE CaseNumber IN :numbers
                WITH USER_MODE
            ]) {
                byNumber.put(c.CaseNumber, c);
            }
        }

        List<Response> out = new List<Response>();
        for (Request r : requests) {
            out.add(buildSummary(r, byNumber));
        }
        return out;
    }

    private static Response buildSummary(Request r, Map<String, Case> byNumber) {
        Response res = new Response();
        Boolean shouldMask = (r.maskPii == null) ? true : r.maskPii;
        res.piiMasked = shouldMask;

        String key = String.isBlank(r.caseNumber) ? null : CaseStatusLookup.normalize(r.caseNumber);
        Case c = (key == null) ? null : byNumber.get(key);

        if (c == null) {
            res.found = false;
            res.commentCount = 0;
            res.customerSummary = 'I could not locate case ' + (r.caseNumber ?? '(blank)') + ' to summarize.';
            return res;
        }

        res.found = true;
        List<CaseComment> comments = c.CaseComments != null ? c.CaseComments : new List<CaseComment>();
        res.commentCount = comments.size();

        String latestNote = comments.isEmpty()
            ? (String.isNotBlank(c.Description) ? c.Description : 'No activity notes recorded yet.')
            : comments[0].CommentBody;

        if (shouldMask) {
            latestNote = maskSensitiveData(latestNote);
        }

        String acctName = (c.Account != null) ? c.Account.Name : 'Your Account';
        res.customerSummary =
            'Here is the latest summary for Case ' + c.CaseNumber + ' (' + c.Subject + '):\n' +
            '• Current Status: ' + c.Status + ' (' + c.Priority + ' Priority)\n' +
            '• Account: ' + acctName + '\n' +
            '• Latest Update: ' + latestNote + '\n' +
            '• Activity Notes Reviewed: ' + comments.size() +
            (shouldMask ? ' (PII masked via Trust Layer pattern)' : '');

        List<String> timeline = new List<String>();
        for (CaseComment cc : comments) {
            String body = shouldMask ? maskSensitiveData(cc.CommentBody) : cc.CommentBody;
            timeline.add('[' + cc.CreatedDate.format('MMM d h:mm a') + '] ' + body);
        }
        res.internalBrief =
            'HANDOFF BRIEF — Case ' + c.CaseNumber + ' | ' + acctName + ' | Status: ' + c.Status +
            ' | Priority: ' + c.Priority + '\nTimeline:\n' +
            (timeline.isEmpty() ? '- No prior comments' : '- ' + String.join(timeline, '\n- '));

        return res;
    }

    @TestVisible
    private static String maskSensitiveData(String input) {
        if (String.isBlank(input)) {
            return '';
        }
        // Mask email addresses and US-style phone numbers
        String masked = input.replaceAll('[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}', '[EMAIL_MASKED]');
        masked = masked.replaceAll('\\b\\d{3}[-.\\s]?\\d{3}[-.\\s]?\\d{4}\\b', '[PHONE_MASKED]');
        return masked;
    }
}
