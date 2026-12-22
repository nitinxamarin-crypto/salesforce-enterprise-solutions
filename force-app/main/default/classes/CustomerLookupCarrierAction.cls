/**
 * Customer-audience LookupCarrierStatus invocable action.
 * Resolves carrier lookup keys server-side ONLY after verifying customer entitlement on each referenced record.
 */
public with sharing class CustomerLookupCarrierAction {
    public class Request {
        @InvocableVariable(label='Entity Type' description='Order or ReturnOrder matching the publicReferences provided.' required=true)
        public String entityType;

        @InvocableVariable(label='Public References' description='Comma-separated or JSON array of up to 10 authorized OrderNumber/PoNumber or ReturnOrderNumber values.' required=true)
        public String publicReferences;

        @InvocableVariable(label='Messaging Session Id (System Linked)')
        public String messagingSessionId;

        @InvocableVariable(label='Messaging End User Id (System Linked)')
        public String messagingEndUserId;

        @InvocableVariable(label='Verified Contact Id (System Linked)')
        public String verifiedContactId;
    }

    public class Response {
        @InvocableVariable(label='Carrier Result JSON' description='Per-item simulated external carrier status, timestamp, and outcome (intermediate).')
        public String carrierResultJson;
    }

    @InvocableMethod(
        label='Customer Lookup Carrier Status'
        description='Look up live shipping status from the external carrier provider (simulated) for authorized Order or ReturnOrder references. Invoke only when live shipping/delivery info is needed.'
        category='Customer Service Data Explorer'
    )
    public static List<Response> lookup(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null) return out;
        for (Request req : requests) {
            Response r = new Response();
            ServiceDataAuthService.AuthContext auth = ServiceDataAuthService.resolveCustomer(
                req != null ? req.messagingSessionId : null,
                req != null ? req.messagingEndUserId : null,
                req != null ? req.verifiedContactId : null
            );
            List<String> refs = parseRefList(req != null ? req.publicReferences : null);
            ServiceDataCarrierService.CarrierBatchResult batch =
                ServiceDataCarrierService.lookupAuthorizedBatch(req != null ? req.entityType : 'Order', refs, auth);
            r.carrierResultJson = JSON.serialize(batch);
            out.add(r);
        }
        return out;
    }

    public static List<String> parseRefList(String raw) {
        List<String> refs = new List<String>();
        if (String.isBlank(raw)) return refs;
        String trimmed = raw.trim();
        if (trimmed.startsWith('[')) {
            try {
                for (Object o : (List<Object>) JSON.deserializeUntyped(trimmed)) {
                    if (o != null && String.isNotBlank(String.valueOf(o))) refs.add(String.valueOf(o).trim());
                }
                return refs;
            } catch (Exception ignored) {}
        }
        for (String part : trimmed.split('[,;\\n]+')) {
            if (String.isNotBlank(part)) refs.add(part.trim());
        }
        return refs;
    }
}
