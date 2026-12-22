/**
 * Dynamic, unrestricted (system-mode) Salesforce query & visual analytics engine for the
 * "Ask Me Anything" Employee Agent and chat-only Utility Bar explorer.
 * Supports ANY queryable standard, custom (__c), or Custom Metadata (__mdt) sObject
 * across the org irrespective of sharing or FLS.
 */
public without sharing class AmaDynamicAnalyticsService {

    private static final Integer MAX_ROWS = 50;
    private static final List<String> PALETTE_TONES = new List<String>{
        'indigo', 'teal', 'amber', 'rose', 'emerald', 'sky'
    };

    // -------------------------------------------------------------------------
    // 1. Dynamic Data Table
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static AmaDataTableResult buildDataTable(
        String objectApiName,
        String fieldsCsv,
        String whereClause,
        String orderByClause,
        Integer rowLimit,
        String title
    ) {
        AmaDataTableResult res = new AmaDataTableResult();
        try {
            Schema.DescribeSObjectResult objDesc = resolveAccessibleObject(objectApiName);
            if (objDesc == null) {
                res.errorMessage = 'Object "' + objectApiName + '" is not accessible or does not exist.';
                return res;
            }
            res.objectApiName = objDesc.getName();
            res.title = String.isNotBlank(title) ? title : objDesc.getLabelPlural();

            Map<String, Schema.SObjectField> fieldMap = objDesc.fields.getMap();
            List<Schema.DescribeFieldResult> selectedFields = resolveFields(objDesc, fieldMap, fieldsCsv, 6);
            if (selectedFields.isEmpty()) {
                res.errorMessage = 'No accessible fields found on ' + objDesc.getName() + '.';
                return res;
            }

            Set<String> queryFieldSet = new Set<String>{ 'Id' };
            for (Schema.DescribeFieldResult df : selectedFields) {
                queryFieldSet.add(df.getName());
                AmaDataTableResult.ColumnDef col = new AmaDataTableResult.ColumnDef();
                col.apiName = df.getName();
                col.label = df.getLabel();
                col.dataType = String.valueOf(df.getType());
                res.columns.add(col);
            }

            Integer lim = (rowLimit == null || rowLimit <= 0) ? 15 : Math.min(rowLimit, MAX_ROWS);
            String soql = 'SELECT ' + String.join(new List<String>(queryFieldSet), ', ') +
                ' FROM ' + objDesc.getName();
            String safeWhere = sanitizeClause(whereClause);
            if (String.isNotBlank(safeWhere)) {
                soql += ' WHERE ' + safeWhere;
            }
            String safeOrder = sanitizeOrderBy(orderByClause, fieldMap);
            if (String.isNotBlank(safeOrder)) {
                soql += ' ORDER BY ' + safeOrder;
            } else if (fieldMap.containsKey('LastModifiedDate')) {
                soql += ' ORDER BY LastModifiedDate DESC';
            }
            soql += ' LIMIT ' + lim;

            res.soqlExecuted = soql;
            List<SObject> records = Database.query(soql);
            res.totalCount = records.size();
            res.subtitle = records.size() + ' ' + (records.size() == 1 ? objDesc.getLabel() : objDesc.getLabelPlural()) + ' loaded dynamically';

            for (SObject rec : records) {
                AmaDataTableResult.RowItem row = new AmaDataTableResult.RowItem();
                row.recordId = (String) rec.get('Id');
                row.cells = new List<AmaDataTableResult.CellValue>();
                for (Integer i = 0; i < selectedFields.size(); i++) {
                    Schema.DescribeFieldResult df = selectedFields[i];
                    Object raw = rec.get(df.getName());
                    String formatted = formatValue(raw, df.getType());
                    if (i == 0) {
                        row.primaryLabel = String.isNotBlank(formatted) ? formatted : row.recordId;
                    }
                    AmaDataTableResult.CellValue cell = new AmaDataTableResult.CellValue();
                    cell.apiName = df.getName();
                    cell.label = df.getLabel();
                    cell.value = formatted;
                    cell.isStatus = isStatusField(df.getName(), df.getType());
                    cell.tone = cell.isStatus ? resolveStatusTone(formatted) : 'neutral';
                    row.cells.add(cell);
                }
                res.rows.add(row);
            }
        } catch (Exception e) {
            res.errorMessage = 'Query error: ' + e.getMessage();
        }
        return res;
    }

    // -------------------------------------------------------------------------
    // 2. Dynamic KPI Metrics Summary
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static AmaKpiMetricsResult buildKpiMetrics(
        String objectApiName,
        String groupByField,
        String sumField,
        String whereClause,
        String title
    ) {
        AmaKpiMetricsResult res = new AmaKpiMetricsResult();
        try {
            Schema.DescribeSObjectResult objDesc = resolveAccessibleObject(objectApiName);
            if (objDesc == null) {
                res.errorMessage = 'Object "' + objectApiName + '" is not accessible.';
                return res;
            }
            res.objectApiName = objDesc.getName();
            res.title = String.isNotBlank(title) ? title : objDesc.getLabelPlural() + ' — Executive KPIs';
            Map<String, Schema.SObjectField> fieldMap = objDesc.fields.getMap();
            String safeWhere = sanitizeClause(whereClause);
            String whereSql = String.isNotBlank(safeWhere) ? ' WHERE ' + safeWhere : '';

            Schema.DescribeFieldResult sumDesc = resolveSingleField(fieldMap, sumField);
            if (sumDesc == null) {
                sumDesc = pickDefaultNumericField(fieldMap);
            }
            Schema.DescribeFieldResult groupDesc = resolveSingleField(fieldMap, groupByField);
            if (groupDesc == null) {
                groupDesc = pickDefaultGroupField(fieldMap);
            }

            List<String> aggParts = new List<String>{ 'COUNT(Id) totalCnt' };
            if (sumDesc != null) {
                aggParts.add('SUM(' + sumDesc.getName() + ') totalSum');
                aggParts.add('AVG(' + sumDesc.getName() + ') avgVal');
                aggParts.add('MAX(' + sumDesc.getName() + ') maxVal');
            }
            String aggSoql = 'SELECT ' + String.join(aggParts, ', ') +
                ' FROM ' + objDesc.getName() + whereSql;
            res.soqlExecuted = aggSoql;

            AggregateResult agg = (AggregateResult) Database.query(aggSoql)[0];
            Integer totalCount = Integer.valueOf(agg.get('totalCnt'));

            AmaKpiMetricsResult.KpiTile tTotal = new AmaKpiMetricsResult.KpiTile();
            tTotal.label = 'Total ' + objDesc.getLabelPlural();
            tTotal.formattedValue = formatInteger(totalCount);
            tTotal.badgeText = 'Live Count';
            tTotal.tone = 'indigo';
            tTotal.caption = String.isNotBlank(safeWhere) ? 'Filtered scope' : 'All accessible records';
            res.tiles.add(tTotal);

            if (sumDesc != null) {
                Boolean isCurr = sumDesc.getType() == Schema.DisplayType.CURRENCY;
                Decimal totalSum = toDecimal(agg.get('totalSum'));
                Decimal avgVal = toDecimal(agg.get('avgVal'));
                Decimal maxVal = toDecimal(agg.get('maxVal'));

                AmaKpiMetricsResult.KpiTile tSum = new AmaKpiMetricsResult.KpiTile();
                tSum.label = 'Total ' + sumDesc.getLabel();
                tSum.formattedValue = formatMetricNumber(totalSum, isCurr);
                tSum.badgeText = 'SUM';
                tSum.tone = 'emerald';
                tSum.caption = 'Across ' + totalCount + ' records';
                res.tiles.add(tSum);

                AmaKpiMetricsResult.KpiTile tAvg = new AmaKpiMetricsResult.KpiTile();
                tAvg.label = 'Average ' + sumDesc.getLabel();
                tAvg.formattedValue = formatMetricNumber(avgVal, isCurr);
                tAvg.badgeText = 'AVG';
                tAvg.tone = 'sky';
                tAvg.caption = 'Mean per record';
                res.tiles.add(tAvg);

                AmaKpiMetricsResult.KpiTile tMax = new AmaKpiMetricsResult.KpiTile();
                tMax.label = 'Top ' + sumDesc.getLabel();
                tMax.formattedValue = formatMetricNumber(maxVal, isCurr);
                tMax.badgeText = 'MAX';
                tMax.tone = 'amber';
                tMax.caption = 'Highest single record';
                res.tiles.add(tMax);
            } else if (groupDesc != null && groupDesc.isGroupable()) {
                String grpSoql = 'SELECT ' + groupDesc.getName() + ' grp, COUNT(Id) cnt FROM ' +
                    objDesc.getName() + whereSql + ' GROUP BY ' + groupDesc.getName() +
                    ' ORDER BY COUNT(Id) DESC LIMIT 3';
                res.soqlExecuted = grpSoql;
                List<AggregateResult> grpRows = Database.query(grpSoql);
                Integer idx = 1;
                for (AggregateResult gr : grpRows) {
                    String gLabel = gr.get('grp') != null ? String.valueOf(gr.get('grp')) : '(Unspecified)';
                    Integer cnt = Integer.valueOf(gr.get('cnt'));
                    Decimal pct = totalCount > 0 ? (Decimal.valueOf(cnt) * 100 / totalCount).setScale(1) : 0;
                    AmaKpiMetricsResult.KpiTile tile = new AmaKpiMetricsResult.KpiTile();
                    tile.label = gLabel;
                    tile.formattedValue = formatInteger(cnt);
                    tile.badgeText = pct + '%';
                    tile.tone = PALETTE_TONES[Math.mod(idx, PALETTE_TONES.size())];
                    tile.caption = 'Grouped by ' + groupDesc.getLabel();
                    res.tiles.add(tile);
                    idx++;
                }
            }

            res.subtitle = 'Live org analytics on ' + objDesc.getLabelPlural();
            res.summaryNote = 'Executed dynamically across all org records (system mode).';
        } catch (Exception e) {
            res.errorMessage = 'KPI query error: ' + e.getMessage();
        }
        return res;
    }

    // -------------------------------------------------------------------------
    // 3. Dynamic Bar Chart (GROUP BY Distribution)
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static AmaBarChartResult buildBarChart(
        String objectApiName,
        String groupByField,
        String aggregateFunc,
        String aggregateField,
        String whereClause,
        String title
    ) {
        AmaBarChartResult res = new AmaBarChartResult();
        try {
            Schema.DescribeSObjectResult objDesc = resolveAccessibleObject(objectApiName);
            if (objDesc == null) {
                res.errorMessage = 'Object "' + objectApiName + '" is not accessible.';
                return res;
            }
            res.objectApiName = objDesc.getName();
            Map<String, Schema.SObjectField> fieldMap = objDesc.fields.getMap();
            Schema.DescribeFieldResult grpDesc = resolveSingleField(fieldMap, groupByField);
            if (grpDesc == null || !grpDesc.isGroupable()) {
                grpDesc = pickDefaultGroupField(fieldMap);
            }
            if (grpDesc == null) {
                res.errorMessage = 'No groupable field found on ' + objDesc.getName() + '.';
                return res;
            }

            String func = String.isNotBlank(aggregateFunc) ? aggregateFunc.trim().toUpperCase() : 'COUNT';
            if (func != 'COUNT' && func != 'SUM' && func != 'AVG') {
                func = 'COUNT';
            }
            Schema.DescribeFieldResult aggDesc = resolveSingleField(fieldMap, aggregateField);
            Boolean isCurrency = false;
            String aggExpr;
            if (func == 'COUNT' || aggDesc == null) {
                aggExpr = 'COUNT(Id)';
                res.metricLabel = 'Record Count';
                func = 'COUNT';
            } else {
                aggExpr = func + '(' + aggDesc.getName() + ')';
                res.metricLabel = func + ' of ' + aggDesc.getLabel();
                isCurrency = aggDesc.getType() == Schema.DisplayType.CURRENCY;
            }

            res.title = String.isNotBlank(title) ? title : objDesc.getLabelPlural() + ' by ' + grpDesc.getLabel();
            res.subtitle = res.metricLabel + ' grouped by ' + grpDesc.getLabel();

            String safeWhere = sanitizeClause(whereClause);
            String soql = 'SELECT ' + grpDesc.getName() + ' grp, ' + aggExpr + ' val FROM ' + objDesc.getName() +
                (String.isNotBlank(safeWhere) ? ' WHERE ' + safeWhere : '') +
                ' GROUP BY ' + grpDesc.getName() +
                ' ORDER BY ' + aggExpr + ' DESC LIMIT 10';
            res.soqlExecuted = soql;

            List<AggregateResult> rows = Database.query(soql);
            Decimal maxVal = 0;
            Decimal grandTotal = 0;
            for (AggregateResult ar : rows) {
                Decimal v = toDecimal(ar.get('val'));
                if (v > maxVal) maxVal = v;
                grandTotal += v;
            }

            Integer idx = 0;
            for (AggregateResult ar : rows) {
                Decimal v = toDecimal(ar.get('val'));
                AmaBarChartResult.ChartBar bar = new AmaBarChartResult.ChartBar();
                bar.label = ar.get('grp') != null ? String.valueOf(ar.get('grp')) : '(None)';
                bar.rawValue = v;
                bar.formattedValue = func == 'COUNT' ? formatInteger(v.intValue()) : formatMetricNumber(v, isCurrency);
                bar.percentOfMax = maxVal > 0 ? (v * 100 / maxVal).setScale(1) : 0;
                bar.percentOfTotal = grandTotal > 0 ? (v * 100 / grandTotal).setScale(1) : 0;
                bar.tone = PALETTE_TONES[Math.mod(idx, PALETTE_TONES.size())];
                res.bars.add(bar);
                idx++;
            }
            res.totalLabel = func == 'COUNT' ? formatInteger(grandTotal.intValue()) + ' total' : formatMetricNumber(grandTotal, isCurrency) + ' total';
        } catch (Exception e) {
            res.errorMessage = 'Chart query error: ' + e.getMessage();
        }
        return res;
    }

    // -------------------------------------------------------------------------
    // 4. Dynamic 360° Record Spotlight
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static AmaRecordSpotlightResult buildRecordSpotlight(
        String objectApiName,
        String searchField,
        String searchValue,
        String fieldsCsv,
        String title
    ) {
        AmaRecordSpotlightResult res = new AmaRecordSpotlightResult();
        try {
            Schema.DescribeSObjectResult objDesc = resolveAccessibleObject(objectApiName);
            if (objDesc == null) {
                res.errorMessage = 'Object "' + objectApiName + '" is not accessible.';
                return res;
            }
            res.objectApiName = objDesc.getName();
            res.objectLabel = objDesc.getLabel();
            Map<String, Schema.SObjectField> fieldMap = objDesc.fields.getMap();
            List<Schema.DescribeFieldResult> selectedFields = resolveFields(objDesc, fieldMap, fieldsCsv, 10);

            Set<String> queryFields = new Set<String>{ 'Id' };
            for (Schema.DescribeFieldResult df : selectedFields) {
                queryFields.add(df.getName());
            }

            String soql = 'SELECT ' + String.join(new List<String>(queryFields), ', ') + ' FROM ' + objDesc.getName();
            if (String.isNotBlank(searchValue)) {
                Schema.DescribeFieldResult sf = resolveSingleField(fieldMap, searchField);
                if (sf == null) {
                    sf = pickPrimaryNameField(fieldMap);
                }
                if (sf != null && sf.isFilterable()) {
                    String escaped = String.escapeSingleQuotes(searchValue.trim());
                    if (sf.getType() == Schema.DisplayType.ID) {
                        soql += ' WHERE ' + sf.getName() + ' = \'' + escaped + '\'';
                    } else {
                        soql += ' WHERE ' + sf.getName() + ' LIKE \'%' + escaped + '%\'';
                    }
                }
            }
            if (fieldMap.containsKey('LastModifiedDate')) {
                soql += ' ORDER BY LastModifiedDate DESC';
            }
            soql += ' LIMIT 1';
            res.soqlExecuted = soql;

            List<SObject> recs = Database.query(soql);
            if (recs.isEmpty()) {
                res.errorMessage = 'No matching ' + objDesc.getLabel() + ' record found.';
                return res;
            }
            SObject rec = recs[0];
            res.recordId = (String) rec.get('Id');

            Schema.DescribeFieldResult nameField = pickPrimaryNameField(fieldMap);
            String primaryVal = (nameField != null && queryFields.contains(nameField.getName()) && rec.get(nameField.getName()) != null)
                ? String.valueOf(rec.get(nameField.getName()))
                : res.recordId;
            res.title = String.isNotBlank(title) ? title : primaryVal;
            res.subtitle = objDesc.getLabel() + ' Spotlight';

            for (Schema.DescribeFieldResult df : selectedFields) {
                String formatted = formatValue(rec.get(df.getName()), df.getType());
                if (String.isBlank(res.statusBadge) && isStatusField(df.getName(), df.getType()) && String.isNotBlank(formatted)) {
                    res.statusBadge = formatted;
                    res.statusTone = resolveStatusTone(formatted);
                }
                AmaRecordSpotlightResult.FieldItem item = new AmaRecordSpotlightResult.FieldItem();
                item.apiName = df.getName();
                item.label = df.getLabel();
                item.value = String.isNotBlank(formatted) ? formatted : '—';
                item.dataType = String.valueOf(df.getType());
                res.fields.add(item);
            }

            // Add quick related metadata chips
            AmaRecordSpotlightResult.RelatedChip c1 = new AmaRecordSpotlightResult.RelatedChip();
            c1.label = 'Object';
            c1.value = objDesc.getName();
            c1.tone = 'indigo';
            res.relatedItems.add(c1);

            AmaRecordSpotlightResult.RelatedChip c2 = new AmaRecordSpotlightResult.RelatedChip();
            c2.label = 'Fields Loaded';
            c2.value = String.valueOf(res.fields.size());
            c2.tone = 'teal';
            res.relatedItems.add(c2);
        } catch (Exception e) {
            res.errorMessage = 'Spotlight error: ' + e.getMessage();
        }
        return res;
    }

    // -------------------------------------------------------------------------
    // 5. Dynamic Activity / Milestone Timeline
    // -------------------------------------------------------------------------
    @AuraEnabled
    public static AmaTimelineResult buildTimeline(
        String objectApiName,
        String dateField,
        String titleField,
        String detailField,
        String statusField,
        String whereClause,
        Integer rowLimit,
        String title
    ) {
        AmaTimelineResult res = new AmaTimelineResult();
        try {
            Schema.DescribeSObjectResult objDesc = resolveAccessibleObject(objectApiName);
            if (objDesc == null) {
                res.errorMessage = 'Object "' + objectApiName + '" is not accessible.';
                return res;
            }
            res.objectApiName = objDesc.getName();
            res.title = String.isNotBlank(title) ? title : 'Recent ' + objDesc.getLabelPlural() + ' Timeline';
            Map<String, Schema.SObjectField> fieldMap = objDesc.fields.getMap();

            Schema.DescribeFieldResult dField = resolveSingleField(fieldMap, dateField);
            if (dField == null) dField = resolveSingleField(fieldMap, 'CreatedDate');
            if (dField == null) dField = resolveSingleField(fieldMap, 'LastModifiedDate');

            Schema.DescribeFieldResult tField = resolveSingleField(fieldMap, titleField);
            if (tField == null) tField = pickPrimaryNameField(fieldMap);

            Schema.DescribeFieldResult detField = resolveSingleField(fieldMap, detailField);
            Schema.DescribeFieldResult stField = resolveSingleField(fieldMap, statusField);
            if (stField == null) stField = pickDefaultGroupField(fieldMap);

            Set<String> qFields = new Set<String>{ 'Id' };
            if (dField != null) qFields.add(dField.getName());
            if (tField != null) qFields.add(tField.getName());
            if (detField != null) qFields.add(detField.getName());
            if (stField != null) qFields.add(stField.getName());

            Integer lim = (rowLimit == null || rowLimit <= 0) ? 8 : Math.min(rowLimit, 20);
            String safeWhere = sanitizeClause(whereClause);
            String soql = 'SELECT ' + String.join(new List<String>(qFields), ', ') + ' FROM ' + objDesc.getName() +
                (String.isNotBlank(safeWhere) ? ' WHERE ' + safeWhere : '') +
                (dField != null && dField.isSortable() ? ' ORDER BY ' + dField.getName() + ' DESC' : '') +
                ' LIMIT ' + lim;
            res.soqlExecuted = soql;

            List<SObject> recs = Database.query(soql);
            res.subtitle = recs.size() + ' chronological ' + objDesc.getLabelPlural().toLowerCase();

            for (SObject rec : recs) {
                AmaTimelineResult.TimelineItem ev = new AmaTimelineResult.TimelineItem();
                ev.recordId = (String) rec.get('Id');
                ev.dateLabel = dField != null ? formatValue(rec.get(dField.getName()), dField.getType()) : 'Recent';
                ev.headline = (tField != null && rec.get(tField.getName()) != null) ? String.valueOf(rec.get(tField.getName())) : ev.recordId;
                ev.detail = (detField != null && rec.get(detField.getName()) != null)
                    ? formatValue(rec.get(detField.getName()), detField.getType())
                    : objDesc.getLabel() + ' record updated';
                ev.statusBadge = (stField != null && rec.get(stField.getName()) != null) ? String.valueOf(rec.get(stField.getName())) : objDesc.getLabel();
                ev.tone = resolveStatusTone(ev.statusBadge);
                res.events.add(ev);
            }
        } catch (Exception e) {
            res.errorMessage = 'Timeline query error: ' + e.getMessage();
        }
        return res;
    }

    // -------------------------------------------------------------------------
    // 6. Unrestricted Discovery & Natural-Language Chat Router (Any Object)
    // -------------------------------------------------------------------------
    public static String discoverAnyObjectJson(String entityName) {
        Map<String, Object> out = new Map<String, Object>();
        if (String.isNotBlank(entityName)) {
            Schema.DescribeSObjectResult d = resolveAccessibleObject(entityName);
            if (d == null) {
                out.put('error', 'No queryable object matched "' + entityName + '".');
                return JSON.serialize(out);
            }
            out.put('objectApiName', d.getName());
            out.put('label', d.getLabel());
            out.put('labelPlural', d.getLabelPlural());
            List<Map<String, String>> fields = new List<Map<String, String>>();
            for (Schema.SObjectField f : d.fields.getMap().values()) {
                Schema.DescribeFieldResult df = f.getDescribe();
                if (df.getType() == Schema.DisplayType.ADDRESS || df.getType() == Schema.DisplayType.BASE64) {
                    continue;
                }
                fields.add(new Map<String, String>{
                    'apiName' => df.getName(),
                    'label' => df.getLabel(),
                    'type' => String.valueOf(df.getType())
                });
                if (fields.size() >= 80) break;
            }
            out.put('fields', fields);
            return JSON.serialize(out);
        }

        List<Map<String, String>> objects = new List<Map<String, String>>();
        for (Schema.SObjectType st : Schema.getGlobalDescribe().values()) {
            Schema.DescribeSObjectResult d = st.getDescribe();
            if (!d.isQueryable() || d.isDeprecatedAndHidden()) continue;
            String n = d.getName();
            if (n.endsWith('__c') || n.endsWith('__mdt') || new Set<String>{
                'Account', 'Case', 'Contact', 'Opportunity', 'Lead', 'Order', 'Asset',
                'Product2', 'Task', 'Event', 'User', 'EmailMessage', 'CaseComment', 'ReturnOrder'
            }.contains(n)) {
                objects.add(new Map<String, String>{
                    'apiName' => n,
                    'label' => d.getLabel(),
                    'labelPlural' => d.getLabelPlural()
                });
                if (objects.size() >= 80) break;
            }
        }
        out.put('objects', objects);
        return JSON.serialize(out);
    }

    @AuraEnabled
    public static Map<String, Object> answerNaturalQuestion(String question) {
        Map<String, Object> resp = new Map<String, Object>();
        String q = question == null ? '' : question.trim();
        if (String.isBlank(q)) {
            resp.put('viewType', 'text');
            resp.put('summary', 'Ask a question about any Salesforce object (e.g., Cases, Opportunities, Accounts, Leads, Orders, or any custom __c object).');
            return resp;
        }

        Schema.DescribeSObjectResult objDesc = detectObjectFromQuestion(q);
        if (objDesc == null) {
            resp.put('viewType', 'text');
            resp.put('summary', 'I could not identify a Salesforce object in your question. Try mentioning an object name such as Case, Account, Opportunity, Contact, Lead, Order, Task, User, or a custom object API name.');
            return resp;
        }

        String lower = q.toLowerCase();
        String objName = objDesc.getName();
        resp.put('objectApiName', objName);

        if (lower.contains('chart') || lower.contains('by stage') || lower.contains('by status') ||
            lower.contains('by priority') || lower.contains('by industry') || lower.contains('breakdown') ||
            lower.contains('distribution') || lower.contains('group by')) {
            Boolean isOpp = objName.equalsIgnoreCase('Opportunity');
            AmaBarChartResult chart = buildBarChart(objName, isOpp ? 'StageName' : '', isOpp ? 'SUM' : 'COUNT', isOpp ? 'Amount' : '', '', '');
            resp.put('viewType', 'chart');
            resp.put('payload', chart);
            resp.put('summary', 'Showing ' + objDesc.getLabelPlural() + ' breakdown (' + (chart.totalLabel != null ? chart.totalLabel : 'live query') + ').');
        } else if (lower.contains('kpi') || lower.contains('how many') || lower.contains('count') ||
            lower.contains('total') || lower.contains('sum') || lower.contains('average') || lower.contains('pipeline')) {
            AmaKpiMetricsResult kpi = buildKpiMetrics(objName, '', '', '', '');
            resp.put('viewType', 'kpi');
            resp.put('payload', kpi);
            resp.put('summary', 'Live KPI summary for ' + objDesc.getLabelPlural() + ' across all org records.');
        } else if (lower.contains('timeline') || lower.contains('history') || lower.contains('recent activity') || lower.contains('chronological')) {
            AmaTimelineResult tl = buildTimeline(objName, 'CreatedDate', '', '', '', '', 8, '');
            resp.put('viewType', 'timeline');
            resp.put('payload', tl);
            resp.put('summary', 'Showing recent ' + objDesc.getLabelPlural() + ' timeline.');
        } else if (lower.contains('spotlight') || lower.contains('detail') || lower.contains('about ') || lower.contains('find ')) {
            String searchTerm = extractSearchHint(q, objDesc);
            AmaRecordSpotlightResult sp = buildRecordSpotlight(objName, '', searchTerm, '', '');
            resp.put('viewType', 'spotlight');
            resp.put('payload', sp);
            resp.put('summary', 'Showing ' + objDesc.getLabel() + ' spotlight.');
        } else {
            AmaDataTableResult tbl = buildDataTable(objName, '', '', '', 15, '');
            resp.put('viewType', 'table');
            resp.put('payload', tbl);
            resp.put('summary', 'Loaded ' + tbl.totalCount + ' ' + objDesc.getLabelPlural() + ' across all org records.');
        }
        return resp;
    }

    private static Schema.DescribeSObjectResult detectObjectFromQuestion(String question) {
        String lower = ' ' + question.toLowerCase().replaceAll('[^a-z0-9_]+', ' ') + ' ';
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();

        // 1. Direct API name token match (handles custom __c / __mdt and exact standard API names)
        for (String tok : lower.trim().split('\\s+')) {
            if (tok.length() < 3) continue;
            Schema.DescribeSObjectResult exact = resolveAccessibleObject(tok);
            if (exact != null) return exact;
        }

        // 2. Priority common objects + label/plural matching across ALL queryable objects
        Schema.DescribeSObjectResult bestMatch = null;
        Integer bestLen = 0;
        for (String apiName : gd.keySet()) {
            Schema.DescribeSObjectResult d = gd.get(apiName).getDescribe();
            if (!d.isQueryable() || d.isDeprecatedAndHidden()) continue;
            String lbl = d.getLabel() != null ? d.getLabel().toLowerCase() : '';
            String pl = d.getLabelPlural() != null ? d.getLabelPlural().toLowerCase() : '';
            if (pl.length() >= 3 && lower.contains(' ' + pl + ' ') && pl.length() > bestLen) {
                bestMatch = d;
                bestLen = pl.length();
            } else if (lbl.length() >= 3 && lower.contains(' ' + lbl + ' ') && lbl.length() > bestLen) {
                bestMatch = d;
                bestLen = lbl.length();
            }
        }
        return bestMatch;
    }

    private static String extractSearchHint(String question, Schema.DescribeSObjectResult objDesc) {
        String q = question.trim();
        for (String kw : new List<String>{ 'about ', 'for ', 'named ', 'find ', 'spotlight ' }) {
            Integer idx = q.toLowerCase().indexOf(kw);
            if (idx >= 0) {
                String tail = q.substring(idx + kw.length()).replaceAll('[?!.]+$', '').trim();
                if (String.isNotBlank(tail) && !tail.equalsIgnoreCase(objDesc.getLabel()) && !tail.equalsIgnoreCase(objDesc.getLabelPlural())) {
                    return tail;
                }
            }
        }
        return '';
    }

    // -------------------------------------------------------------------------
    // Helpers (Unrestricted across all queryable org objects & fields)
    // -------------------------------------------------------------------------
    private static Schema.DescribeSObjectResult resolveAccessibleObject(String objectApiName) {
        if (String.isBlank(objectApiName)) return null;
        Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
        String key = objectApiName.trim();
        Schema.SObjectType st = gd.get(key);
        if (st == null) {
            for (String k : gd.keySet()) {
                if (k.equalsIgnoreCase(key)) {
                    st = gd.get(k);
                    break;
                }
            }
        }
        if (st == null) {
            for (Schema.SObjectType cand : gd.values()) {
                Schema.DescribeSObjectResult cd = cand.getDescribe();
                if (cd.isQueryable() && (key.equalsIgnoreCase(cd.getLabel()) || key.equalsIgnoreCase(cd.getLabelPlural()))) {
                    return cd;
                }
            }
            return null;
        }
        Schema.DescribeSObjectResult d = st.getDescribe();
        return d.isQueryable() ? d : null;
    }

    private static Schema.DescribeFieldResult resolveSingleField(Map<String, Schema.SObjectField> fieldMap, String apiName) {
        if (String.isBlank(apiName)) return null;
        Schema.SObjectField f = fieldMap.get(apiName.trim());
        if (f == null) {
            for (String k : fieldMap.keySet()) {
                if (k.equalsIgnoreCase(apiName.trim())) {
                    f = fieldMap.get(k);
                    break;
                }
            }
        }
        if (f == null) return null;
        return f.getDescribe();
    }

    private static List<Schema.DescribeFieldResult> resolveFields(
        Schema.DescribeSObjectResult objDesc,
        Map<String, Schema.SObjectField> fieldMap,
        String fieldsCsv,
        Integer maxCount
    ) {
        List<Schema.DescribeFieldResult> out = new List<Schema.DescribeFieldResult>();
        Set<String> seen = new Set<String>();
        if (String.isNotBlank(fieldsCsv)) {
            for (String raw : fieldsCsv.split(',')) {
                Schema.DescribeFieldResult df = resolveSingleField(fieldMap, raw);
                if (df != null && !seen.contains(df.getName()) && df.getType() != Schema.DisplayType.ADDRESS) {
                    out.add(df);
                    seen.add(df.getName());
                }
                if (out.size() >= maxCount) break;
            }
        }
        if (out.isEmpty()) {
            List<String> preferred = new List<String>{
                'Name', 'CaseNumber', 'OrderNumber', 'Subject', 'StageName', 'Status',
                'Priority', 'Amount', 'CloseDate', 'Type', 'Industry', 'Email', 'Phone', 'CreatedDate'
            };
            for (String p : preferred) {
                Schema.DescribeFieldResult df = resolveSingleField(fieldMap, p);
                if (df != null && !seen.contains(df.getName())) {
                    out.add(df);
                    seen.add(df.getName());
                }
                if (out.size() >= maxCount) break;
            }
        }
        if (out.isEmpty()) {
            for (Schema.SObjectField f : fieldMap.values()) {
                Schema.DescribeFieldResult df = f.getDescribe();
                if (df.getType() != Schema.DisplayType.ADDRESS && df.getType() != Schema.DisplayType.BASE64) {
                    out.add(df);
                    if (out.size() >= maxCount) break;
                }
            }
        }
        return out;
    }

    private static Schema.DescribeFieldResult pickPrimaryNameField(Map<String, Schema.SObjectField> fieldMap) {
        for (String cand : new List<String>{ 'Name', 'CaseNumber', 'OrderNumber', 'Subject', 'Title', 'MasterLabel' }) {
            Schema.DescribeFieldResult df = resolveSingleField(fieldMap, cand);
            if (df != null) return df;
        }
        return null;
    }

    private static Schema.DescribeFieldResult pickDefaultGroupField(Map<String, Schema.SObjectField> fieldMap) {
        for (String cand : new List<String>{ 'StageName', 'Status', 'Priority', 'Industry', 'Type', 'Rating', 'Origin' }) {
            Schema.DescribeFieldResult df = resolveSingleField(fieldMap, cand);
            if (df != null && df.isGroupable()) return df;
        }
        return null;
    }

    private static Schema.DescribeFieldResult pickDefaultNumericField(Map<String, Schema.SObjectField> fieldMap) {
        for (String cand : new List<String>{ 'Amount', 'AnnualRevenue', 'TotalAmount', 'ExpectedRevenue', 'Quantity' }) {
            Schema.DescribeFieldResult df = resolveSingleField(fieldMap, cand);
            if (df != null) return df;
        }
        return null;
    }

    private static String sanitizeClause(String clause) {
        if (String.isBlank(clause)) return null;
        String c = clause.trim();
        String lower = c.toLowerCase();
        if (lower.contains(';') || lower.contains('delete ') || lower.contains('update ') || lower.contains('insert ')) {
            return null;
        }
        if (lower.startsWith('where ')) {
            c = c.substring(6).trim();
        }
        return c;
    }

    private static String sanitizeOrderBy(String orderByClause, Map<String, Schema.SObjectField> fieldMap) {
        if (String.isBlank(orderByClause)) return null;
        List<String> parts = orderByClause.trim().split('\\s+');
        if (parts.isEmpty()) return null;
        Schema.DescribeFieldResult df = resolveSingleField(fieldMap, parts[0]);
        if (df == null || !df.isSortable()) return null;
        String dir = (parts.size() > 1 && parts[1].equalsIgnoreCase('ASC')) ? 'ASC' : 'DESC';
        return df.getName() + ' ' + dir;
    }

    private static Boolean isStatusField(String apiName, Schema.DisplayType dt) {
        String n = apiName.toLowerCase();
        return dt == Schema.DisplayType.PICKLIST && (
            n.contains('status') || n.contains('stage') || n.contains('priority') || n.contains('rating')
        );
    }

    private static String resolveStatusTone(String val) {
        if (String.isBlank(val)) return 'neutral';
        String v = val.toLowerCase();
        if (v.contains('won') || v.contains('closed') || v.contains('complete') || v.contains('active') || v.contains('delivered')) {
            return 'emerald';
        }
        if (v.contains('escalat') || v.contains('lost') || v.contains('high') || v.contains('critical') || v.contains('urgent')) {
            return 'rose';
        }
        if (v.contains('working') || v.contains('progress') || v.contains('proposal') || v.contains('negotiation') || v.contains('medium')) {
            return 'amber';
        }
        if (v.contains('new') || v.contains('open') || v.contains('prospect')) {
            return 'sky';
        }
        return 'indigo';
    }

    private static String formatValue(Object raw, Schema.DisplayType dt) {
        if (raw == null) return '';
        if (dt == Schema.DisplayType.CURRENCY) {
            return formatMetricNumber(toDecimal(raw), true);
        }
        if (dt == Schema.DisplayType.DATE && raw instanceof Date) {
            return ((Date) raw).format();
        }
        if (dt == Schema.DisplayType.DATETIME && raw instanceof Datetime) {
            return ((Datetime) raw).format('MMM d, yyyy h:mm a');
        }
        return String.valueOf(raw);
    }

    private static Decimal toDecimal(Object o) {
        if (o == null) return 0;
        if (o instanceof Decimal) return (Decimal) o;
        if (o instanceof Integer) return Decimal.valueOf((Integer) o);
        if (o instanceof Long) return Decimal.valueOf((Long) o);
        if (o instanceof Double) return Decimal.valueOf((Double) o);
        return Decimal.valueOf(String.valueOf(o));
    }

    private static String formatInteger(Integer n) {
        return n == null ? '0' : n.format();
    }

    private static String formatMetricNumber(Decimal val, Boolean isCurrency) {
        if (val == null) val = 0;
        String prefix = isCurrency ? '$' : '';
        Decimal absVal = val.abs();
        if (absVal >= 1000000) {
            return prefix + (val / 1000000).setScale(2) + 'M';
        }
        if (absVal >= 1000) {
            return prefix + (val / 1000).setScale(1) + 'K';
        }
        return prefix + val.setScale(isCurrency ? 2 : 0).format();
    }
}
