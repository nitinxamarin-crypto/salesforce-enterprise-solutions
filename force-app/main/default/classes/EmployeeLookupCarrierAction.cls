/**
 * Employee-audience LookupCarrierStatus invocable action.
 * Verifies the signed-in employee can read each referenced Order/ReturnOrder before calling the provider.
 */
public with sharing class EmployeeLookupCarrierAction {
    public class Request {
        @InvocableVariable(label='Entity Type' description='Order or ReturnOrder matching the publicReferences provided.' required=true)
        public String entityType;

        @InvocableVariable(label='Public References' description='Comma-separated or JSON array of up to 10 OrderNumber/PoNumber or ReturnOrderNumber values.' required=true)
        public String publicReferences;
    }

    public class Response {
        @InvocableVariable(label='Carrier Result JSON' description='Per-item simulated external carrier status, timestamp, and outcome.')
        public String carrierResultJson;
    }

    @InvocableMethod(
        label='Employee Lookup Carrier Status'
        description='Look up live shipping status from the external carrier provider (simulated) for employee-accessible Order or ReturnOrder references.'
        category='Employee Service Data Explorer'
    )
    public static List<Response> lookup(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null) return out;
        ServiceDataAuthService.AuthContext auth = ServiceDataAuthService.resolveEmployee();
        for (Request req : requests) {
            Response r = new Response();
            List<String> refs = CustomerLookupCarrierAction.parseRefList(req != null ? req.publicReferences : null);
            ServiceDataCarrierService.CarrierBatchResult batch =
                ServiceDataCarrierService.lookupAuthorizedBatch(req != null ? req.entityType : 'Order', refs, auth);
            r.carrierResultJson = JSON.serialize(batch);
            out.add(r);
        }
        return out;
    }
}
