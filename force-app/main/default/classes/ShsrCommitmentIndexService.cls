/**
 * Refreshable Commitment Index and Deterministic End-of-Shift Review Engine
 * for Team Leads ("Service Handoff and Shift Review").
 *
 * - Resolves "today" and shift end using Shift_Review_Config__mdt (explicit timezone + shift end hour).
 * - Enforces the signed-in user's actual record & field access (`with sharing` + `AccessLevel.USER_MODE`).
 *   A job title typed into chat NEVER widens access.
 * - Excludes Fulfilled and Superseded commitments; applies revised deadlines when superseded.
 * - Ranks deterministically by explainable factors (Overdue, Due Before Shift End, Transferred, Priority)
 *   so follow-ups like "Why is the second one on this list?" resolve stably.
 */
public with sharing class ShsrCommitmentIndexService {

    public class ShiftReviewReport {
        @AuraEnabled public String timezoneSid;
        @AuraEnabled public String asOfLabel;
        @AuraEnabled public String asOfIso;
        @AuraEnabled public String shiftEndLabel;
        @AuraEnabled public String shiftEndIso;
        @AuraEnabled public String searchedScope;
        @AuraEnabled public Integer candidateLimit;
        @AuraEnabled public Integer totalEvaluated;
        @AuraEnabled public Boolean resultsComplete;
        @AuraEnabled public String refreshPolicyNote;
        @AuraEnabled public String errorMessage;
        @AuraEnabled public List<RankedCommitment> items;

        public ShiftReviewReport() {
            this.items = new List<RankedCommitment>();
        }
    }

    public class RankedCommitment implements Comparable {
        @AuraEnabled public Integer rankPosition;
        @AuraEnabled public String commitmentId;
        @AuraEnabled public String commitmentKey;
        @AuraEnabled public String caseId;
        @AuraEnabled public String caseNumber;
        @AuraEnabled public String caseSubject;
        @AuraEnabled public String accountName;
        @AuraEnabled public String customerName;
        @AuraEnabled public String ownerName;
        @AuraEnabled public String priority;
        @AuraEnabled public Boolean isTransferred;
        @AuraEnabled public String transferTimestampLabel;
        @AuraEnabled public String speaker;
        @AuraEnabled public String promiseSummary;
        @AuraEnabled public String status;
        @AuraEnabled public String dueAtLabel;
        @AuraEnabled public String dueAtIso;
        @AuraEnabled public String originalDueAtLabel;
        @AuraEnabled public Boolean dueBeforeShiftEnd;
        @AuraEnabled public Boolean isOverdue;
        @AuraEnabled public String rankingReason;
        @AuraEnabled public Integer score;
        @AuraEnabled public String sourceType;
        @AuraEnabled public String sourceRecordId;
        @AuraEnabled public String tone;

        public Integer compareTo(Object otherObj) {
            RankedCommitment o = (RankedCommitment) otherObj;
            if (this.score != o.score) {
                return o.score - this.score; // Descending score
            }
            String aDue = this.dueAtIso != null ? this.dueAtIso : '9999';
            String bDue = o.dueAtIso != null ? o.dueAtIso : '9999';
            Integer cmp = aDue.compareTo(bDue);
            if (cmp != 0) return cmp;
            return (this.caseNumber != null ? this.caseNumber : '').compareTo(o.caseNumber != null ? o.caseNumber : '');
        }
    }

    // -------------------------------------------------------------------------
    // Refresh Index Idempotently against Live Outbound Emails & Case Status
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static Integer refreshCommitmentIndex(List<Id> caseIds) {
        String baseSoql = 'SELECT Id, Case__c, Commitment_Key__c, Status__c, Statement_Type__c, ' +
            'Due_At__c, Source_Timestamp__c, Fulfillment_Evidence_Id__c, Fulfillment_Note__c ' +
            'FROM Service_Commitment__c WHERE Statement_Type__c = \'Promise\'';
        Map<String, Object> binds = new Map<String, Object>();
        if (caseIds != null && !caseIds.isEmpty()) {
            baseSoql += ' AND Case__c IN :cids';
            binds.put('cids', caseIds);
        }
        baseSoql += ' LIMIT 50';

        List<Service_Commitment__c> rows = (List<Service_Commitment__c>) Database.queryWithBinds(
            baseSoql, binds, AccessLevel.USER_MODE
        );
        if (rows.isEmpty()) return 0;

        Set<Id> cids = new Set<Id>();
        for (Service_Commitment__c r : rows) {
            if (r.Case__c != null) cids.add(r.Case__c);
        }

        // Check live outbound EmailMessage records created AFTER the promise timestamp
        Map<Id, EmailMessage> latestTrackingByCase = new Map<Id, EmailMessage>();
        for (EmailMessage em : (List<EmailMessage>) Database.queryWithBinds(
            'SELECT Id, ParentId, Subject, TextBody, MessageDate FROM EmailMessage ' +
            'WHERE ParentId IN :cids AND Incoming = false ORDER BY MessageDate DESC LIMIT 200',
            new Map<String, Object>{ 'cids' => cids },
            AccessLevel.USER_MODE
        )) {
            if (!latestTrackingByCase.containsKey(em.ParentId) &&
                ShsrEvidenceService.isTrackingSentEvidence(em.Subject, em.TextBody)) {
                latestTrackingByCase.put(em.ParentId, em);
            }
        }

        Datetime nowDt = Datetime.now();
        List<Service_Commitment__c> toUpdate = new List<Service_Commitment__c>();
        for (Service_Commitment__c r : rows) {
            if (r.Status__c == 'Superseded') {
                r.Last_Refreshed_At__c = nowDt;
                toUpdate.add(r);
                continue;
            }
            EmailMessage fulfill = latestTrackingByCase.get(r.Case__c);
            if (fulfill != null && (r.Source_Timestamp__c == null || fulfill.MessageDate >= r.Source_Timestamp__c)) {
                r.Status__c = 'Fulfilled';
                r.Fulfillment_Evidence_Id__c = fulfill.Id;
                r.Fulfillment_Note__c = 'Fulfilled by outbound email "' + fulfill.Subject + '" (' + fulfill.MessageDate.format('MMM d, h:mm a z') + ').';
            } else if (r.Status__c != 'Fulfilled' && r.Due_At__c != null && r.Due_At__c < nowDt) {
                r.Status__c = 'At Risk';
            }
            r.Last_Refreshed_At__c = nowDt;
            toUpdate.add(r);
        }

        if (!toUpdate.isEmpty()) {
            Database.update(toUpdate, AccessLevel.USER_MODE);
        }
        return toUpdate.size();
    }

    // -------------------------------------------------------------------------
    // Deterministic End-of-Shift Commitment Review
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static ShiftReviewReport runShiftReview(String scopeFilter, Boolean refreshFirst) {
        ShiftReviewReport rep = new ShiftReviewReport();
        try {
            if (refreshFirst == true) {
                refreshCommitmentIndex(null);
            }

            Shift_Review_Config__mdt cfg = getConfig();
            String tzSid = (cfg != null && String.isNotBlank(cfg.Timezone_Sid__c)) ? cfg.Timezone_Sid__c : 'America/New_York';
            Integer shiftEndHour = (cfg != null && cfg.Shift_End_Hour__c != null) ? Integer.valueOf(cfg.Shift_End_Hour__c) : 17;
            Integer maxCand = (cfg != null && cfg.Max_Candidate_Cases__c != null) ? Integer.valueOf(cfg.Max_Candidate_Cases__c) : 50;

            Datetime nowDt = resolveClock(cfg);
            TimeZone tz = TimeZone.getTimeZone(tzSid);

            // Compute today's shift end in the configured timezone deterministically
            String localDateStr = nowDt.format('yyyy-MM-dd', tzSid);
            List<String> dp = localDateStr.split('-');
            Datetime shiftEndUtcGuess = Datetime.newInstanceGmt(
                Integer.valueOf(dp[0]), Integer.valueOf(dp[1]), Integer.valueOf(dp[2]), shiftEndHour, 0, 0
            );
            Integer offsetMs = tz.getOffset(shiftEndUtcGuess);
            Datetime shiftEndDt = Datetime.newInstance(shiftEndUtcGuess.getTime() - offsetMs);

            rep.timezoneSid = tzSid;
            rep.asOfIso = nowDt.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            rep.asOfLabel = nowDt.format('MMM d, yyyy h:mm a z', tzSid);
            rep.shiftEndIso = shiftEndDt.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            rep.shiftEndLabel = shiftEndDt.format('MMM d, yyyy h:mm a z', tzSid);
            rep.candidateLimit = maxCand;

            String normScope = String.isNotBlank(scopeFilter) ? scopeFilter.trim().toUpperCase() : 'DUE_BEFORE_SHIFT_END';
            rep.searchedScope = 'Accessible open Case commitments (USER_MODE, scope=' + normScope + ', bounded to ' + maxCand + ' candidates)';
            rep.refreshPolicyNote = 'Backed by refreshable Service_Commitment__c index keyed by Commitment_Key__c; repeated refreshes update fulfillment/superseding status idempotently without duplicating rows.';

            List<Service_Commitment__c> candidates = (List<Service_Commitment__c>) Database.queryWithBinds(
                'SELECT Id, Commitment_Key__c, Case__c, Case__r.CaseNumber, Case__r.Subject, Case__r.Priority, ' +
                'Case__r.Status, Case__r.Owner.Name, Account__r.Name, Contact__r.Name, ' +
                'Speaker__c, Recipient__c, Promise_Summary__c, Statement_Type__c, Status__c, ' +
                'Due_At__c, Original_Due_At__c, Source_Type__c, Source_Record_Id__c ' +
                'FROM Service_Commitment__c ' +
                'WHERE Statement_Type__c = \'Promise\' AND Status__c IN (\'Open\', \'At Risk\', \'Unverified\') ' +
                'ORDER BY Due_At__c ASC LIMIT ' + (maxCand + 1),
                new Map<String, Object>(),
                AccessLevel.USER_MODE
            );

            rep.resultsComplete = candidates.size() <= maxCand;
            if (candidates.size() > maxCand) {
                candidates.remove(maxCand);
            }
            rep.totalEvaluated = candidates.size();

            Set<Id> cids = new Set<Id>();
            for (Service_Commitment__c sc : candidates) {
                if (sc.Case__c != null) cids.add(sc.Case__c);
            }

            // Verified transfer check via CaseHistory (Field = 'Owner')
            Map<Id, Datetime> transferByCase = new Map<Id, Datetime>();
            if (!cids.isEmpty()) {
                for (CaseHistory ch : (List<CaseHistory>) Database.queryWithBinds(
                    'SELECT CaseId, CreatedDate FROM CaseHistory WHERE CaseId IN :cids AND Field = \'Owner\' ORDER BY CreatedDate DESC LIMIT 200',
                    new Map<String, Object>{ 'cids' => cids },
                    AccessLevel.USER_MODE
                )) {
                    if (!transferByCase.containsKey(ch.CaseId)) {
                        transferByCase.put(ch.CaseId, ch.CreatedDate);
                    }
                }
            }

            for (Service_Commitment__c sc : candidates) {
                Boolean isTransferred = transferByCase.containsKey(sc.Case__c);
                Boolean dueBeforeEnd = (sc.Due_At__c != null && sc.Due_At__c <= shiftEndDt);
                Boolean isOverdue = (sc.Due_At__c != null && sc.Due_At__c < nowDt);

                if (normScope == 'TRANSFERRED_ONLY' && !isTransferred) continue;
                if (normScope == 'DUE_BEFORE_SHIFT_END' && !dueBeforeEnd) continue;
                if (normScope == 'TRANSFERRED_BEFORE_SHIFT_END' && (!isTransferred || !dueBeforeEnd)) continue;

                RankedCommitment rc = new RankedCommitment();
                rc.commitmentId = sc.Id;
                rc.commitmentKey = sc.Commitment_Key__c;
                rc.caseId = sc.Case__c;
                rc.caseNumber = sc.Case__r != null ? sc.Case__r.CaseNumber : '';
                rc.caseSubject = sc.Case__r != null ? sc.Case__r.Subject : '';
                rc.accountName = sc.Account__r != null ? sc.Account__r.Name : '';
                rc.customerName = sc.Contact__r != null ? sc.Contact__r.Name : '';
                rc.ownerName = (sc.Case__r != null && sc.Case__r.Owner != null) ? sc.Case__r.Owner.Name : '';
                rc.priority = sc.Case__r != null ? sc.Case__r.Priority : 'Medium';
                rc.isTransferred = isTransferred;
                rc.transferTimestampLabel = isTransferred ? transferByCase.get(sc.Case__c).format('MMM d, h:mm a z', tzSid) : 'Not transferred';
                rc.speaker = sc.Speaker__c;
                rc.promiseSummary = sc.Promise_Summary__c;
                rc.status = sc.Status__c;
                rc.dueAtIso = sc.Due_At__c != null ? sc.Due_At__c.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'') : null;
                rc.dueAtLabel = sc.Due_At__c != null ? sc.Due_At__c.format('MMM d, h:mm a z', tzSid) : 'Unscheduled';
                rc.originalDueAtLabel = sc.Original_Due_At__c != null ? sc.Original_Due_At__c.format('MMM d, h:mm a z', tzSid) : null;
                rc.dueBeforeShiftEnd = dueBeforeEnd;
                rc.isOverdue = isOverdue;
                rc.sourceType = sc.Source_Type__c;
                rc.sourceRecordId = sc.Source_Record_Id__c;

                Integer score = 0;
                List<String> reasons = new List<String>();
                if (isOverdue) {
                    score += 100;
                    reasons.add('Overdue past commitment deadline (' + rc.dueAtLabel + ')');
                } else if (dueBeforeEnd) {
                    score += 60;
                    reasons.add('Due before shift end (' + rep.shiftEndLabel + ')');
                } else {
                    score += 15;
                    reasons.add('Scheduled after current shift (' + rc.dueAtLabel + ')');
                }
                if (isTransferred) {
                    score += 30;
                    reasons.add('Transferred case (' + rc.transferTimestampLabel + ')');
                }
                if (rc.priority == 'High' || rc.priority == 'Critical') {
                    score += 20;
                    reasons.add(rc.priority + ' priority');
                }
                if (String.isNotBlank(rc.originalDueAtLabel)) {
                    reasons.add('Revised deadline supersedes ' + rc.originalDueAtLabel);
                }

                rc.score = score;
                rc.rankingReason = String.join(reasons, ' • ');
                rc.tone = isOverdue ? 'rose' : (dueBeforeEnd ? 'amber' : 'sky');
                rep.items.add(rc);
            }

            rep.items.sort();
            for (Integer i = 0; i < rep.items.size(); i++) {
                rep.items[i].rankPosition = i + 1;
            }
        } catch (Exception ex) {
            rep.errorMessage = 'Shift review error: ' + ex.getMessage();
        }
        return rep;
    }

    private static Shift_Review_Config__mdt getConfig() {
        Map<String, Shift_Review_Config__mdt> allCfg = Shift_Review_Config__mdt.getAll();
        if (allCfg.containsKey('Default_Shift_EST')) {
            return allCfg.get('Default_Shift_EST');
        }
        return allCfg.isEmpty() ? null : allCfg.values()[0];
    }

    private static Datetime resolveClock(Shift_Review_Config__mdt cfg) {
        if (cfg != null && String.isNotBlank(cfg.Demo_Clock_Iso__c)) {
            try {
                return (Datetime) JSON.deserialize('"' + cfg.Demo_Clock_Iso__c.trim() + '"', Datetime.class);
            } catch (Exception ignore) {}
        }
        return Datetime.now();
    }
}
