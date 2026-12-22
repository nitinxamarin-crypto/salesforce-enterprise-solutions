/**
 * Reads business rules & branding from Agent_Copilot_Config__mdt and provides
 * shared PII redaction + structured Agent_Interaction_Log__c persistence.
 */
public with sharing class OpsCopilotConfigService {

    public class Settings {
        @AuraEnabled public String brandName = 'Meridian Cloud Operations';
        @AuraEnabled public Decimal autoRefundThreshold = 50.00;
        @AuraEnabled public String escalationPriority = 'High';
        @AuraEnabled public Boolean requireWriteConfirmation = true;
        @AuraEnabled public Boolean enablePiiRedaction = true;
        @AuraEnabled public String knowledgeAdapterMode = 'POLICY_OBJECT_ADAPTER';
    }

    @TestVisible
    private static Settings testOverride;

    public static Settings getSettings() {
        if (testOverride != null) {
            return testOverride;
        }
        Settings s = new Settings();
        try {
            // getInstance() uses zero SOQL queries and safely works across restricted user profiles.
            Agent_Copilot_Config__mdt m = Agent_Copilot_Config__mdt.getInstance('Default_Settings');
            if (m != null) {
                s.brandName = String.isNotBlank(m.Brand_Name__c) ? m.Brand_Name__c : s.brandName;
                s.autoRefundThreshold = m.Auto_Refund_Threshold__c != null ? m.Auto_Refund_Threshold__c : s.autoRefundThreshold;
                s.escalationPriority = String.isNotBlank(m.Escalation_Priority__c) ? m.Escalation_Priority__c : s.escalationPriority;
                s.requireWriteConfirmation = m.Require_Write_Confirmation__c;
                s.enablePiiRedaction = m.Enable_PII_Redaction__c;
                s.knowledgeAdapterMode = String.isNotBlank(m.Knowledge_Adapter_Mode__c) ? m.Knowledge_Adapter_Mode__c : s.knowledgeAdapterMode;
            }
        } catch (Exception ignored) {
            // Fall back to safe deterministic defaults if CMDT access is restricted.
        }
        return s;
    }

    /**
     * Masks emails, US phone numbers, and SSN/card-like digit sequences so logs
     * and LLM prompts never leak raw customer PII.
     */
    public static String redactPii(String input) {
        if (String.isBlank(input)) {
            return '';
        }
        String clean = input.replaceAll('[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}', '[EMAIL_REDACTED]');
        clean = clean.replaceAll('\\b\\d{3}[-.\\s]?\\d{3}[-.\\s]?\\d{4}\\b', '[PHONE_REDACTED]');
        clean = clean.replaceAll('\\b\\d{3}-\\d{2}-\\d{4}\\b', '[SSN_REDACTED]');
        clean = clean.replaceAll('\\b(?:\\d[ -]*?){13,16}\\b', '[CARD_REDACTED]');
        return clean;
    }

    public static Agent_Interaction_Log__c persistLog(
        String sessionId,
        String topic,
        String actionType,
        String actionName,
        String status,
        Long latencyMs,
        String guardrail,
        String rawInput,
        String rawOutput,
        String errorMsg,
        String evalCategory
    ) {
        Settings cfg = getSettings();
        String safeIn = cfg.enablePiiRedaction ? redactPii(rawInput) : (rawInput ?? '');
        String safeOut = cfg.enablePiiRedaction ? redactPii(rawOutput) : (rawOutput ?? '');

        Agent_Interaction_Log__c logRec = new Agent_Interaction_Log__c(
            Session_Id__c = String.isBlank(sessionId) ? 'explorer' : sessionId.abbreviate(80),
            Topic__c = (topic ?? 'unknown').abbreviate(80),
            Action_Type__c = (actionType ?? 'System').abbreviate(40),
            Action_Name__c = (actionName ?? 'None').abbreviate(120),
            Status__c = (status ?? 'Success').abbreviate(40),
            Latency_Ms__c = latencyMs != null ? Math.max(0, latencyMs) : 0,
            Guardrail_Triggered__c = String.isBlank(guardrail) ? null : guardrail.abbreviate(120),
            Sanitized_Input__c = safeIn.abbreviate(32000),
            Sanitized_Output__c = safeOut.abbreviate(32000),
            Error_Message__c = String.isBlank(errorMsg) ? null : errorMsg.abbreviate(255),
            Eval_Category__c = String.isBlank(evalCategory) ? null : evalCategory.abbreviate(60)
        );

        if (Schema.sObjectType.Agent_Interaction_Log__c.isCreateable()) {
            try {
                insert as user logRec;
            } catch (Exception ex) {
                // Never break a user-facing agent turn solely because telemetry logging hit FLS.
                logRec.Error_Message__c = ex.getMessage().abbreviate(255);
            }
        }
        return logRec;
    }
}
