/**
 * Customer-audience DiscoverServiceData invocable action.
 * Audience is hard-coded server-side to CUSTOMER (never selectable by the model).
 */
public with sharing class CustomerDiscoverServiceDataAction {
    public class Request {
        @InvocableVariable(label='Entity API Name' description='Optional Salesforce object API name (e.g., Case, ReturnOrder, Order, Asset) to inspect fields and relationships. Leave blank for the compact catalog.')
        public String entityName;

        @InvocableVariable(label='Operation Name' description='Optional external operation name (e.g., LookupCarrierStatus) to inspect inputs, outputs, and when to use it.')
        public String operationName;
    }

    public class Response {
        @InvocableVariable(label='Catalog JSON' description='Schema-validated customer-approved discovery catalog JSON (intermediate; do not echo raw JSON to the customer).')
        public String catalogJson;
    }

    @InvocableMethod(
        label='Customer Discover Service Data'
        description='Inspect approved customer-visible Salesforce entities, fields, relationship meanings, supported operators, and external operations at runtime.'
        category='Customer Service Data Explorer'
    )
    public static List<Response> discover(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            Response r = new Response();
            r.catalogJson = ServiceDataCatalogService.discoverAsJson(ServiceDataAuthService.Audience.CUSTOMER, null, null);
            out.add(r);
            return out;
        }
        for (Request req : requests) {
            Response r = new Response();
            r.catalogJson = ServiceDataCatalogService.discoverAsJson(
                ServiceDataAuthService.Audience.CUSTOMER,
                req != null ? req.entityName : null,
                req != null ? req.operationName : null
            );
            out.add(r);
        }
        return out;
    }
}
