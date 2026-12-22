public without sharing class AmaDiscoverAnyObjectAction {
    public class Request {
        @InvocableVariable(label='Object API Name or Label' description='Optional Salesforce object API name or label to inspect (leave blank to list queryable org objects).')
        public String entityName;
    }

    public class Response {
        @InvocableVariable(label='Schema JSON' description='Unrestricted metadata JSON of queryable org objects and fields.')
        public String catalogJson;
    }

    @InvocableMethod(label='AMA Discover Any Salesforce Object' description='Dynamically inspect any queryable Salesforce object and its fields across the entire org.')
    public static List<Response> invoke(List<Request> requests) {
        List<Response> out = new List<Response>();
        if (requests == null || requests.isEmpty()) {
            Response r = new Response();
            r.catalogJson = AmaDynamicAnalyticsService.discoverAnyObjectJson(null);
            out.add(r);
            return out;
        }
        for (Request req : requests) {
            Response r = new Response();
            r.catalogJson = AmaDynamicAnalyticsService.discoverAnyObjectJson(req != null ? req.entityName : null);
            out.add(r);
        }
        return out;
    }
}
