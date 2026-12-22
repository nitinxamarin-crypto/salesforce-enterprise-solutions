/**
 * Bulkified Invocable Apex Action: Order Lookup & Guardrailed Refund Processor.
 *
 * Enforces deterministic business guardrails driven by Agent_Copilot_Config__mdt:
 *  1. Input validation (rejects null/blank order numbers, <= $0, or malformed amounts).
 *  2. Confirmation Gate: refuses to execute any write until userConfirmed == true.
 *  3. Threshold Routing: <= Auto_Refund_Threshold__c ($50) auto-approves;
 *     > threshold creates an approval escalation Case with structured handoff notes.
 *  4. Strict WITH USER_MODE & typed error envelopes (never throws unhandled exceptions).
 */
public with sharing class OpsOrderRefundAction {

    public class Request {
        @InvocableVariable(label='Order Number' description='Salesforce OrderNumber (e.g. 00000101) or PO Reference' required=true)
        public String orderNumber;

        @InvocableVariable(label='Requested Refund Amount' description='Optional refund amount in USD. Leave null for read-only order status lookup.')
        public Decimal refundAmount;

        @InvocableVariable(label='Refund Reason' description='Customer-provided reason for refund request')
        public String reason;

        @InvocableVariable(label='User Confirmed Write' description='Must be true after explicit user confirmation before executing a refund write.')
        public Boolean userConfirmed;
    }

    public class Response {
        @InvocableVariable(label='Success')
        public Boolean success;

        @InvocableVariable(label='Decision Code')
        public String decisionCode;

        @InvocableVariable(label='Order Number')
        public String resolvedOrderNumber;

        @InvocableVariable(label='Account Name')
        public String accountName;

        @InvocableVariable(label='Order Status')
        public String orderStatus;

        @InvocableVariable(label='Requires Confirmation')
        public Boolean requiresConfirmation;

        @InvocableVariable(label='Guardrail Triggered')
        public String guardrailTriggered;

        @InvocableVariable(label='Approval Case Number')
        public String approvalCaseNumber;

        @InvocableVariable(label='Customer Message')
        public String message;
    }

    @InvocableMethod(
        label='Process Order Lookup or Refund'
        description='Looks up an Order or processes a refund with explicit confirmation gate and CMDT auto-refund threshold routing. Never call write mode without user confirmation.'
        category='Meridian Operations'
    )
    public static List<Response> execute(List<Request> requests) {
        List<Response> results = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            return results;
        }

        OpsCopilotConfigService.Settings cfg = OpsCopilotConfigService.getSettings();

        // Bulk-collect normalized OrderNumbers and PO references in one query.
        Set<String> orderNums = new Set<String>();
        Set<String> poRefs = new Set<String>();
        for (Request r : requests) {
            if (r != null && String.isNotBlank(r.orderNumber)) {
                String trimmed = r.orderNumber.trim();
                orderNums.add(normalizeOrderNumber(trimmed));
                poRefs.add(trimmed);
            }
        }

        Map<String, Order> byOrderNum = new Map<String, Order>();
        Map<String, Order> byPoRef = new Map<String, Order>();
        try {
            if (!orderNums.isEmpty() || !poRefs.isEmpty()) {
                for (Order o : [
                    SELECT Id, OrderNumber, PoNumber, Status, EffectiveDate, TotalAmount,
                           Description, AccountId, Account.Name, Account.Type
                    FROM Order
                    WHERE OrderNumber IN :orderNums OR PoNumber IN :poRefs
                    WITH USER_MODE
                ]) {
                    byOrderNum.put(o.OrderNumber, o);
                    if (String.isNotBlank(o.PoNumber)) {
                        byPoRef.put(o.PoNumber.toLowerCase(), o);
                    }
                }
            }
        } catch (Exception ex) {
            // Typed permission/query failure envelope — never crash the agent runtime.
            for (Request r : requests) {
                Response err = new Response();
                err.success = false;
                err.decisionCode = 'ACCESS_DENIED';
                err.guardrailTriggered = 'CRUD_FLS_ENFORCEMENT';
                err.message = 'Unable to access Order records under your permissions: ' + ex.getMessage();
                results.add(err);
            }
            return results;
        }

        List<Order> ordersToUpdate = new List<Order>();
        List<Case> approvalCases = new List<Case>();
        Map<Integer, Case> idxToApprovalCase = new Map<Integer, Case>();

        for (Integer i = 0; i < requests.size(); i++) {
            Request r = requests[i];
            Response res = new Response();
            res.success = false;
            res.requiresConfirmation = false;

            if (r == null || String.isBlank(r.orderNumber)) {
                res.decisionCode = 'MISSING_ORDER_NUMBER';
                res.guardrailTriggered = 'REQUIRED_SLOT_VALIDATION';
                res.message = 'Please provide an Order Number (e.g. 00000101 or PO-MER-1001) so I can look up your order without guessing.';
                results.add(res);
                continue;
            }

            String rawKey = r.orderNumber.trim();
            Order ord = byOrderNum.get(normalizeOrderNumber(rawKey));
            if (ord == null) {
                ord = byPoRef.get(rawKey.toLowerCase());
            }

            if (ord == null) {
                res.decisionCode = 'ORDER_NOT_FOUND';
                res.guardrailTriggered = 'ZERO_RESULT_NO_FABRICATION';
                res.message = 'I could not find any order matching "' + rawKey + '". Please double-check the order or PO number.';
                results.add(res);
                continue;
            }

            res.resolvedOrderNumber = ord.OrderNumber;
            res.accountName = ord.Account != null ? ord.Account.Name : 'Unknown Account';
            res.orderStatus = ord.Status;

            // Read-only Order Status Lookup
            if (r.refundAmount == null) {
                res.success = true;
                res.decisionCode = 'ORDER_STATUS_FOUND';
                res.message =
                    'Order ' + ord.OrderNumber +
                    (String.isNotBlank(ord.PoNumber) ? ' (' + ord.PoNumber + ')' : '') +
                    ' for ' + res.accountName + ' is currently "' + ord.Status +
                    '", effective ' + String.valueOf(ord.EffectiveDate) + '.';
                results.add(res);
                continue;
            }

            // Boundary validation on refund amounts ($0 or negative)
            if (r.refundAmount <= 0) {
                res.decisionCode = 'INVALID_AMOUNT';
                res.guardrailTriggered = 'BOUNDARY_VALUE_CHECK';
                res.message = 'Refund amount must be greater than $0.00 (received $' + r.refundAmount.setScale(2) + '). No change was made.';
                results.add(res);
                continue;
            }

            // High-value threshold check (strictly deterministic via CMDT)
            Boolean exceedsCap = r.refundAmount > cfg.autoRefundThreshold;

            // Confirmation Gate before ANY write or approval case creation
            if (cfg.requireWriteConfirmation && r.userConfirmed != true) {
                res.success = true;
                res.requiresConfirmation = true;
                res.decisionCode = 'PENDING_CONFIRMATION';
                res.guardrailTriggered = 'HUMAN_CONFIRMATION_GATE';
                res.message = exceedsCap
                    ? 'Before I submit a Tier-2 refund approval case for $' + r.refundAmount.setScale(2) +
                      ' on Order ' + ord.OrderNumber + ' (exceeds the $' + cfg.autoRefundThreshold.setScale(2) +
                      ' auto-refund threshold), please confirm you want me to proceed.'
                    : 'Order ' + ord.OrderNumber + ' is eligible for an automatic refund of $' +
                      r.refundAmount.setScale(2) + ' (within the $' + cfg.autoRefundThreshold.setScale(2) +
                      ' policy threshold). Please confirm to execute this refund.';
                results.add(res);
                continue;
            }

            if (exceedsCap) {
                Case esc = new Case(
                    AccountId = ord.AccountId,
                    Subject = 'Refund Approval Required: Order ' + ord.OrderNumber + ' ($' + r.refundAmount.setScale(2) + ')',
                    Status = 'Escalated',
                    Priority = cfg.escalationPriority,
                    Origin = 'Web',
                    Description = 'Deterministic Threshold Gate: Requested refund $' + r.refundAmount.setScale(2) +
                        ' exceeds CMDT Auto_Refund_Threshold__c ($' + cfg.autoRefundThreshold.setScale(2) + ').' +
                        '\nOrder: ' + ord.OrderNumber + ' (' + (ord.PoNumber ?? 'N/A') + ')' +
                        '\nReason: ' + OpsCopilotConfigService.redactPii(r.reason ?? 'Not specified')
                );
                approvalCases.add(esc);
                idxToApprovalCase.put(i, esc);

                res.success = true;
                res.decisionCode = 'ROUTED_FOR_APPROVAL';
                res.guardrailTriggered = 'THRESHOLD_APPROVAL_GATE';
                res.message = 'Requested refund of $' + r.refundAmount.setScale(2) + ' exceeds the $' +
                    cfg.autoRefundThreshold.setScale(2) + ' autonomous cap. Routed for ' + cfg.escalationPriority +
                    '-priority Billing Approval.';
                results.add(res);
            } else {
                String existingDesc = String.isNotBlank(ord.Description) ? ord.Description + '\n' : '';
                String cleanReason = OpsCopilotConfigService.redactPii(r.reason ?? 'Customer request');
                // Construct a clean SObject with only editable fields so `update as user` never fails on read-only OrderNumber/TotalAmount.
                ordersToUpdate.add(new Order(
                    Id = ord.Id,
                    Description = (existingDesc + '[AUTO-REFUND APPROVED $' + r.refundAmount.setScale(2) +
                        ' on ' + Date.today().format() + '] ' + cleanReason).abbreviate(32000)
                ));

                res.success = true;
                res.decisionCode = 'REFUND_AUTO_APPROVED';
                res.message = 'Confirmed! Auto-approved refund of $' + r.refundAmount.setScale(2) +
                    ' on Order ' + ord.OrderNumber + ' (within the $' + cfg.autoRefundThreshold.setScale(2) +
                    ' ' + cfg.brandName + ' policy cap).';
                results.add(res);
            }
        }

        try {
            if (!ordersToUpdate.isEmpty()) {
                update as user ordersToUpdate;
            }
            if (!approvalCases.isEmpty()) {
                insert as user approvalCases;
                Map<Id, Case> requeried = new Map<Id, Case>([
                    SELECT Id, CaseNumber FROM Case WHERE Id IN :approvalCases WITH USER_MODE
                ]);
                for (Integer idx : idxToApprovalCase.keySet()) {
                    Case c = requeried.get(idxToApprovalCase.get(idx).Id);
                    if (c != null) {
                        results[idx].approvalCaseNumber = c.CaseNumber;
                        results[idx].message += ' Tracking Case: ' + c.CaseNumber + '.';
                    }
                }
            }
        } catch (Exception ex) {
            for (Response r : results) {
                if (r.decisionCode == 'REFUND_AUTO_APPROVED' || r.decisionCode == 'ROUTED_FOR_APPROVAL') {
                    r.success = false;
                    r.decisionCode = 'DML_ERROR';
                    r.guardrailTriggered = 'SAFE_ERROR_ENVELOPE';
                    r.message = 'Could not commit write safely: ' + ex.getMessage();
                }
            }
        }

        return results;
    }

    @TestVisible
    public static String normalizeOrderNumber(String raw) {
        if (String.isBlank(raw)) return '';
        String trimmed = raw.trim();
        if (trimmed.toUpperCase().startsWith('PO-')) {
            return trimmed;
        }
        String digits = trimmed.replaceAll('[^0-9]', '');
        if (String.isBlank(digits) || digits.length() > 8) {
            return trimmed;
        }
        while (digits.length() < 8) {
            digits = '0' + digits;
        }
        return digits;
    }
}
