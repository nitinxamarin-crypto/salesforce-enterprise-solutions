/**
 * Strict server-side authorization and entitlement resolution for Customer and Employee audiences.
 *
 * Customer identity is resolved EXCLUSIVELY from trusted Salesforce messaging session context
 * (MessagingSession -> MessagingEndUser.ContactId / EndUserAccountId or system-linked ContactId).
 * Browser pre-chat fields, user-typed names/emails, record numbers, or tracking numbers can NEVER grant access.
 */
public with sharing class ServiceDataAuthService {

    public enum Audience { CUSTOMER, EMPLOYEE }

    public class AuthContext {
        public Audience audience;
        public Boolean isAuthorized;
        public Id contactId;
        public Id accountId;
        public String denialReason;
    }

    /**
     * Resolves verified customer identity from trusted Agentforce linked session variables.
     */
    public static AuthContext resolveCustomer(
        String messagingSessionId,
        String messagingEndUserId,
        String linkedContactId
    ) {
        AuthContext ctx = new AuthContext();
        ctx.audience = Audience.CUSTOMER;
        ctx.isAuthorized = false;

        Id resolvedContactId = tryParseId(linkedContactId, Contact.SObjectType);
        Id resolvedAccountId = null;

        // 1. Prefer authoritative MessagingSession lookup when MessagingSession.Id is provided
        Id sessId = tryParseId(messagingSessionId, MessagingSession.SObjectType);
        if (sessId != null) {
            List<MessagingSession> sessions = [
                SELECT Id, EndUserContactId, EndUserAccountId, MessagingEndUserId, MessagingEndUser.ContactId, MessagingEndUser.AccountId
                FROM MessagingSession
                WHERE Id = :sessId
                WITH USER_MODE
                LIMIT 1
            ];
            if (!sessions.isEmpty()) {
                MessagingSession s = sessions[0];
                if (resolvedContactId == null) {
                    resolvedContactId = s.EndUserContactId != null
                        ? s.EndUserContactId
                        : (s.MessagingEndUser != null ? s.MessagingEndUser.ContactId : null);
                }
                resolvedAccountId = s.EndUserAccountId != null
                    ? s.EndUserAccountId
                    : (s.MessagingEndUser != null ? s.MessagingEndUser.AccountId : null);
            }
        }

        // 2. Fall back to authoritative MessagingEndUser lookup if provided
        Id endUserId = tryParseId(messagingEndUserId, MessagingEndUser.SObjectType);
        if (resolvedContactId == null && endUserId != null) {
            List<MessagingEndUser> eus = [
                SELECT Id, ContactId, AccountId
                FROM MessagingEndUser
                WHERE Id = :endUserId
                WITH USER_MODE
                LIMIT 1
            ];
            if (!eus.isEmpty()) {
                resolvedContactId = eus[0].ContactId;
                if (resolvedAccountId == null) {
                    resolvedAccountId = eus[0].AccountId;
                }
            }
        }

        // 3. Verify Contact record genuinely exists and resolve its AccountId server-side
        if (resolvedContactId != null) {
            List<Contact> contacts = [
                SELECT Id, AccountId
                FROM Contact
                WHERE Id = :resolvedContactId
                WITH USER_MODE
                LIMIT 1
            ];
            if (!contacts.isEmpty()) {
                ctx.contactId = contacts[0].Id;
                ctx.accountId = contacts[0].AccountId != null ? contacts[0].AccountId : resolvedAccountId;
                ctx.isAuthorized = true;
                return ctx;
            }
        }

        ctx.denialReason = 'Customer identity is not verified in this session. Please sign in or verify your account to access personal records.';
        return ctx;
    }

    /**
     * Resolves signed-in Employee context. Access is governed strictly by Salesforce sharing
     * (`with sharing`) and runtime CRUD/FLS (`AccessLevel.USER_MODE`) for the running user.
     */
    public static AuthContext resolveEmployee() {
        AuthContext ctx = new AuthContext();
        ctx.audience = Audience.EMPLOYEE;
        ctx.isAuthorized = UserInfo.getUserId() != null;
        return ctx;
    }

    public static Boolean audienceMatches(String configuredAudience, Audience actualAudience) {
        if (String.isBlank(configuredAudience)) return false;
        String norm = configuredAudience.trim().toLowerCase();
        if (norm == 'both') return true;
        if (actualAudience == Audience.CUSTOMER) return norm == 'customer';
        if (actualAudience == Audience.EMPLOYEE) return norm == 'employee';
        return false;
    }

    private static Id tryParseId(String raw, Schema.SObjectType expectedType) {
        if (String.isBlank(raw)) return null;
        try {
            Id parsed = Id.valueOf(raw.trim());
            if (parsed.getSObjectType() == expectedType) {
                return parsed;
            }
        } catch (Exception ignored) {
        }
        return null;
    }
}
