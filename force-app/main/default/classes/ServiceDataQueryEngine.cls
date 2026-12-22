/**
 * Validated, structured Salesforce query engine for Customer Service Data Explorer.
 *
 * Security guarantees:
 *  - NEVER accepts or executes raw SOQL from the LLM.
 *  - Validates every entity, field, relationship, operator, and value against ServiceDataCatalogService + Schema Describe.
 *  - Binds ALL filter values via Database.queryWithBinds(..., AccessLevel.USER_MODE).
 *  - Enforces server-side Customer entitlement predicates on BOTH primary and every related-record query.
 *  - Strips raw Salesforce IDs from customer payloads; returns safe public references and stable display order (1..N).
 *  - Resolves relative date keywords (TODAY, LAST_MONTH, THIS_MONTH, LAST_N_DAYS:N) using UserInfo.getTimeZone().
 */
public with sharing class ServiceDataQueryEngine {

    public static final Integer MAX_LIMIT = 25;
    public static final Integer DEFAULT_LIMIT = 10;

    public class QueryOutcome {
        public Boolean success;
        public String sourceStatus; // OK, EMPTY, UNAVAILABLE, VALIDATION_ERROR, UNAUTHORIZED
        public String entity;
        public Integer totalReturned;
        public Boolean truncated;
        public List<String> restrictedFields;
        public List<Map<String, Object>> records;
        public String errorMessage;
        public String executedPlanSummary;
    }

    public static QueryOutcome executePlanJson(String queryPlanJson, ServiceDataAuthService.AuthContext auth) {
        QueryOutcome out = new QueryOutcome();
        out.success = false;
        out.totalReturned = 0;
        out.truncated = false;
        out.restrictedFields = new List<String>();
        out.records = new List<Map<String, Object>>();

        if (auth == null || !auth.isAuthorized) {
            out.sourceStatus = 'UNAUTHORIZED';
            out.errorMessage = auth != null && String.isNotBlank(auth.denialReason)
                ? auth.denialReason
                : 'Caller is not authorized to query records.';
            return out;
        }
        if (String.isBlank(queryPlanJson)) {
            out.sourceStatus = 'VALIDATION_ERROR';
            out.errorMessage = 'queryPlanJson is required. Provide a JSON object with entity, fields, optional filters, sortBy, and limit.';
            return out;
        }

        Map<String, Object> plan;
        try {
            plan = (Map<String, Object>) JSON.deserializeUntyped(queryPlanJson);
        } catch (Exception ex) {
            out.sourceStatus = 'VALIDATION_ERROR';
            out.errorMessage = 'Invalid JSON in queryPlanJson: ' + ex.getMessage();
            return out;
        }

        String entityName = (String) plan.get('entity');
        ServiceDataCatalogService.ApprovedEntity ent = ServiceDataCatalogService.getApprovedEntity(entityName, auth.audience);
        if (ent == null) {
            out.sourceStatus = 'VALIDATION_ERROR';
            out.errorMessage = 'Entity "' + entityName + '" is not approved or not accessible for this audience.';
            return out;
        }
        out.entity = ent.apiName;

        Map<String, ServiceDataCatalogService.ApprovedField> approvedFields =
            ServiceDataCatalogService.getApprovedFields(ent.apiName, auth.audience);

        // 1. Validate requested fields (always include Id internally & publicRefField for display)
        Set<String> selectFields = new Set<String>{ 'Id' };
        List<String> displayFields = new List<String>();
        if (approvedFields.containsKey(ent.publicRefField.toLowerCase())) {
            selectFields.add(approvedFields.get(ent.publicRefField.toLowerCase()).apiName);
            displayFields.add(approvedFields.get(ent.publicRefField.toLowerCase()).apiName);
        }

        List<Object> rawFields = (List<Object>) plan.get('fields');
        if (rawFields != null && !rawFields.isEmpty()) {
            for (Object rf : rawFields) {
                String fn = String.valueOf(rf).trim();
                if (String.isBlank(fn)) continue;
                ServiceDataCatalogService.ApprovedField af = approvedFields.get(fn.toLowerCase());
                if (af == null) {
                    out.restrictedFields.add(fn);
                } else {
                    selectFields.add(af.apiName);
                    if (!displayFields.contains(af.apiName)) displayFields.add(af.apiName);
                }
            }
        } else {
            // Default to up to 6 approved fields if none explicitly listed
            for (ServiceDataCatalogService.ApprovedField af : approvedFields.values()) {
                selectFields.add(af.apiName);
                if (!displayFields.contains(af.apiName)) displayFields.add(af.apiName);
                if (displayFields.size() >= 6) break;
            }
        }

        // Also select any parent lookup fields required by relatedLookups
        List<Object> relatedPlans = (List<Object>) plan.get('relatedLookups');
        List<Map<String, Object>> validatedRelated = new List<Map<String, Object>>();
        if (relatedPlans != null) {
            for (Object rpObj : relatedPlans) {
                Map<String, Object> rp = (Map<String, Object>) rpObj;
                String relEntName = (String) rp.get('entity');
                String relField = (String) rp.get('relationshipField');
                String relDir = (String) rp.get('direction');
                ServiceDataCatalogService.ApprovedRelationship ar =
                    ServiceDataCatalogService.findApprovedRelationship(ent.apiName, relEntName, relField, relDir, auth.audience);
                if (ar == null) {
                    out.sourceStatus = 'VALIDATION_ERROR';
                    out.errorMessage = 'Relationship from ' + ent.apiName + ' to ' + relEntName + ' is not approved for this audience.';
                    return out;
                }
                Boolean isParent = ar.fromEntity.equalsIgnoreCase(ent.apiName);
                if (isParent) {
                    selectFields.add(ar.lookupField);
                }
                Map<String, Object> entry = new Map<String, Object>(rp);
                entry.put('_approvedRel', ar);
                entry.put('_resolvedDirection', isParent ? 'PARENT' : 'CHILD');
                validatedRelated.add(entry);
            }
        }

        // 2. Validate filters & build bound WHERE clauses
        Map<String, Object> binds = new Map<String, Object>();
        List<String> whereClauses = new List<String>();

        String entitlementClause = buildCustomerEntitlementClause(ent.apiName, auth, binds, 'ent');
        if (String.isNotBlank(entitlementClause)) {
            whereClauses.add(entitlementClause);
        }

        List<Object> rawFilters = (List<Object>) plan.get('filters');
        if (rawFilters != null) {
            Integer idx = 0;
            for (Object fltObj : rawFilters) {
                Map<String, Object> flt = (Map<String, Object>) fltObj;
                String fErr = appendValidatedFilter(flt, approvedFields, whereClauses, binds, 'b' + idx);
                if (fErr != null) {
                    out.sourceStatus = 'VALIDATION_ERROR';
                    out.errorMessage = fErr;
                    return out;
                }
                idx++;
            }
        }

        // 3. Validate sorting & bounded limit (+1 fetch to detect truncation accurately)
        String sortBy = (String) plan.get('sortBy');
        String sortCol = ent.defaultSortField;
        if (String.isNotBlank(sortBy)) {
            ServiceDataCatalogService.ApprovedField sf = approvedFields.get(sortBy.trim().toLowerCase());
            if (sf == null || !sf.sortable) {
                out.sourceStatus = 'VALIDATION_ERROR';
                out.errorMessage = 'Sort field "' + sortBy + '" is not approved or not sortable on ' + ent.apiName + '.';
                return out;
            }
            sortCol = sf.apiName;
        }
        String rawDir = (String) plan.get('sortDirection');
        String sortDir = (String.isNotBlank(rawDir) && rawDir.trim().toUpperCase() == 'ASC') ? 'ASC' :
                         (String.isNotBlank(rawDir) && rawDir.trim().toUpperCase() == 'DESC') ? 'DESC' : ent.defaultSortDirection;

        Integer requestedLimit = DEFAULT_LIMIT;
        if (plan.get('limit') != null) {
            try {
                requestedLimit = Integer.valueOf(String.valueOf(plan.get('limit')));
            } catch (Exception ignored) {
                requestedLimit = DEFAULT_LIMIT;
            }
        }
        requestedLimit = Math.max(1, Math.min(MAX_LIMIT, requestedLimit));
        Integer fetchLimit = requestedLimit + 1;

        String soql = 'SELECT ' + String.join(new List<String>(selectFields), ', ') +
            ' FROM ' + ent.apiName +
            (whereClauses.isEmpty() ? '' : ' WHERE ' + String.join(whereClauses, ' AND ')) +
            ' ORDER BY ' + sortCol + ' ' + sortDir + ', Id ASC' +
            ' LIMIT ' + fetchLimit;

        List<SObject> rows;
        try {
            rows = Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
        } catch (Exception ex) {
            out.sourceStatus = 'UNAVAILABLE';
            out.errorMessage = 'Salesforce query could not be completed under current permissions: ' + ex.getMessage();
            return out;
        }

        if (rows.size() > requestedLimit) {
            out.truncated = true;
            List<SObject> trimmed = new List<SObject>();
            for (Integer i = 0; i < requestedLimit; i++) trimmed.add(rows[i]);
            rows = trimmed;
        }

        // 4. Execute approved related-record lookups with strict server-side entitlement enforcement
        Map<Id, Map<String, Object>> relatedByPrimaryId = new Map<Id, Map<String, Object>>();
        if (!rows.isEmpty() && !validatedRelated.isEmpty()) {
            for (Map<String, Object> rp : validatedRelated) {
                executeRelatedLookup(rows, rp, auth, relatedByPrimaryId);
            }
        }

        // 5. Serialize safe display rows (strip Salesforce IDs for Customers; keep stable 1..N ordering)
        Integer pos = 1;
        for (SObject rec : rows) {
            Map<String, Object> rowMap = new Map<String, Object>();
            rowMap.put('position', pos);
            rowMap.put('entity', ent.apiName);
            Object pubRef = rec.get(ent.publicRefField);
            rowMap.put('publicRef', pubRef != null ? String.valueOf(pubRef) : '');

            Map<String, Object> fldVals = new Map<String, Object>();
            for (String fn : displayFields) {
                Object val = rec.get(fn);
                if (val != null) {
                    fldVals.put(fn, formatFieldValue(val));
                }
            }
            rowMap.put('fields', fldVals);

            if (relatedByPrimaryId.containsKey(rec.Id)) {
                rowMap.put('related', relatedByPrimaryId.get(rec.Id));
            }
            out.records.add(rowMap);
            pos++;
        }

        out.totalReturned = out.records.size();
        out.success = true;
        out.sourceStatus = out.totalReturned > 0 ? 'OK' : 'EMPTY';
        out.executedPlanSummary = ent.apiName + ' (' + String.join(displayFields, ', ') + '), returned ' + out.totalReturned + (out.truncated ? ' (truncated)' : '');
        return out;
    }

    private static void executeRelatedLookup(
        List<SObject> primaryRows,
        Map<String, Object> relPlan,
        ServiceDataAuthService.AuthContext auth,
        Map<Id, Map<String, Object>> relatedByPrimaryId
    ) {
        ServiceDataCatalogService.ApprovedRelationship ar =
            (ServiceDataCatalogService.ApprovedRelationship) relPlan.get('_approvedRel');
        String dir = (String) relPlan.get('_resolvedDirection');
        String targetEntityName = dir == 'PARENT' ? ar.toEntity : ar.fromEntity;

        ServiceDataCatalogService.ApprovedEntity targetEnt =
            ServiceDataCatalogService.getApprovedEntity(targetEntityName, auth.audience);
        if (targetEnt == null) return;
        Map<String, ServiceDataCatalogService.ApprovedField> targetFields =
            ServiceDataCatalogService.getApprovedFields(targetEnt.apiName, auth.audience);

        Set<Id> linkIds = new Set<Id>();
        for (SObject p : primaryRows) {
            Id lid = (dir == 'PARENT') ? (Id) p.get(ar.lookupField) : p.Id;
            if (lid != null) linkIds.add(lid);
        }
        if (linkIds.isEmpty()) return;

        Set<String> selectFields = new Set<String>{ 'Id' };
        if (dir == 'CHILD') selectFields.add(ar.lookupField);
        List<String> displayFields = new List<String>();
        if (targetFields.containsKey(targetEnt.publicRefField.toLowerCase())) {
            String pr = targetFields.get(targetEnt.publicRefField.toLowerCase()).apiName;
            selectFields.add(pr);
            displayFields.add(pr);
        }

        List<Object> rawFields = (List<Object>) relPlan.get('fields');
        if (rawFields != null && !rawFields.isEmpty()) {
            for (Object rf : rawFields) {
                ServiceDataCatalogService.ApprovedField af = targetFields.get(String.valueOf(rf).trim().toLowerCase());
                if (af != null) {
                    selectFields.add(af.apiName);
                    if (!displayFields.contains(af.apiName)) displayFields.add(af.apiName);
                }
            }
        } else {
            for (ServiceDataCatalogService.ApprovedField af : targetFields.values()) {
                selectFields.add(af.apiName);
                if (!displayFields.contains(af.apiName)) displayFields.add(af.apiName);
                if (displayFields.size() >= 5) break;
            }
        }

        // Support one level of nested parent lookup (e.g., Case -> ReturnOrder -> Order)
        List<Object> nestedList = (List<Object>) relPlan.get('nestedLookups');
        Map<String, Object> nestedParentPlan = null;
        ServiceDataCatalogService.ApprovedRelationship nestedRel = null;
        if (nestedList != null && !nestedList.isEmpty()) {
            nestedParentPlan = (Map<String, Object>) nestedList[0];
            nestedRel = ServiceDataCatalogService.findApprovedRelationship(
                targetEnt.apiName,
                (String) nestedParentPlan.get('entity'),
                (String) nestedParentPlan.get('relationshipField'),
                'PARENT',
                auth.audience
            );
            if (nestedRel != null) {
                selectFields.add(nestedRel.lookupField);
            }
        }

        Map<String, Object> binds = new Map<String, Object>{ 'linkIds' => linkIds };
        List<String> whereClauses = new List<String>{
            (dir == 'PARENT' ? 'Id' : ar.lookupField) + ' IN :linkIds'
        };
        String entClause = buildCustomerEntitlementClause(targetEnt.apiName, auth, binds, 'relEnt');
        if (String.isNotBlank(entClause)) {
            whereClauses.add(entClause);
        }

        List<Object> relFilters = (List<Object>) relPlan.get('filters');
        if (relFilters != null) {
            Integer idx = 0;
            for (Object fObj : relFilters) {
                appendValidatedFilter((Map<String, Object>) fObj, targetFields, whereClauses, binds, 'rb' + idx);
                idx++;
            }
        }

        String soql = 'SELECT ' + String.join(new List<String>(selectFields), ', ') +
            ' FROM ' + targetEnt.apiName +
            ' WHERE ' + String.join(whereClauses, ' AND ') +
            ' ORDER BY ' + targetEnt.defaultSortField + ' ' + targetEnt.defaultSortDirection +
            ' LIMIT 50';

        List<SObject> relRows = Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);

        // Execute nested parent lookup if requested (e.g., ReturnOrder -> Order for Order.PoNumber)
        Map<Id, Map<String, Object>> nestedByTargetId = new Map<Id, Map<String, Object>>();
        if (nestedRel != null && !relRows.isEmpty()) {
            Map<String, Object> np = new Map<String, Object>(nestedParentPlan);
            np.put('_approvedRel', nestedRel);
            np.put('_resolvedDirection', 'PARENT');
            executeRelatedLookup(relRows, np, auth, nestedByTargetId);
        }

        Map<Id, List<Map<String, Object>>> grouped = new Map<Id, List<Map<String, Object>>>();
        for (SObject rr : relRows) {
            Id keyId = (dir == 'PARENT') ? rr.Id : (Id) rr.get(ar.lookupField);
            if (!grouped.containsKey(keyId)) grouped.put(keyId, new List<Map<String, Object>>());

            Map<String, Object> rm = new Map<String, Object>();
            rm.put('entity', targetEnt.apiName);
            Object pr = rr.get(targetEnt.publicRefField);
            rm.put('publicRef', pr != null ? String.valueOf(pr) : '');
            Map<String, Object> fv = new Map<String, Object>();
            for (String fn : displayFields) {
                Object v = rr.get(fn);
                if (v != null) fv.put(fn, formatFieldValue(v));
            }
            rm.put('fields', fv);
            if (nestedByTargetId.containsKey(rr.Id)) {
                rm.put('related', nestedByTargetId.get(rr.Id));
            }
            grouped.get(keyId).add(rm);
        }

        for (SObject p : primaryRows) {
            Id lookupKey = (dir == 'PARENT') ? (Id) p.get(ar.lookupField) : p.Id;
            if (lookupKey != null && grouped.containsKey(lookupKey)) {
                if (!relatedByPrimaryId.containsKey(p.Id)) {
                    relatedByPrimaryId.put(p.Id, new Map<String, Object>());
                }
                relatedByPrimaryId.get(p.Id).put(targetEnt.apiName, grouped.get(lookupKey));
            }
        }
    }

    /**
     * Injects mandatory server-side Customer ownership predicates so a Customer can NEVER read another customer's records.
     */
    public static String buildCustomerEntitlementClause(
        String entityApiName,
        ServiceDataAuthService.AuthContext auth,
        Map<String, Object> binds,
        String prefix
    ) {
        if (auth.audience != ServiceDataAuthService.Audience.CUSTOMER) {
            return null;
        }
        String cKey = prefix + 'ContactId';
        String aKey = prefix + 'AccountId';
        binds.put(cKey, auth.contactId);
        if (auth.accountId != null) {
            binds.put(aKey, auth.accountId);
        }

        if (entityApiName == 'Case' || entityApiName == 'ReturnOrder' || entityApiName == 'Asset') {
            return auth.accountId != null
                ? '(ContactId = :' + cKey + ' OR AccountId = :' + aKey + ')'
                : 'ContactId = :' + cKey;
        }
        if (entityApiName == 'Order') {
            return auth.accountId != null
                ? '(ShipToContactId = :' + cKey + ' OR AccountId = :' + aKey + ')'
                : 'ShipToContactId = :' + cKey;
        }
        return 'Id = null';
    }

    private static String appendValidatedFilter(
        Map<String, Object> flt,
        Map<String, ServiceDataCatalogService.ApprovedField> approvedFields,
        List<String> whereClauses,
        Map<String, Object> binds,
        String bindKey
    ) {
        if (flt == null) return null;
        String fieldName = (String) flt.get('field');
        String op = (String) flt.get('operator');
        Object rawVal = flt.get('value');

        if (String.isBlank(fieldName) || String.isBlank(op)) {
            return 'Each filter must specify both field and operator.';
        }
        ServiceDataCatalogService.ApprovedField af = approvedFields.get(fieldName.trim().toLowerCase());
        if (af == null || !af.filterable) {
            return 'Field "' + fieldName + '" is not filterable or not accessible.';
        }
        String normOp = op.trim().toUpperCase();
        if (!af.supportedOperators.contains(normOp)) {
            return 'Operator "' + normOp + '" is not supported on ' + af.entityApiName + '.' + af.apiName + '.';
        }

        if (normOp == 'IS_NULL') {
            Boolean wantNull = (rawVal == null || String.valueOf(rawVal).equalsIgnoreCase('true'));
            whereClauses.add(af.apiName + (wantNull ? ' = null' : ' != null'));
            return null;
        }

        if (normOp == 'DATE_RANGE') {
            return appendRelativeDateClause(af, String.valueOf(rawVal), whereClauses, binds, bindKey);
        }

        if (normOp == 'IN') {
            List<String> vals = new List<String>();
            if (rawVal instanceof List<Object>) {
                for (Object o : (List<Object>) rawVal) vals.add(String.valueOf(o));
            } else if (rawVal != null) {
                for (String s : String.valueOf(rawVal).split(',')) vals.add(s.trim());
            }
            if (vals.isEmpty()) return 'IN filter on ' + af.apiName + ' requires at least one value.';
            binds.put(bindKey, vals);
            whereClauses.add(af.apiName + ' IN :' + bindKey);
            return null;
        }

        if (normOp == 'CONTAINS') {
            String needle = '%' + String.valueOf(rawVal ?? '').trim() + '%';
            binds.put(bindKey, needle);
            whereClauses.add(af.apiName + ' LIKE :' + bindKey);
            return null;
        }

        Object typedVal;
        try {
            typedVal = coerceValue(af.fieldDescribe.getType(), rawVal);
        } catch (Exception ex) {
            return 'Invalid value for ' + af.apiName + ' (' + af.dataType + '): ' + ex.getMessage();
        }
        binds.put(bindKey, typedVal);
        whereClauses.add(af.apiName + ' ' + normOp + ' :' + bindKey);
        return null;
    }

    /**
     * Evaluates calendar relative dates deterministically in the executing user's timezone.
     */
    private static String appendRelativeDateClause(
        ServiceDataCatalogService.ApprovedField af,
        String keyword,
        List<String> whereClauses,
        Map<String, Object> binds,
        String bindKey
    ) {
        if (String.isBlank(keyword)) return 'DATE_RANGE requires a relative date keyword such as LAST_MONTH or THIS_MONTH.';
        String k = keyword.trim().toUpperCase();
        Date today = Date.today();
        Date startDate;
        Date endExclusive;

        if (k == 'TODAY') {
            startDate = today; endExclusive = today.addDays(1);
        } else if (k == 'YESTERDAY') {
            startDate = today.addDays(-1); endExclusive = today;
        } else if (k == 'THIS_WEEK') {
            startDate = today.toStartOfWeek(); endExclusive = startDate.addDays(7);
        } else if (k == 'LAST_WEEK') {
            endExclusive = today.toStartOfWeek(); startDate = endExclusive.addDays(-7);
        } else if (k == 'THIS_MONTH') {
            startDate = today.toStartOfMonth(); endExclusive = startDate.addMonths(1);
        } else if (k == 'LAST_MONTH') {
            endExclusive = today.toStartOfMonth(); startDate = endExclusive.addMonths(-1);
        } else if (k.startsWith('LAST_N_DAYS:')) {
            Integer n = Integer.valueOf(k.substringAfter('LAST_N_DAYS:'));
            startDate = today.addDays(-Math.max(1, Math.min(365, n)));
            endExclusive = today.addDays(1);
        } else {
            return 'Unsupported DATE_RANGE keyword "' + keyword + '". Supported: TODAY, YESTERDAY, THIS_WEEK, LAST_WEEK, THIS_MONTH, LAST_MONTH, LAST_N_DAYS:N.';
        }

        if (af.fieldDescribe.getType() == Schema.DisplayType.DATETIME) {
            binds.put(bindKey + 'Start', Datetime.newInstance(startDate, Time.newInstance(0, 0, 0, 0)));
            binds.put(bindKey + 'End', Datetime.newInstance(endExclusive, Time.newInstance(0, 0, 0, 0)));
        } else {
            binds.put(bindKey + 'Start', startDate);
            binds.put(bindKey + 'End', endExclusive);
        }
        whereClauses.add('(' + af.apiName + ' >= :' + bindKey + 'Start AND ' + af.apiName + ' < :' + bindKey + 'End)');
        return null;
    }

    private static Object coerceValue(Schema.DisplayType dt, Object rawVal) {
        if (rawVal == null) return null;
        if (dt == Schema.DisplayType.BOOLEAN) {
            return rawVal instanceof Boolean ? rawVal : String.valueOf(rawVal).equalsIgnoreCase('true');
        }
        if (dt == Schema.DisplayType.INTEGER) {
            return Integer.valueOf(String.valueOf(rawVal));
        }
        if (dt == Schema.DisplayType.CURRENCY || dt == Schema.DisplayType.DOUBLE || dt == Schema.DisplayType.PERCENT) {
            return Decimal.valueOf(String.valueOf(rawVal));
        }
        if (dt == Schema.DisplayType.DATE) {
            return Date.valueOf(String.valueOf(rawVal).left(10));
        }
        if (dt == Schema.DisplayType.DATETIME) {
            String s = String.valueOf(rawVal).trim();
            if (s.length() == 10) {
                return Datetime.newInstance(Date.valueOf(s), Time.newInstance(0, 0, 0, 0));
            }
            return (Datetime) JSON.deserialize('"' + s + '"', Datetime.class);
        }
        return String.valueOf(rawVal);
    }

    public static String formatFieldValue(Object val) {
        if (val == null) return '';
        if (val instanceof Datetime) {
            return ((Datetime) val).format('MMM d, yyyy h:mm a z');
        }
        if (val instanceof Date) {
            Date d = (Date) val;
            return Datetime.newInstance(d.year(), d.month(), d.day()).format('MMM d, yyyy');
        }
        if (val instanceof Decimal) {
            return '$' + ((Decimal) val).setScale(2).format();
        }
        return String.valueOf(val);
    }
}
