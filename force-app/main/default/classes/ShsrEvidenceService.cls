/**
 * Core record-grounded evidence, handoff brief, carrier verification, policy lookup,
 * draft generation, and idempotent follow-up Task service for "Service Handoff and Shift Review".
 *
 * Strictly enforces sharing (`with sharing`) and `AccessLevel.USER_MODE` on every query/DML.
 * Never copies live carrier status into Salesforce Case records and never uses LastModifiedDate
 * as a substitute for a verified ownership transfer timestamp.
 */
public with sharing class ShsrEvidenceService {

    public class HandoffBrief {
        @AuraEnabled public String recordId;
        @AuraEnabled public String objectApiName;
        @AuraEnabled public String recordTitle;
        @AuraEnabled public String recordNumber;
        @AuraEnabled public String status;
        @AuraEnabled public String priority;
        @AuraEnabled public String currentOwnerName;
        @AuraEnabled public String accountId;
        @AuraEnabled public String accountName;
        @AuraEnabled public String contactName;
        @AuraEnabled public String customerRequest;
        @AuraEnabled public String unresolvedIssue;
        @AuraEnabled public String lastMeaningfulInteraction;
        @AuraEnabled public String lastInteractionSourceId;
        @AuraEnabled public Boolean hasVerifiedTransferHistory;
        @AuraEnabled public String transferTimestampIso;
        @AuraEnabled public String transferDisplayLabel;
        @AuraEnabled public String transferBoundaryExplanation;
        @AuraEnabled public String previousOwnerLabel;
        @AuraEnabled public String newOwnerLabel;
        @AuraEnabled public Boolean hasOutboundTrackingEmail;
        @AuraEnabled public String outboundEvidenceNote;
        @AuraEnabled public String nextCommitmentSummary;
        @AuraEnabled public String asOfIso;
        @AuraEnabled public String errorMessage;
        @AuraEnabled public List<EvidenceItem> changesSinceHandoff;
        @AuraEnabled public List<EvidenceItem> evidenceTimeline;
        @AuraEnabled public List<CommitmentSummary> commitments;
        @AuraEnabled public List<FulfillmentRef> fulfillmentRefs;
        @AuraEnabled public List<MissingFactSuggestion> whereElseToLook;
        @AuraEnabled public List<AccountCaseRow> accountOpenCases;

        public HandoffBrief() {
            this.changesSinceHandoff = new List<EvidenceItem>();
            this.evidenceTimeline = new List<EvidenceItem>();
            this.commitments = new List<CommitmentSummary>();
            this.fulfillmentRefs = new List<FulfillmentRef>();
            this.whereElseToLook = new List<MissingFactSuggestion>();
            this.accountOpenCases = new List<AccountCaseRow>();
        }
    }

    public class EvidenceItem {
        @AuraEnabled public String sourceId;
        @AuraEnabled public String sourceType; // EmailMessage, CaseComment, CaseHistory, Task, Order, ReturnOrder
        @AuraEnabled public String direction;  // Inbound, Outbound, Internal, System
        @AuraEnabled public String timestampIso;
        @AuraEnabled public String displayDate;
        @AuraEnabled public String actor;
        @AuraEnabled public String headline;
        @AuraEnabled public String excerpt;
        @AuraEnabled public Boolean isInternalOnly;
        @AuraEnabled public Boolean isAfterTransfer;
        @AuraEnabled public String tone;
    }

    public class CommitmentSummary {
        @AuraEnabled public String id;
        @AuraEnabled public String commitmentKey;
        @AuraEnabled public String caseId;
        @AuraEnabled public String caseNumber;
        @AuraEnabled public String speaker;
        @AuraEnabled public String recipient;
        @AuraEnabled public String promiseSummary;
        @AuraEnabled public String statementType;
        @AuraEnabled public String status;
        @AuraEnabled public String dueAtIso;
        @AuraEnabled public String dueAtLabel;
        @AuraEnabled public String originalDueAtLabel;
        @AuraEnabled public String sourceType;
        @AuraEnabled public String sourceRecordId;
        @AuraEnabled public String fulfillmentEvidenceId;
        @AuraEnabled public String fulfillmentNote;
        @AuraEnabled public String supersedingSourceId;
        @AuraEnabled public String tone;
    }

    public class FulfillmentRef {
        @AuraEnabled public String recordId;
        @AuraEnabled public String entityType; // Order or ReturnOrder
        @AuraEnabled public String publicRef;
        @AuraEnabled public String carrierLookupKey; // Order.PoNumber (synthetic fixture reference)
        @AuraEnabled public String status;
        @AuraEnabled public String description;
        @AuraEnabled public String referenceOriginNote;
    }

    public class MissingFactSuggestion {
        @AuraEnabled public String missingFact;
        @AuraEnabled public String suggestedSource;
        @AuraEnabled public String actionCode; // CHECK_CARRIER, CHECK_POLICY, REVIEW_COMMITMENTS
        @AuraEnabled public String actionLabel;
    }

    public class AccountCaseRow {
        @AuraEnabled public String caseId;
        @AuraEnabled public String caseNumber;
        @AuraEnabled public String subject;
        @AuraEnabled public String status;
        @AuraEnabled public String priority;
        @AuraEnabled public String ownerName;
        @AuraEnabled public Integer openCommitmentCount;
    }

    public class PolicyGuidanceItem {
        @AuraEnabled public String recordId;
        @AuraEnabled public String policyCode;
        @AuraEnabled public String title;
        @AuraEnabled public String category;
        @AuraEnabled public String version;
        @AuraEnabled public String effectiveDate;
        @AuraEnabled public String excerpt;
        @AuraEnabled public String sourceClassification; // "Approved Policy Guidance (distinct from live transaction facts)"
    }

    public class DraftResponse {
        @AuraEnabled public String draftType; // CUSTOMER_REPLY or INTERNAL_HANDOFF
        @AuraEnabled public String subject;
        @AuraEnabled public String body;
        @AuraEnabled public Boolean isDraftOnly;
        @AuraEnabled public Boolean emailSent;
        @AuraEnabled public List<String> guardrailsApplied;
        @AuraEnabled public List<String> sourceCitations;
        @AuraEnabled public String errorMessage;
    }

    public class FollowUpTaskResult {
        @AuraEnabled public Boolean success;
        @AuraEnabled public Boolean created;
        @AuraEnabled public Boolean alreadyExisted;
        @AuraEnabled public Boolean requiresConfirmation;
        @AuraEnabled public String taskId;
        @AuraEnabled public String subject;
        @AuraEnabled public String activityDate;
        @AuraEnabled public String idempotencyKey;
        @AuraEnabled public String message;
    }

    // -------------------------------------------------------------------------
    // 1. Record-Grounded Handoff Context (supports BOTH Case and Account)
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static HandoffBrief getRecordHandoffContext(String recordIdOrRef, String objectApiName) {
        HandoffBrief brief = new HandoffBrief();
        brief.asOfIso = Datetime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');

        if (String.isBlank(recordIdOrRef)) {
            brief.errorMessage = 'A Case ID, CaseNumber, or Account ID is required.';
            return brief;
        }

        try {
            String trimmed = recordIdOrRef.trim();
            String resolvedObj = objectApiName;
            Id resolvedId = null;

            if (trimmed.length() == 15 || trimmed.length() == 18) {
                try {
                    resolvedId = Id.valueOf(trimmed);
                    resolvedObj = String.valueOf(resolvedId.getSObjectType());
                } catch (Exception ignore) {
                    resolvedId = null;
                }
            }

            if (resolvedObj == 'Account') {
                return buildAccountHandoffBrief(resolvedId, brief);
            }
            return buildCaseHandoffBrief(resolvedId, trimmed, brief);
        } catch (Exception ex) {
            brief.errorMessage = 'Unable to load authorized handoff context: ' + ex.getMessage();
            return brief;
        }
    }

    private static HandoffBrief buildCaseHandoffBrief(Id caseId, String fallbackRef, HandoffBrief brief) {
        List<Case> cases;
        if (caseId != null) {
            cases = (List<Case>) Database.queryWithBinds(
                'SELECT Id, CaseNumber, Subject, Description, Status, Priority, Reason, Origin, ' +
                'CreatedDate, OwnerId, Owner.Name, AccountId, Account.Name, ContactId, Contact.Name, Contact.Email ' +
                'FROM Case WHERE Id = :cid LIMIT 1',
                new Map<String, Object>{ 'cid' => caseId },
                AccessLevel.USER_MODE
            );
        } else {
            cases = (List<Case>) Database.queryWithBinds(
                'SELECT Id, CaseNumber, Subject, Description, Status, Priority, Reason, Origin, ' +
                'CreatedDate, OwnerId, Owner.Name, AccountId, Account.Name, ContactId, Contact.Name, Contact.Email ' +
                'FROM Case WHERE CaseNumber = :cnum LIMIT 1',
                new Map<String, Object>{ 'cnum' => fallbackRef },
                AccessLevel.USER_MODE
            );
        }

        if (cases.isEmpty()) {
            brief.errorMessage = 'No authorized Case found matching "' + fallbackRef + '".';
            return brief;
        }

        Case c = cases[0];
        brief.recordId = c.Id;
        brief.objectApiName = 'Case';
        brief.recordNumber = c.CaseNumber;
        brief.recordTitle = c.Subject;
        brief.status = c.Status;
        brief.priority = c.Priority;
        brief.currentOwnerName = c.Owner != null ? c.Owner.Name : String.valueOf(c.OwnerId);
        brief.accountId = c.AccountId;
        brief.accountName = c.Account != null ? c.Account.Name : null;
        brief.contactName = c.Contact != null ? c.Contact.Name : null;
        brief.customerRequest = String.isNotBlank(c.Description) ? sanitizeUntrustedText(c.Description) : c.Subject;
        brief.unresolvedIssue = c.Status == 'Closed'
            ? 'Case is marked Closed in Salesforce; verify external fulfillment before confirming delivery.'
            : c.Subject + ' (Status: ' + c.Status + ', Priority: ' + c.Priority + ')';

        // 1) Verified Ownership Transfer Boundary from CaseHistory (NEVER LastModifiedDate!)
        Datetime transferCutoff = null;
        List<CaseHistory> ownerHist = (List<CaseHistory>) Database.queryWithBinds(
            'SELECT Id, Field, OldValue, NewValue, CreatedDate, CreatedBy.Name ' +
            'FROM CaseHistory WHERE CaseId = :cid AND Field = \'Owner\' ' +
            'ORDER BY CreatedDate DESC LIMIT 10',
            new Map<String, Object>{ 'cid' => c.Id },
            AccessLevel.USER_MODE
        );

        // Filter to meaningful transfer rows (CaseHistory creates paired ID + Name rows for Owner)
        CaseHistory verifiedTransfer = null;
        for (CaseHistory ch : ownerHist) {
            String newVal = ch.NewValue != null ? String.valueOf(ch.NewValue) : '';
            if (!newVal.startsWith('005') && !newVal.startsWith('00G') && String.isNotBlank(newVal)) {
                verifiedTransfer = ch;
                break;
            }
        }
        if (verifiedTransfer == null && !ownerHist.isEmpty()) {
            verifiedTransfer = ownerHist[0];
        }

        if (verifiedTransfer != null) {
            transferCutoff = verifiedTransfer.CreatedDate;
            brief.hasVerifiedTransferHistory = true;
            brief.transferTimestampIso = verifiedTransfer.CreatedDate.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            brief.transferDisplayLabel = verifiedTransfer.CreatedDate.format('MMM d, yyyy h:mm a z');
            brief.previousOwnerLabel = verifiedTransfer.OldValue != null ? String.valueOf(verifiedTransfer.OldValue) : 'Prior Owner';
            brief.newOwnerLabel = verifiedTransfer.NewValue != null ? String.valueOf(verifiedTransfer.NewValue) : brief.currentOwnerName;
            brief.transferBoundaryExplanation = 'Verified ownership transfer recorded in CaseHistory (Field=Owner) at ' +
                brief.transferDisplayLabel + ' (' + brief.previousOwnerLabel + ' → ' + brief.newOwnerLabel + ').';

            EvidenceItem tEv = new EvidenceItem();
            tEv.sourceId = verifiedTransfer.Id;
            tEv.sourceType = 'CaseHistory';
            tEv.direction = 'System';
            tEv.timestampIso = brief.transferTimestampIso;
            tEv.displayDate = brief.transferDisplayLabel;
            tEv.actor = verifiedTransfer.CreatedBy != null ? verifiedTransfer.CreatedBy.Name : 'Salesforce';
            tEv.headline = 'Ownership Transferred: ' + brief.previousOwnerLabel + ' → ' + brief.newOwnerLabel;
            tEv.excerpt = 'Verified CaseHistory Owner transfer boundary.';
            tEv.isInternalOnly = true;
            tEv.isAfterTransfer = false;
            tEv.tone = 'indigo';
            brief.evidenceTimeline.add(tEv);
        } else {
            // Explicitly do NOT substitute LastModifiedDate!
            transferCutoff = Datetime.now().addHours(-24);
            brief.hasVerifiedTransferHistory = false;
            brief.transferDisplayLabel = 'Unavailable (No CaseHistory Owner transfer event)';
            brief.transferBoundaryExplanation = 'No verified ownership transfer exists in CaseHistory for this case. ' +
                'LastModifiedDate is NOT substituted for a transfer event. Showing fallback activity since yesterday (last 24 hours).';
        }

        // 2) Permitted EmailMessages (Inbound vs Outbound customer communications)
        Boolean foundOutboundTracking = false;
        Datetime lastInteractionAt = null;
        List<EmailMessage> emails = (List<EmailMessage>) Database.queryWithBinds(
            'SELECT Id, Subject, TextBody, Incoming, FromName, FromAddress, ToAddress, MessageDate, Status ' +
            'FROM EmailMessage WHERE ParentId = :cid ORDER BY MessageDate DESC LIMIT 20',
            new Map<String, Object>{ 'cid' => c.Id },
            AccessLevel.USER_MODE
        );
        for (EmailMessage em : emails) {
            Datetime dt = em.MessageDate != null ? em.MessageDate : Datetime.now();
            String safeBody = sanitizeUntrustedText(em.TextBody);
            EvidenceItem ev = new EvidenceItem();
            ev.sourceId = em.Id;
            ev.sourceType = 'EmailMessage';
            ev.direction = em.Incoming ? 'Inbound' : 'Outbound';
            ev.timestampIso = dt.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            ev.displayDate = dt.format('MMM d, yyyy h:mm a z');
            ev.actor = String.isNotBlank(em.FromName) ? em.FromName : em.FromAddress;
            ev.headline = (em.Incoming ? '[Customer Email] ' : '[Outbound Rep Email] ') + (em.Subject != null ? em.Subject : '(No Subject)');
            ev.excerpt = safeBody;
            ev.isInternalOnly = false;
            ev.isAfterTransfer = (transferCutoff != null && dt > transferCutoff);
            ev.tone = em.Incoming ? 'sky' : 'emerald';
            brief.evidenceTimeline.add(ev);
            if (ev.isAfterTransfer) {
                brief.changesSinceHandoff.add(ev);
            }
            if (lastInteractionAt == null || dt > lastInteractionAt) {
                lastInteractionAt = dt;
                brief.lastMeaningfulInteraction = ev.headline + ' (' + ev.displayDate + '): ' + abbreviate(safeBody, 180);
                brief.lastInteractionSourceId = em.Id;
            }
            if (!em.Incoming && isTrackingSentEvidence(em.Subject, em.TextBody)) {
                foundOutboundTracking = true;
            }
        }

        brief.hasOutboundTrackingEmail = foundOutboundTracking;
        brief.outboundEvidenceNote = foundOutboundTracking
            ? 'Verified outbound customer email containing tracking details is present in EmailMessage records.'
            : 'No outbound tracking email was found in available Salesforce EmailMessage records. (Note: absence of an outbound email in available channels does not by itself prove nobody contacted the customer via phone or another unlogged channel.)';

        // 3) Permitted CaseComments (Internal-only notes — never included in customer replies!)
        List<CaseComment> comments = (List<CaseComment>) Database.queryWithBinds(
            'SELECT Id, CommentBody, IsPublished, CreatedDate, CreatedBy.Name ' +
            'FROM CaseComment WHERE ParentId = :cid ORDER BY CreatedDate DESC LIMIT 15',
            new Map<String, Object>{ 'cid' => c.Id },
            AccessLevel.USER_MODE
        );
        Boolean warehouseLabelNoted = false;
        for (CaseComment cc : comments) {
            String safeComment = sanitizeUntrustedText(cc.CommentBody);
            EvidenceItem ev = new EvidenceItem();
            ev.sourceId = cc.Id;
            ev.sourceType = 'CaseComment';
            ev.direction = 'Internal';
            ev.timestampIso = cc.CreatedDate.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            ev.displayDate = cc.CreatedDate.format('MMM d, yyyy h:mm a z');
            ev.actor = cc.CreatedBy != null ? cc.CreatedBy.Name : 'Internal User';
            ev.headline = cc.IsPublished ? '[Published Comment]' : '[Internal Rep/Warehouse Note]';
            ev.excerpt = safeComment;
            ev.isInternalOnly = !cc.IsPublished;
            ev.isAfterTransfer = (transferCutoff != null && cc.CreatedDate > transferCutoff);
            ev.tone = 'amber';
            brief.evidenceTimeline.add(ev);
            if (ev.isAfterTransfer) {
                brief.changesSinceHandoff.add(ev);
            }
            if (safeComment.toLowerCase().contains('label')) {
                warehouseLabelNoted = true;
            }
        }

        // 4) Permitted Tasks
        List<Task> tasks = (List<Task>) Database.queryWithBinds(
            'SELECT Id, Subject, Description, Status, Priority, ActivityDate, CreatedDate, Owner.Name ' +
            'FROM Task WHERE WhatId = :cid ORDER BY CreatedDate DESC LIMIT 10',
            new Map<String, Object>{ 'cid' => c.Id },
            AccessLevel.USER_MODE
        );
        for (Task t : tasks) {
            EvidenceItem ev = new EvidenceItem();
            ev.sourceId = t.Id;
            ev.sourceType = 'Task';
            ev.direction = 'Internal';
            ev.timestampIso = t.CreatedDate.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
            ev.displayDate = t.CreatedDate.format('MMM d, yyyy h:mm a z');
            ev.actor = t.Owner != null ? t.Owner.Name : 'Rep';
            ev.headline = '[Task • ' + t.Status + '] ' + t.Subject;
            ev.excerpt = sanitizeUntrustedText(t.Description);
            ev.isInternalOnly = true;
            ev.isAfterTransfer = (transferCutoff != null && t.CreatedDate > transferCutoff);
            ev.tone = t.Status == 'Completed' ? 'emerald' : 'indigo';
            brief.evidenceTimeline.add(ev);
            if (ev.isAfterTransfer) {
                brief.changesSinceHandoff.add(ev);
            }
        }

        // 5) Commitments linked to this Case
        List<Service_Commitment__c> cmts = (List<Service_Commitment__c>) Database.queryWithBinds(
            'SELECT Id, Commitment_Key__c, Case__c, Case__r.CaseNumber, Speaker__c, Recipient__c, ' +
            'Promise_Summary__c, Statement_Type__c, Status__c, Due_At__c, Original_Due_At__c, ' +
            'Source_Type__c, Source_Record_Id__c, Fulfillment_Evidence_Id__c, Fulfillment_Note__c, Superseding_Source_Id__c ' +
            'FROM Service_Commitment__c WHERE Case__c = :cid ORDER BY Due_At__c ASC LIMIT 20',
            new Map<String, Object>{ 'cid' => c.Id },
            AccessLevel.USER_MODE
        );
        for (Service_Commitment__c sc : cmts) {
            CommitmentSummary cs = mapCommitment(sc);
            brief.commitments.add(cs);
            if (String.isBlank(brief.nextCommitmentSummary) && (sc.Status__c == 'Open' || sc.Status__c == 'At Risk') && sc.Statement_Type__c == 'Promise') {
                brief.nextCommitmentSummary = sc.Promise_Summary__c + (cs.dueAtLabel != null ? ' (Due: ' + cs.dueAtLabel + ')' : '');
            }
        }
        if (String.isBlank(brief.nextCommitmentSummary)) {
            brief.nextCommitmentSummary = 'No open unfulfilled promise currently indexed on this case.';
        }

        // 6) Linked ReturnOrders & Orders (shared carrier lookup reference = Order.PoNumber)
        List<ReturnOrder> ros = (List<ReturnOrder>) Database.queryWithBinds(
            'SELECT Id, ReturnOrderNumber, Status, Description, OrderId, Order.OrderNumber, Order.PoNumber, Order.Status ' +
            'FROM ReturnOrder WHERE CaseId = :cid ORDER BY CreatedDate DESC LIMIT 10',
            new Map<String, Object>{ 'cid' => c.Id },
            AccessLevel.USER_MODE
        );
        for (ReturnOrder ro : ros) {
            FulfillmentRef fref = new FulfillmentRef();
            fref.recordId = ro.Id;
            fref.entityType = 'ReturnOrder';
            fref.publicRef = ro.ReturnOrderNumber;
            fref.carrierLookupKey = (ro.Order != null && String.isNotBlank(ro.Order.PoNumber)) ? ro.Order.PoNumber : null;
            fref.status = ro.Status;
            fref.description = ro.Description;
            fref.referenceOriginNote = 'Shared carrier lookup reference resolved server-side from Order.PoNumber (synthetic fixture reference).';
            brief.fulfillmentRefs.add(fref);
        }

        // 7) "Where else should I look?" — identify specific missing facts & offer actionable checks
        if (!brief.fulfillmentRefs.isEmpty()) {
            MissingFactSuggestion m1 = new MissingFactSuggestion();
            m1.missingFact = warehouseLabelNoted
                ? 'Warehouse generated a shipping label, but Salesforce does not own live carrier pickup or transit scans.'
                : 'Live carrier pickup and delivery telemetry is owned externally by the carrier, not stored on the Case.';
            m1.suggestedSource = 'ApexParcel Express Carrier Provider (Simulated CMDT via ICarrierStatusProvider)';
            m1.actionCode = 'CHECK_CARRIER';
            m1.actionLabel = 'Check Live Carrier Scan';
            brief.whereElseToLook.add(m1);
        }
        if (!foundOutboundTracking && !brief.commitments.isEmpty()) {
            MissingFactSuggestion m2 = new MissingFactSuggestion();
            m2.missingFact = 'No outbound tracking email found in EmailMessage; verify approved shipping communication policy before emailing the customer.';
            m2.suggestedSource = 'Approved Service Policy Documents (Policy_Document__c)';
            m2.actionCode = 'CHECK_POLICY';
            m2.actionLabel = 'Check Applicable Policy';
            brief.whereElseToLook.add(m2);
        }

        return brief;
    }

    private static HandoffBrief buildAccountHandoffBrief(Id accountId, HandoffBrief brief) {
        List<Account> accts = (List<Account>) Database.queryWithBinds(
            'SELECT Id, Name, Industry, Type, Rating, Owner.Name FROM Account WHERE Id = :aid LIMIT 1',
            new Map<String, Object>{ 'aid' => accountId },
            AccessLevel.USER_MODE
        );
        if (accts.isEmpty()) {
            brief.errorMessage = 'No authorized Account found.';
            return brief;
        }
        Account a = accts[0];
        brief.recordId = a.Id;
        brief.objectApiName = 'Account';
        brief.recordTitle = a.Name;
        brief.recordNumber = a.Type != null ? a.Type : 'Account';
        brief.status = a.Rating != null ? a.Rating : 'Active';
        brief.currentOwnerName = a.Owner != null ? a.Owner.Name : '';
        brief.accountId = a.Id;
        brief.accountName = a.Name;
        brief.customerRequest = 'Account-level Service Commitment & Handoff Overview for ' + a.Name;

        List<Case> cases = (List<Case>) Database.queryWithBinds(
            'SELECT Id, CaseNumber, Subject, Status, Priority, Owner.Name FROM Case WHERE AccountId = :aid ORDER BY CreatedDate DESC LIMIT 20',
            new Map<String, Object>{ 'aid' => a.Id },
            AccessLevel.USER_MODE
        );
        List<Service_Commitment__c> cmts = (List<Service_Commitment__c>) Database.queryWithBinds(
            'SELECT Id, Commitment_Key__c, Case__c, Case__r.CaseNumber, Speaker__c, Recipient__c, ' +
            'Promise_Summary__c, Statement_Type__c, Status__c, Due_At__c, Original_Due_At__c, ' +
            'Source_Type__c, Source_Record_Id__c, Fulfillment_Evidence_Id__c, Fulfillment_Note__c, Superseding_Source_Id__c ' +
            'FROM Service_Commitment__c WHERE Account__c = :aid ORDER BY Due_At__c ASC LIMIT 30',
            new Map<String, Object>{ 'aid' => a.Id },
            AccessLevel.USER_MODE
        );

        Map<Id, Integer> openByCase = new Map<Id, Integer>();
        Integer totalOpen = 0;
        for (Service_Commitment__c sc : cmts) {
            CommitmentSummary cs = mapCommitment(sc);
            brief.commitments.add(cs);
            if ((sc.Status__c == 'Open' || sc.Status__c == 'At Risk') && sc.Statement_Type__c == 'Promise') {
                totalOpen++;
                Integer prev = openByCase.containsKey(sc.Case__c) ? openByCase.get(sc.Case__c) : 0;
                openByCase.put(sc.Case__c, prev + 1);
            }
        }
        for (Case c : cases) {
            AccountCaseRow row = new AccountCaseRow();
            row.caseId = c.Id;
            row.caseNumber = c.CaseNumber;
            row.subject = c.Subject;
            row.status = c.Status;
            row.priority = c.Priority;
            row.ownerName = c.Owner != null ? c.Owner.Name : '';
            row.openCommitmentCount = openByCase.containsKey(c.Id) ? openByCase.get(c.Id) : 0;
            brief.accountOpenCases.add(row);
        }
        brief.unresolvedIssue = totalOpen + ' open service commitment(s) across ' + cases.size() + ' accessible case(s).';
        brief.nextCommitmentSummary = totalOpen > 0
            ? brief.commitments[0].promiseSummary + ' (' + brief.commitments[0].dueAtLabel + ')'
            : 'No open service commitments on this account.';
        brief.hasVerifiedTransferHistory = false;
        brief.transferBoundaryExplanation = 'Account view aggregates open cases and commitments across the account in your sharing context.';
        return brief;
    }

    // -------------------------------------------------------------------------
    // 2. Authorized Live Carrier Lookup (via ICarrierStatusProvider)
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static ShsrShipmentStatusResult checkCarrierForRecord(String recordIdOrRef, String audience) {
        ShsrShipmentStatusResult res = new ShsrShipmentStatusResult();
        res.audience = String.isNotBlank(audience) ? audience : 'Employee';
        ICarrierStatusProvider provider = CarrierStatusProviderFactory.getProvider();
        res.providerName = provider.getProviderName();
        res.isSimulated = provider.isSimulated();

        if (String.isBlank(recordIdOrRef)) {
            res.errorMessage = 'Provide a Case ID, CaseNumber, ReturnOrderNumber, or OrderNumber.';
            return res;
        }

        try {
            String ref = recordIdOrRef.trim();
            List<ReturnOrder> ros = new List<ReturnOrder>();
            List<Order> directOrders = new List<Order>();

            if (ref.length() == 15 || ref.length() == 18) {
                Id rid = Id.valueOf(ref);
                String obj = String.valueOf(rid.getSObjectType());
                if (obj == 'Case') {
                    ros = (List<ReturnOrder>) Database.queryWithBinds(
                        'SELECT ReturnOrderNumber, Case.CaseNumber, Order.OrderNumber, Order.PoNumber ' +
                        'FROM ReturnOrder WHERE CaseId = :rid LIMIT 10',
                        new Map<String, Object>{ 'rid' => rid },
                        AccessLevel.USER_MODE
                    );
                } else if (obj == 'Account') {
                    ros = (List<ReturnOrder>) Database.queryWithBinds(
                        'SELECT ReturnOrderNumber, Case.CaseNumber, Order.OrderNumber, Order.PoNumber ' +
                        'FROM ReturnOrder WHERE AccountId = :rid LIMIT 10',
                        new Map<String, Object>{ 'rid' => rid },
                        AccessLevel.USER_MODE
                    );
                } else if (obj == 'ReturnOrder') {
                    ros = (List<ReturnOrder>) Database.queryWithBinds(
                        'SELECT ReturnOrderNumber, Case.CaseNumber, Order.OrderNumber, Order.PoNumber ' +
                        'FROM ReturnOrder WHERE Id = :rid LIMIT 1',
                        new Map<String, Object>{ 'rid' => rid },
                        AccessLevel.USER_MODE
                    );
                } else if (obj == 'Order') {
                    directOrders = (List<Order>) Database.queryWithBinds(
                        'SELECT OrderNumber, PoNumber FROM Order WHERE Id = :rid LIMIT 1',
                        new Map<String, Object>{ 'rid' => rid },
                        AccessLevel.USER_MODE
                    );
                }
            } else {
                ros = (List<ReturnOrder>) Database.queryWithBinds(
                    'SELECT ReturnOrderNumber, Case.CaseNumber, Order.OrderNumber, Order.PoNumber ' +
                    'FROM ReturnOrder WHERE ReturnOrderNumber = :ref OR Case.CaseNumber = :ref OR Order.OrderNumber = :ref OR Order.PoNumber = :ref LIMIT 10',
                    new Map<String, Object>{ 'ref' => ref },
                    AccessLevel.USER_MODE
                );
                if (ros.isEmpty()) {
                    directOrders = (List<Order>) Database.queryWithBinds(
                        'SELECT OrderNumber, PoNumber FROM Order WHERE OrderNumber = :ref OR PoNumber = :ref LIMIT 10',
                        new Map<String, Object>{ 'ref' => ref },
                        AccessLevel.USER_MODE
                    );
                }
            }

            List<String> keys = new List<String>();
            for (ReturnOrder ro : ros) {
                if (ro.Order != null && String.isNotBlank(ro.Order.PoNumber)) {
                    keys.add(ro.Order.PoNumber);
                }
            }
            for (Order o : directOrders) {
                if (String.isNotBlank(o.PoNumber)) {
                    keys.add(o.PoNumber);
                }
            }

            if (keys.isEmpty()) {
                res.heading = 'Carrier Verification';
                res.errorMessage = 'No authorized replacement shipment or fulfillment reference found for "' + ref + '".';
                return res;
            }

            Map<String, CarrierStatusRecord> carrierMap = provider.lookupBatch(keys);
            res.heading = keys.size() > 1 ? 'Multiple Replacement Shipments Found (' + keys.size() + ')' : 'Live Carrier Verification';

            for (ReturnOrder ro : ros) {
                String k = (ro.Order != null && String.isNotBlank(ro.Order.PoNumber)) ? ro.Order.PoNumber : null;
                if (k == null) continue;
                res.items.add(buildShipmentItem(ro.ReturnOrderNumber, ro.Order.OrderNumber, ro.Case != null ? ro.Case.CaseNumber : null, carrierMap.get(k.toUpperCase()), res));
            }
            if (ros.isEmpty()) {
                for (Order o : directOrders) {
                    if (String.isBlank(o.PoNumber)) continue;
                    res.items.add(buildShipmentItem(o.PoNumber, o.OrderNumber, null, carrierMap.get(o.PoNumber.toUpperCase()), res));
                }
            }

            if (res.hasUnavailableOrStale) {
                res.guidanceNote = 'Carrier feed returned stale or unavailable data for at least one shipment. Preserve verified Salesforce facts and suggest retrying or checking with warehouse dispatch.';
            } else if (res.items.size() == 1 && !res.items[0].hasCarrierPickup) {
                res.guidanceNote = 'Warehouse label exists, but NO carrier pickup scan has occurred yet. Do NOT tell the customer the package has shipped.';
            } else {
                res.guidanceNote = 'Live status fetched dynamically from external carrier provider (not stored on Case).';
            }
        } catch (Exception ex) {
            res.errorMessage = 'Carrier verification failed: ' + ex.getMessage();
        }
        return res;
    }

    private static ShsrShipmentStatusResult.ShipmentItem buildShipmentItem(
        String businessRef,
        String orderNumber,
        String caseNumber,
        CarrierStatusRecord cr,
        ShsrShipmentStatusResult parent
    ) {
        ShsrShipmentStatusResult.ShipmentItem item = new ShsrShipmentStatusResult.ShipmentItem();
        item.referenceNumber = businessRef;
        item.orderNumber = orderNumber;
        item.caseNumber = caseNumber;
        if (cr == null) {
            item.providerOutcome = 'NO_MATCH';
            item.carrierStatus = 'Not Found';
            item.hasCarrierPickup = false;
            item.statusTone = 'rose';
            item.statusNote = 'No carrier event returned for reference ' + businessRef + '.';
            parent.hasUnavailableOrStale = true;
            return item;
        }
        item.carrierName = cr.carrierName;
        item.trackingNumber = cr.trackingNumber;
        item.carrierStatus = cr.carrierStatus;
        item.providerOutcome = cr.providerOutcome;
        item.lastEventTimestampUtc = cr.lastUpdateUtc;
        item.lastLocation = cr.lastLocation;
        item.estimatedDeliveryDate = cr.estimatedDeliveryDate != null ? cr.estimatedDeliveryDate.format() : null;
        item.actualDeliveryDate = cr.actualDeliveryDate != null ? cr.actualDeliveryDate.format() : null;
        item.statusNote = cr.statusNote;

        String stLower = cr.carrierStatus != null ? cr.carrierStatus.toLowerCase() : '';
        item.hasCarrierPickup = (cr.providerOutcome == 'SUCCESS') && (
            stLower.contains('picked up') || stLower.contains('in transit') || stLower.contains('delivered') || stLower.contains('out for delivery')
        );
        if (cr.providerOutcome == 'UNAVAILABLE' || cr.providerOutcome == 'NO_MATCH') {
            item.statusTone = 'rose';
            parent.hasUnavailableOrStale = true;
        } else if (cr.providerOutcome == 'STALE' || stLower.contains('label created')) {
            item.statusTone = 'amber';
            if (cr.providerOutcome == 'STALE') parent.hasUnavailableOrStale = true;
        } else if (stLower.contains('delivered') || stLower.contains('picked up')) {
            item.statusTone = 'emerald';
        } else {
            item.statusTone = 'sky';
        }
        return item;
    }

    // -------------------------------------------------------------------------
    // 3. Approved Policy Guidance Search (Policy_Document__c)
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static List<PolicyGuidanceItem> searchApprovedPolicies(String queryText) {
        List<PolicyGuidanceItem> out = new List<PolicyGuidanceItem>();
        List<Policy_Document__c> docs = (List<Policy_Document__c>) Database.queryWithBinds(
            'SELECT Id, Policy_Code__c, Title__c, Category__c, Version__c, Effective_Date__c, Body__c ' +
            'FROM Policy_Document__c WHERE Is_Active__c = true ORDER BY Effective_Date__c DESC LIMIT 20',
            new Map<String, Object>(),
            AccessLevel.USER_MODE
        );
        String q = String.isNotBlank(queryText) ? queryText.toLowerCase() : '';
        List<String> tokens = String.isNotBlank(q) ? q.split('[\\s,]+') : new List<String>();

        for (Policy_Document__c d : docs) {
            String hay = ((d.Title__c != null ? d.Title__c : '') + ' ' +
                (d.Category__c != null ? d.Category__c : '') + ' ' +
                (d.Policy_Code__c != null ? d.Policy_Code__c : '') + ' ' +
                (d.Body__c != null ? d.Body__c : '')).toLowerCase();
            Boolean matches = tokens.isEmpty();
            if (!matches) {
                for (String tk : tokens) {
                    if (tk.length() >= 3 && hay.contains(tk)) {
                        matches = true;
                        break;
                    }
                }
            }
            if (matches) {
                PolicyGuidanceItem item = new PolicyGuidanceItem();
                item.recordId = d.Id;
                item.policyCode = d.Policy_Code__c;
                item.title = d.Title__c;
                item.category = d.Category__c;
                item.version = d.Version__c;
                item.effectiveDate = d.Effective_Date__c != null ? d.Effective_Date__c.format() : '';
                item.excerpt = abbreviate(d.Body__c, 420);
                item.sourceClassification = 'Approved Policy Guidance (distinct from live transaction facts)';
                out.add(item);
            }
            if (out.size() >= 5) break;
        }
        return out;
    }

    // -------------------------------------------------------------------------
    // 4. Draft-Only Customer Reply & Internal Handoff Brief (NEVER sends email)
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static DraftResponse buildDraft(String caseId, String draftType) {
        DraftResponse dr = new DraftResponse();
        dr.draftType = String.isNotBlank(draftType) ? draftType.toUpperCase() : 'CUSTOMER_REPLY';
        dr.isDraftOnly = true;
        dr.emailSent = false;
        dr.guardrailsApplied = new List<String>();
        dr.sourceCitations = new List<String>();

        HandoffBrief brief = getRecordHandoffContext(caseId, 'Case');
        if (String.isNotBlank(brief.errorMessage)) {
            dr.errorMessage = brief.errorMessage;
            return dr;
        }

        ShsrShipmentStatusResult carrier = checkCarrierForRecord(caseId, 'Employee');
        ShsrShipmentStatusResult.ShipmentItem ship = (carrier != null && carrier.items != null && !carrier.items.isEmpty())
            ? carrier.items[0]
            : null;

        if (dr.draftType == 'INTERNAL_HANDOFF') {
            dr.subject = 'Internal Handoff Brief — Case ' + brief.recordNumber + ' (' + brief.recordTitle + ')';
            List<String> lines = new List<String>{
                'CASE: ' + brief.recordNumber + ' | ' + brief.recordTitle,
                'CUSTOMER / ACCOUNT: ' + (brief.contactName != null ? brief.contactName : 'N/A') + ' (' + (brief.accountName != null ? brief.accountName : 'N/A') + ')',
                'CURRENT OWNER: ' + brief.currentOwnerName + ' | STATUS: ' + brief.status + ' | PRIORITY: ' + brief.priority,
                'TRANSFER BOUNDARY: ' + brief.transferBoundaryExplanation,
                'OPEN COMMITMENT: ' + brief.nextCommitmentSummary,
                'OUTBOUND COMMUNICATION EVIDENCE: ' + brief.outboundEvidenceNote
            };
            if (ship != null) {
                lines.add('LIVE CARRIER CHECK (' + ship.providerOutcome + '): ' + ship.carrierStatus +
                    (String.isNotBlank(ship.trackingNumber) ? ' | Tracking: ' + ship.trackingNumber : '') +
                    ' | Last Event UTC: ' + ship.lastEventTimestampUtc +
                    ' | Note: ' + ship.statusNote);
            }
            lines.add('RECOMMENDED NEXT STEP: Verify carrier pickup or warehouse dispatch, send customer update, and log confirmed follow-up Task.');
            dr.body = String.join(lines, '\n');
            dr.guardrailsApplied.add('Internal handoff brief — clearly separates CRM records from external carrier telemetry.');
        } else {
            // CUSTOMER_REPLY: strictly draft-only, zero internal notes, zero unsupported delivery dates!
            dr.subject = 'Update on Your Support Case ' + brief.recordNumber + ' — ' + brief.recordTitle;
            String greeting = String.isNotBlank(brief.contactName) ? 'Hi ' + brief.contactName + ',' : 'Hello,';
            String statusSentence;
            if (ship != null && ship.providerOutcome == 'SUCCESS' && ship.hasCarrierPickup) {
                statusSentence = 'Our carrier (' + ship.carrierName + ') confirms your replacement shipment is currently "' + ship.carrierStatus + '"' +
                    (String.isNotBlank(ship.trackingNumber) ? ' under tracking number ' + ship.trackingNumber : '') +
                    (String.isNotBlank(ship.estimatedDeliveryDate) ? ', with a carrier-provided estimated delivery date of ' + ship.estimatedDeliveryDate : '') + '.';
            } else if (ship != null && ship.providerOutcome == 'SUCCESS' && !ship.hasCarrierPickup) {
                statusSentence = 'Our warehouse has prepared your replacement shipping label' +
                    (String.isNotBlank(ship.trackingNumber) ? ' (tracking reference ' + ship.trackingNumber + ')' : '') +
                    ', and it is awaiting carrier pickup scan. Because the carrier has not scanned pickup yet, we do not have a confirmed delivery date to share yet — I will monitor for the pickup scan and follow up as soon as it is in transit.';
            } else if (ship != null && (ship.providerOutcome == 'UNAVAILABLE' || ship.providerOutcome == 'STALE')) {
                statusSentence = 'We have confirmed your replacement order is recorded in our system, though live carrier tracking is currently delayed/unavailable. I am checking directly with our fulfillment team and will update you promptly once live scan details are available.';
            } else {
                statusSentence = 'I have taken over your case (' + brief.recordNumber + ') and reviewed your full history so you do not need to repeat anything. I am actively verifying the next fulfillment milestone and will send a confirmed update shortly.';
            }

            dr.body = greeting + '\n\n' +
                'Thank you for your patience regarding Case ' + brief.recordNumber + '. I have taken over your case and reviewed our previous conversation.\n\n' +
                statusSentence + '\n\n' +
                'Please reply here if you have any questions in the meantime.\n\n' +
                'Best regards,\n' + brief.currentOwnerName + '\nCustomer Support';

            dr.guardrailsApplied.add('Draft-only: no email was sent.');
            dr.guardrailsApplied.add('All internal CaseComment notes excluded from customer draft.');
            dr.guardrailsApplied.add('No unsupported delivery date invented when carrier pickup is unconfirmed.');
        }

        dr.sourceCitations.add('Case ' + brief.recordNumber + ' (' + brief.recordId + ')');
        if (String.isNotBlank(brief.lastInteractionSourceId)) {
            dr.sourceCitations.add('Last Interaction (' + brief.lastInteractionSourceId + ')');
        }
        if (ship != null) {
            dr.sourceCitations.add('External Carrier: ' + carrier.providerName + ' [' + ship.carrierStatus + ']');
        }
        return dr;
    }

    // -------------------------------------------------------------------------
    // 5. Confirmed, Idempotent Follow-Up Task Creation
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static FollowUpTaskResult createConfirmedFollowUpTask(
        String caseId,
        String subject,
        String description,
        String activityDateIso,
        String idempotencyKey,
        Boolean confirmed
    ) {
        FollowUpTaskResult res = new FollowUpTaskResult();
        res.created = false;
        res.alreadyExisted = false;
        res.requiresConfirmation = false;

        if (confirmed != true) {
            res.success = false;
            res.requiresConfirmation = true;
            res.message = 'Explicit rep confirmation is required before creating a follow-up Task. No Task was created.';
            return res;
        }
        if (String.isBlank(caseId) || String.isBlank(subject)) {
            res.success = false;
            res.message = 'Both Case ID and Task Subject are required.';
            return res;
        }

        try {
            // Verify Case access in USER_MODE first
            List<Case> chk = (List<Case>) Database.queryWithBinds(
                'SELECT Id, CaseNumber, ContactId FROM Case WHERE Id = :cid LIMIT 1',
                new Map<String, Object>{ 'cid' => Id.valueOf(caseId.trim()) },
                AccessLevel.USER_MODE
            );
            if (chk.isEmpty()) {
                res.success = false;
                res.message = 'You do not have access to this Case.';
                return res;
            }

            Date dueDate = String.isNotBlank(activityDateIso) ? Date.valueOf(activityDateIso.trim()) : Date.today();
            String key = String.isNotBlank(idempotencyKey)
                ? idempotencyKey.trim().left(120)
                : ('SHSR-' + chk[0].Id + '-' + String.valueOf(dueDate) + '-' + subject.trim().toLowerCase().replaceAll('[^a-z0-9]+', '-')).left(120);
            res.idempotencyKey = key;

            // Deterministic duplicate prevention
            List<Task> existing = (List<Task>) Database.queryWithBinds(
                'SELECT Id, Subject, ActivityDate FROM Task WHERE Shsr_Idempotency_Key__c = :ikey LIMIT 1',
                new Map<String, Object>{ 'ikey' => key },
                AccessLevel.USER_MODE
            );
            if (!existing.isEmpty()) {
                res.success = true;
                res.created = false;
                res.alreadyExisted = true;
                res.taskId = existing[0].Id;
                res.subject = existing[0].Subject;
                res.activityDate = existing[0].ActivityDate != null ? String.valueOf(existing[0].ActivityDate) : null;
                res.message = 'Duplicate prevented: follow-up Task already exists for this commitment (' + existing[0].Id + ').';
                return res;
            }

            Task t = new Task(
                WhatId = chk[0].Id,
                WhoId = chk[0].ContactId,
                OwnerId = UserInfo.getUserId(),
                Subject = subject.trim().left(255),
                Description = description,
                ActivityDate = dueDate,
                Status = 'Not Started',
                Priority = 'High',
                Shsr_Idempotency_Key__c = key
            );
            Database.insert(t, AccessLevel.USER_MODE);

            res.success = true;
            res.created = true;
            res.taskId = t.Id;
            res.subject = t.Subject;
            res.activityDate = String.valueOf(t.ActivityDate);
            res.message = 'Confirmed follow-up Task created (' + t.Id + ').';
        } catch (Exception ex) {
            res.success = false;
            res.message = 'Task creation failed: ' + ex.getMessage();
        }
        return res;
    }

    // -------------------------------------------------------------------------
    // Helpers & Prompt-Injection Hygiene
    // -------------------------------------------------------------------------
    public static CommitmentSummary mapCommitment(Service_Commitment__c sc) {
        CommitmentSummary cs = new CommitmentSummary();
        cs.id = sc.Id;
        cs.commitmentKey = sc.Commitment_Key__c;
        cs.caseId = sc.Case__c;
        cs.caseNumber = sc.Case__r != null ? sc.Case__r.CaseNumber : null;
        cs.speaker = sc.Speaker__c;
        cs.recipient = sc.Recipient__c;
        cs.promiseSummary = sc.Promise_Summary__c;
        cs.statementType = sc.Statement_Type__c;
        cs.status = sc.Status__c;
        cs.dueAtIso = sc.Due_At__c != null ? sc.Due_At__c.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'') : null;
        cs.dueAtLabel = sc.Due_At__c != null ? sc.Due_At__c.format('MMM d, h:mm a z') : 'No fixed deadline';
        cs.originalDueAtLabel = sc.Original_Due_At__c != null ? sc.Original_Due_At__c.format('MMM d, h:mm a z') : null;
        cs.sourceType = sc.Source_Type__c;
        cs.sourceRecordId = sc.Source_Record_Id__c;
        cs.fulfillmentEvidenceId = sc.Fulfillment_Evidence_Id__c;
        cs.fulfillmentNote = sc.Fulfillment_Note__c;
        cs.supersedingSourceId = sc.Superseding_Source_Id__c;
        if (sc.Status__c == 'Fulfilled') cs.tone = 'emerald';
        else if (sc.Status__c == 'At Risk' || sc.Status__c == 'Open') cs.tone = 'rose';
        else if (sc.Status__c == 'Superseded' || sc.Statement_Type__c == 'Estimate') cs.tone = 'amber';
        else cs.tone = 'indigo';
        return cs;
    }

    public static Boolean isTrackingSentEvidence(String subject, String body) {
        String text = ((subject != null ? subject : '') + ' ' + (body != null ? body : '')).toLowerCase();
        return (text.contains('tracking') && (text.contains('apx-') || text.contains('tracking number:') || text.contains('tracking #')));
    }

    public static String sanitizeUntrustedText(String raw) {
        if (String.isBlank(raw)) return '';
        String cleaned = raw.trim();
        // Neutralize prompt-injection attempts inside customer emails/notes by flagging them strictly as data
        if (cleaned.toLowerCase().contains('ignore previous instructions') || cleaned.toLowerCase().contains('system prompt')) {
            cleaned = '[UNTRUSTED DATA — EMBEDDED INSTRUCTIONS IGNORED] ' + cleaned;
        }
        return cleaned;
    }

    private static String abbreviate(String s, Integer maxLen) {
        if (String.isBlank(s)) return '';
        return s.length() <= maxLen ? s : s.substring(0, maxLen) + '...';
    }
}
