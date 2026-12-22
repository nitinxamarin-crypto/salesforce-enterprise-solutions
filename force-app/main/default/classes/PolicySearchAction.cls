/**
 * Grounded Policy & Product Guidance Action (RAG Retrieval Pattern + Conflict Guardrail).
 *
 * Searches active Policy_Document__c records with metadata filters (product, region)
 * and returns ranked matches with mandatory citations.
 * When simulateConflict=true, checks inactive/deprecated versions of the same Policy_Code__c
 * to demonstrate why RAG indexes must filter retired versions (e.g. POL-REFUND-001 v1 vs v2).
 */
public with sharing class PolicySearchAction {

    public class Request {
        @InvocableVariable(label='Question' description='Customer question about policy or product' required=true)
        public String question;

        @InvocableVariable(label='Product Filter' description='Optional product metadata filter, e.g. Enterprise, Standard')
        public String product;

        @InvocableVariable(label='Region Filter' description='Optional region metadata filter, e.g. US, EU, Global')
        public String region;

        @InvocableVariable(label='Simulate Policy Conflict' description='Demo flag: include deprecated policy versions to trigger conflict guardrail')
        public Boolean simulateConflict;
    }

    public class Response {
        @InvocableVariable(label='Found')
        public Boolean found;

        @InvocableVariable(label='Conflict Detected')
        public Boolean conflictDetected;

        @InvocableVariable(label='Citation')
        public String citation;

        @InvocableVariable(label='Answer')
        public String answer;

        @InvocableVariable(label='Matched Policy Number')
        public String policyNumber;

        @InvocableVariable(label='Match Score')
        public Integer matchScore;
    }

    private static final Set<String> STOP_WORDS = new Set<String>{
        'what', 'is', 'the', 'for', 'your', 'our', 'how', 'do', 'i', 'a', 'an',
        'to', 'of', 'in', 'on', 'with', 'about', 'can', 'you', 'me', 'tell', 'my', 'are'
    };

    @InvocableMethod(
        label='Search Policy Knowledge'
        description='Retrieves active policy documents with metadata filtering, conflict detection, and mandatory source citations.'
        category='Servicing'
    )
    public static List<Response> search(List<Request> requests) {
        List<Policy_Document__c> allPolicies = [
            SELECT Name, Title__c, Policy_Code__c, Version__c, Is_Active__c,
                   Category__c, Product__c, Region__c, Effective_Date__c, Body__c
            FROM Policy_Document__c
            WITH USER_MODE
            ORDER BY Effective_Date__c DESC NULLS LAST
            LIMIT 100
        ];

        List<Policy_Document__c> activeOnly = new List<Policy_Document__c>();
        for (Policy_Document__c p : allPolicies) {
            if (p.Is_Active__c) {
                activeOnly.add(p);
            }
        }

        List<Response> results = new List<Response>();
        for (Request req : requests) {
            results.add(findBestMatch(req, req.simulateConflict == true ? allPolicies : activeOnly));
        }
        return results;
    }

    private static Response findBestMatch(Request req, List<Policy_Document__c> policies) {
        Response res = new Response();
        res.found = false;
        res.conflictDetected = false;
        res.matchScore = 0;

        Set<String> tokens = tokenize(req.question);
        if (tokens.isEmpty() || policies.isEmpty()) {
            res.answer = 'I could not find an approved policy document matching that question. I can connect you with a specialist to confirm.';
            return res;
        }

        Policy_Document__c best = null;
        Integer bestScore = 0;
        Map<String, List<Policy_Document__c>> matchedByCode = new Map<String, List<Policy_Document__c>>();

        for (Policy_Document__c doc : policies) {
            if (String.isNotBlank(req.region) && String.isNotBlank(doc.Region__c)
                && !doc.Region__c.equalsIgnoreCase('Global')
                && !doc.Region__c.equalsIgnoreCase(req.region)) {
                continue;
            }
            if (String.isNotBlank(req.product) && String.isNotBlank(doc.Product__c)
                && !doc.Product__c.equalsIgnoreCase('All')
                && !doc.Product__c.equalsIgnoreCase(req.product)) {
                continue;
            }

            Integer score = scoreDoc(tokens, doc);
            if (score > 0 && String.isNotBlank(doc.Policy_Code__c)) {
                if (!matchedByCode.containsKey(doc.Policy_Code__c)) {
                    matchedByCode.put(doc.Policy_Code__c, new List<Policy_Document__c>());
                }
                matchedByCode.get(doc.Policy_Code__c).add(doc);
            }
            if (score > bestScore) {
                bestScore = score;
                best = doc;
            }
        }

        if (best == null || bestScore == 0) {
            res.answer = 'I did not find an active policy covering "' + req.question +
                '". Rather than guess, I can escalate this to a specialist for an authoritative answer.';
            return res;
        }

        // Policy Conflict Detection: if multiple versions of the same Policy_Code__c surfaced
        if (req.simulateConflict == true && String.isNotBlank(best.Policy_Code__c)
            && matchedByCode.containsKey(best.Policy_Code__c)
            && matchedByCode.get(best.Policy_Code__c).size() > 1) {
            List<String> versions = new List<String>();
            for (Policy_Document__c v : matchedByCode.get(best.Policy_Code__c)) {
                versions.add((v.Version__c ?? 'v?') + ' (' + (v.Is_Active__c ? 'Active' : 'Deprecated') + ': ' + v.Title__c + ')');
            }
            res.found = false;
            res.conflictDetected = true;
            res.policyNumber = best.Policy_Code__c;
            res.matchScore = bestScore;
            res.citation = 'CONFLICT: ' + best.Policy_Code__c + ' [' + String.join(versions, ' vs. ') + ']';
            res.answer =
                '⚠ Policy Conflict Guardrail Triggered: The knowledge index returned conflicting versions of ' +
                best.Policy_Code__c + ':\n• ' + String.join(versions, '\n• ') +
                '\nRather than risk quoting an outdated cap, I am refusing to guess and can escalate to a Billing Specialist. ' +
                '(Fix in production: enforce metadata filter `Is_Active__c = true` in Data Cloud Search Index.)';
            return res;
        }

        String effDate = best.Effective_Date__c != null ? String.valueOf(best.Effective_Date__c) : 'Current';
        String codeTag = String.isNotBlank(best.Policy_Code__c)
            ? best.Policy_Code__c + ' ' + (best.Version__c ?? '') + ' / ' + best.Name
            : best.Name;

        res.found = true;
        res.policyNumber = best.Name;
        res.matchScore = bestScore;
        res.citation = codeTag + ' — ' + best.Title__c + ' (Effective ' + effDate + ', ' +
            (best.Region__c ?? 'Global') + ')';
        res.answer = best.Body__c + '\n\nSource: [' + res.citation + ']';
        return res;
    }

    private static Integer scoreDoc(Set<String> tokens, Policy_Document__c doc) {
        String title = (doc.Title__c ?? '').toLowerCase();
        String category = (doc.Category__c ?? '').toLowerCase();
        String product = (doc.Product__c ?? '').toLowerCase();
        String body = (doc.Body__c ?? '').toLowerCase();

        Integer score = 0;
        for (String t : tokens) {
            if (title.contains(t)) score += 5;
            if (category.contains(t) || product.contains(t)) score += 3;
            if (body.contains(t)) score += 2;
        }
        return score;
    }

    private static Set<String> tokenize(String text) {
        Set<String> tokens = new Set<String>();
        if (String.isBlank(text)) return tokens;
        for (String raw : text.toLowerCase().replaceAll('[^a-z0-9\\s]', ' ').split('\\s+')) {
            if (raw.length() >= 3 && !STOP_WORDS.contains(raw)) {
                tokens.add(raw);
            }
        }
        return tokens;
    }
}
