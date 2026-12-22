/**
 * Runtime Discovery Catalog Service backed by Service_Data_Entity__mdt, Service_Data_Field__mdt,
 * Service_Data_Relationship__mdt, and Service_Data_Operation__mdt.
 *
 * Every configured object, field, and lookup relationship is validated live against
 * Schema.getGlobalDescribe() and runtime user CRUD/FLS before being exposed to the agent.
 */
public with sharing class ServiceDataCatalogService {

    public class ApprovedEntity {
        public String apiName;
        public String label;
        public String publicRefField;
        public String defaultSortField;
        public String defaultSortDirection;
        public String description;
        public Schema.DescribeSObjectResult sobjectDescribe;
    }

    public class ApprovedField {
        public String entityApiName;
        public String apiName;
        public String label;
        public String dataType;
        public Boolean filterable;
        public Boolean sortable;
        public Set<String> supportedOperators;
        public String businessMeaning;
        public Schema.DescribeFieldResult fieldDescribe;
    }

    public class ApprovedRelationship {
        public String fromEntity;
        public String toEntity;
        public String lookupField;
        public String meaning;
    }

    /**
     * Returns compact catalog overview (when entityName & operationName are blank) or
     * full validated field/relationship/operation details on demand.
     */
    public static String discoverAsJson(
        ServiceDataAuthService.Audience audience,
        String entityName,
        String operationName
    ) {
        Map<String, Object> payload = new Map<String, Object>();
        payload.put('audience', audience == ServiceDataAuthService.Audience.EMPLOYEE ? 'Employee' : 'Customer');
        payload.put('timezone', UserInfo.getTimeZone().getID());
        payload.put('today', String.valueOf(Date.today()));
        payload.put('supportedRelativeDates', new List<String>{
            'TODAY', 'YESTERDAY', 'THIS_WEEK', 'LAST_WEEK', 'THIS_MONTH', 'LAST_MONTH', 'LAST_N_DAYS:30'
        });

        // Detailed single-entity discovery
        if (String.isNotBlank(entityName)) {
            ApprovedEntity ent = getApprovedEntity(entityName, audience);
            if (ent == null) {
                payload.put('found', false);
                payload.put('error', 'Entity "' + entityName + '" is not available or not accessible for this audience.');
                return JSON.serialize(payload);
            }
            payload.put('found', true);
            payload.put('entity', new Map<String, Object>{
                'apiName' => ent.apiName,
                'label' => ent.label,
                'publicRefField' => ent.publicRefField,
                'defaultSortField' => ent.defaultSortField,
                'defaultSortDirection' => ent.defaultSortDirection,
                'description' => ent.description
            });

            List<Map<String, Object>> fieldList = new List<Map<String, Object>>();
            for (ApprovedField f : getApprovedFields(ent.apiName, audience).values()) {
                fieldList.add(new Map<String, Object>{
                    'apiName' => f.apiName,
                    'label' => f.label,
                    'dataType' => f.dataType,
                    'filterable' => f.filterable,
                    'sortable' => f.sortable,
                    'operators' => new List<String>(f.supportedOperators),
                    'meaning' => f.businessMeaning
                });
            }
            payload.put('fields', fieldList);

            List<Map<String, Object>> relList = new List<Map<String, Object>>();
            for (ApprovedRelationship rel : getRelationshipsForEntity(ent.apiName, audience)) {
                Boolean isOutgoing = rel.fromEntity.equalsIgnoreCase(ent.apiName);
                relList.add(new Map<String, Object>{
                    'direction' => isOutgoing ? 'PARENT' : 'CHILD',
                    'relatedEntity' => isOutgoing ? rel.toEntity : rel.fromEntity,
                    'lookupField' => rel.lookupField,
                    'meaning' => rel.meaning
                });
            }
            payload.put('relationships', relList);
            payload.put('queryPlanSyntax', 'Use relatedLookups:[{entity,relationshipField,direction,fields:[],nestedLookups:[]}] to traverse relationships (do NOT put lookup ID fields like AccountId or CaseId in fields or filters; filter by fields listed above using {field,operator,value}).');
            return JSON.serialize(payload);
        }

        // Detailed external operation discovery
        if (String.isNotBlank(operationName)) {
            for (Service_Data_Operation__mdt op : Service_Data_Operation__mdt.getAll().values()) {
                if (op.Is_Active__c && ServiceDataAuthService.audienceMatches(op.Audience__c, audience)
                    && op.Operation_Name__c != null && op.Operation_Name__c.equalsIgnoreCase(operationName.trim())) {
                    payload.put('found', true);
                    payload.put('operation', new Map<String, Object>{
                        'name' => op.Operation_Name__c,
                        'label' => op.MasterLabel,
                        'acceptsEntities' => op.Accepts_Entities__c,
                        'inputs' => op.Inputs_Description__c,
                        'outputs' => op.Outputs_Description__c,
                        'meaning' => op.Business_Meaning__c,
                        'isSimulated' => op.Is_Simulated__c
                    });
                    return JSON.serialize(payload);
                }
            }
            payload.put('found', false);
            payload.put('error', 'External operation "' + operationName + '" is not available for this audience.');
            return JSON.serialize(payload);
        }

        // Compact catalog overview (entities + external operations + domain guidance)
        List<Map<String, Object>> entities = new List<Map<String, Object>>();
        for (ApprovedEntity e : getAllApprovedEntities(audience).values()) {
            entities.add(new Map<String, Object>{
                'apiName' => e.apiName,
                'label' => e.label,
                'publicRefField' => e.publicRefField,
                'summary' => e.description
            });
        }
        payload.put('entities', entities);

        List<Map<String, Object>> ops = new List<Map<String, Object>>();
        for (Service_Data_Operation__mdt op : Service_Data_Operation__mdt.getAll().values()) {
            if (op.Is_Active__c && ServiceDataAuthService.audienceMatches(op.Audience__c, audience)) {
                ops.add(new Map<String, Object>{
                    'name' => op.Operation_Name__c,
                    'acceptsEntities' => op.Accepts_Entities__c,
                    'isSimulated' => op.Is_Simulated__c,
                    'summary' => op.Business_Meaning__c
                });
            }
        }
        payload.put('externalOperations', ops);
        if (audience == ServiceDataAuthService.Audience.EMPLOYEE) {
            payload.put('dynamicDiscoveryNote',
                'Employee audience supports dynamic org-wide discovery for ANY accessible Salesforce object (e.g., Opportunity, Lead, Product2, Contract, Task, or custom __c objects) AND external-system Custom Metadata Types (e.g., Mock_Carrier_Event__mdt). Call DiscoverServiceData with entityName="<ObjectApiName>" to inspect its live accessible fields before querying.');
            payload.put('externalSystemMetadataTypes', new List<Map<String, Object>>{
                new Map<String, Object>{
                    'apiName' => 'Mock_Carrier_Event__mdt',
                    'label' => 'Simulated External Carrier System',
                    'joinKey' => 'Replacement_Order_Ref__c (matches Order.PoNumber)',
                    'summary' => 'External carrier tracking & ETA records stored in Custom Metadata; queryable directly or via LookupCarrierStatus.'
                }
            });
        }
        payload.put('usageNote', 'Call DiscoverServiceData with entityName or operationName to inspect exact fields, operators, and relationships before building a query plan.');
        return JSON.serialize(payload);
    }

    public static Map<String, ApprovedEntity> getAllApprovedEntities(ServiceDataAuthService.Audience audience) {
        Map<String, ApprovedEntity> result = new Map<String, ApprovedEntity>();
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
        for (Service_Data_Entity__mdt m : Service_Data_Entity__mdt.getAll().values()) {
            if (!m.Is_Active__c || !ServiceDataAuthService.audienceMatches(m.Audience__c, audience)) {
                continue;
            }
            Schema.SObjectType st = gd.get(m.Object_Api_Name__c);
            if (st == null) continue;
            Schema.DescribeSObjectResult d = st.getDescribe();
            if (!d.isAccessible() || !d.isQueryable()) continue;

            ApprovedEntity ae = new ApprovedEntity();
            ae.apiName = d.getName();
            ae.label = String.isNotBlank(m.MasterLabel) ? m.MasterLabel : d.getLabel();
            ae.publicRefField = m.Public_Ref_Field__c;
            ae.defaultSortField = m.Default_Sort_Field__c;
            ae.defaultSortDirection = String.isNotBlank(m.Default_Sort_Direction__c) ? m.Default_Sort_Direction__c.toUpperCase() : 'DESC';
            ae.description = m.Business_Description__c;
            ae.sobjectDescribe = d;
            result.put(ae.apiName.toLowerCase(), ae);
        }
        return result;
    }

    public static ApprovedEntity getApprovedEntity(String entityApiName, ServiceDataAuthService.Audience audience) {
        if (String.isBlank(entityApiName)) return null;
        String key = entityApiName.trim().toLowerCase();
        ApprovedEntity curated = getAllApprovedEntities(audience).get(key);
        if (curated != null) return curated;

        // Employee audience: allow dynamic org-wide discovery of any accessible, queryable sObject (including Opportunity & __mdt external systems)
        if (audience == ServiceDataAuthService.Audience.EMPLOYEE) {
            Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
            Schema.SObjectType st = gd.get(entityApiName.trim());
            if (st == null) {
                for (String sName : gd.keySet()) {
                    if (sName.equalsIgnoreCase(entityApiName.trim())) {
                        st = gd.get(sName);
                        break;
                    }
                }
            }
            if (st == null) return null;
            Schema.DescribeSObjectResult d = st.getDescribe();
            if (!d.isAccessible() || !d.isQueryable()) return null;

            Map<String, Schema.SObjectField> fmap = d.fields.getMap();
            String refField = 'Id';
            for (String candidate : new List<String>{ 'Name', 'DeveloperName', 'MasterLabel', 'Subject', 'CaseNumber', 'OrderNumber' }) {
                if (fmap.containsKey(candidate) && fmap.get(candidate).getDescribe().isAccessible()) {
                    refField = fmap.get(candidate).getDescribe().getName();
                    break;
                }
            }
            String sortField = 'Id';
            for (String candidate : new List<String>{ 'LastModifiedDate', 'CreatedDate', 'CloseDate', 'MasterLabel', 'Name' }) {
                if (fmap.containsKey(candidate) && fmap.get(candidate).getDescribe().isAccessible() && fmap.get(candidate).getDescribe().isSortable()) {
                    sortField = fmap.get(candidate).getDescribe().getName();
                    break;
                }
            }

            ApprovedEntity ae = new ApprovedEntity();
            ae.apiName = d.getName();
            ae.label = d.getLabel();
            ae.publicRefField = refField;
            ae.defaultSortField = sortField;
            ae.defaultSortDirection = 'DESC';
            ae.description = d.getName().endsWithIgnoreCase('__mdt')
                ? 'External-system Custom Metadata Type discovered dynamically at runtime.'
                : 'Salesforce org object discovered dynamically at runtime via Schema Describe (FLS & sharing enforced).';
            ae.sobjectDescribe = d;
            return ae;
        }
        return null;
    }

    public static Map<String, ApprovedField> getApprovedFields(String entityApiName, ServiceDataAuthService.Audience audience) {
        Map<String, ApprovedField> result = new Map<String, ApprovedField>();
        ApprovedEntity ent = getApprovedEntity(entityApiName, audience);
        if (ent == null) return result;

        Map<String, Schema.SObjectField> schemaFields = ent.sobjectDescribe.fields.getMap();
        for (Service_Data_Field__mdt fm : Service_Data_Field__mdt.getAll().values()) {
            if (!fm.Is_Active__c || !ServiceDataAuthService.audienceMatches(fm.Audience__c, audience)) {
                continue;
            }
            if (fm.Entity_Api_Name__c == null || !fm.Entity_Api_Name__c.equalsIgnoreCase(ent.apiName)) {
                continue;
            }
            Schema.SObjectField sf = schemaFields.get(fm.Field_Api_Name__c);
            if (sf == null) continue;
            Schema.DescribeFieldResult fd = sf.getDescribe();
            if (!fd.isAccessible()) continue;

            ApprovedField af = new ApprovedField();
            af.entityApiName = ent.apiName;
            af.apiName = fd.getName();
            af.label = String.isNotBlank(fm.MasterLabel) ? fm.MasterLabel : fd.getLabel();
            af.dataType = String.valueOf(fd.getType());
            af.filterable = fm.Is_Filterable__c && fd.isFilterable();
            af.sortable = fm.Is_Sortable__c && fd.isSortable();
            af.supportedOperators = new Set<String>();
            if (String.isNotBlank(fm.Supported_Operators__c)) {
                for (String op : fm.Supported_Operators__c.split(',')) {
                    if (String.isNotBlank(op)) af.supportedOperators.add(op.trim().toUpperCase());
                }
            }
            af.businessMeaning = fm.Business_Meaning__c;
            af.fieldDescribe = fd;
            result.put(af.apiName.toLowerCase(), af);
        }

        // Dynamic field discovery for Employee org-wide objects (e.g., Opportunity, Lead, __mdt) not in curated CMDT
        if (result.isEmpty() && audience == ServiceDataAuthService.Audience.EMPLOYEE) {
            for (Schema.SObjectField sf : schemaFields.values()) {
                Schema.DescribeFieldResult fd = sf.getDescribe();
                if (!fd.isAccessible()) continue;
                String fName = fd.getName();
                Schema.DisplayType dt = fd.getType();
                if (fName == 'Id' || dt == Schema.DisplayType.ADDRESS || dt == Schema.DisplayType.LOCATION
                    || dt == Schema.DisplayType.BASE64 || dt == Schema.DisplayType.DATACATEGORYGROUPREFERENCE) {
                    continue;
                }
                ApprovedField af = new ApprovedField();
                af.entityApiName = ent.apiName;
                af.apiName = fName;
                af.label = fd.getLabel();
                af.dataType = String.valueOf(dt);
                af.filterable = fd.isFilterable();
                af.sortable = fd.isSortable();
                af.supportedOperators = defaultOperatorsForType(dt);
                af.businessMeaning = fd.getInlineHelpText() != null ? fd.getInlineHelpText() : fd.getLabel();
                af.fieldDescribe = fd;
                result.put(fName.toLowerCase(), af);
                if (result.size() >= 40) break;
            }
        }
        return result;
    }

    private static Set<String> defaultOperatorsForType(Schema.DisplayType dt) {
        if (dt == Schema.DisplayType.DATE || dt == Schema.DisplayType.DATETIME
            || dt == Schema.DisplayType.CURRENCY || dt == Schema.DisplayType.DOUBLE
            || dt == Schema.DisplayType.INTEGER || dt == Schema.DisplayType.LONG
            || dt == Schema.DisplayType.PERCENT) {
            return new Set<String>{ 'EQ', 'NEQ', 'GT', 'GTE', 'LT', 'LTE' };
        }
        if (dt == Schema.DisplayType.BOOLEAN) {
            return new Set<String>{ 'EQ', 'NEQ' };
        }
        if (dt == Schema.DisplayType.REFERENCE || dt == Schema.DisplayType.ID) {
            return new Set<String>{ 'EQ', 'NEQ', 'IN' };
        }
        return new Set<String>{ 'EQ', 'NEQ', 'IN', 'CONTAINS', 'STARTS_WITH' };
    }

    public static List<ApprovedRelationship> getRelationshipsForEntity(String entityApiName, ServiceDataAuthService.Audience audience) {
        List<ApprovedRelationship> out = new List<ApprovedRelationship>();
        Map<String, ApprovedEntity> approvedEntities = getAllApprovedEntities(audience);
        if (String.isBlank(entityApiName) || !approvedEntities.containsKey(entityApiName.trim().toLowerCase())) {
            return out;
        }
        for (Service_Data_Relationship__mdt rm : Service_Data_Relationship__mdt.getAll().values()) {
            if (!rm.Is_Active__c || !ServiceDataAuthService.audienceMatches(rm.Audience__c, audience)) continue;
            ApprovedEntity fromEnt = approvedEntities.get(rm.From_Entity__c.toLowerCase());
            ApprovedEntity toEnt = approvedEntities.get(rm.To_Entity__c.toLowerCase());
            if (fromEnt == null || toEnt == null) continue;

            // Validate lookup field exists & is accessible on From_Entity
            Schema.SObjectField lf = fromEnt.sobjectDescribe.fields.getMap().get(rm.Lookup_Field__c);
            if (lf == null || !lf.getDescribe().isAccessible()) continue;

            if (fromEnt.apiName.equalsIgnoreCase(entityApiName) || toEnt.apiName.equalsIgnoreCase(entityApiName)) {
                ApprovedRelationship ar = new ApprovedRelationship();
                ar.fromEntity = fromEnt.apiName;
                ar.toEntity = toEnt.apiName;
                ar.lookupField = lf.getDescribe().getName();
                ar.meaning = rm.Relationship_Meaning__c;
                out.add(ar);
            }
        }
        return out;
    }

    public static ApprovedRelationship findApprovedRelationship(
        String parentOrSourceEntity,
        String relatedEntity,
        String lookupField,
        String direction,
        ServiceDataAuthService.Audience audience
    ) {
        if (String.isBlank(parentOrSourceEntity) || String.isBlank(relatedEntity)) return null;
        String dir = String.isBlank(direction) ? '' : direction.trim().toUpperCase();
        for (ApprovedRelationship ar : getRelationshipsForEntity(parentOrSourceEntity, audience)) {
            Boolean match = false;
            if (dir == 'CHILD' && ar.toEntity.equalsIgnoreCase(parentOrSourceEntity) && ar.fromEntity.equalsIgnoreCase(relatedEntity)) {
                match = true;
            } else if (dir == 'PARENT' && ar.fromEntity.equalsIgnoreCase(parentOrSourceEntity) && ar.toEntity.equalsIgnoreCase(relatedEntity)) {
                match = true;
            } else if (String.isBlank(dir) &&
                ((ar.toEntity.equalsIgnoreCase(parentOrSourceEntity) && ar.fromEntity.equalsIgnoreCase(relatedEntity)) ||
                 (ar.fromEntity.equalsIgnoreCase(parentOrSourceEntity) && ar.toEntity.equalsIgnoreCase(relatedEntity)))) {
                match = true;
            }
            if (match && (String.isBlank(lookupField) || ar.lookupField.equalsIgnoreCase(lookupField.trim()))) {
                return ar;
            }
        }
        return null;
    }
}
