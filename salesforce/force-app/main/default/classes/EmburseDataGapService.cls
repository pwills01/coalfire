/**
 * Data-gap register of the Emburse to Certinia expense import (CRTN-234/245, 2026-12-04, design: emburse-certinia-SF-TDD-data-gaps.md).
 *
 * A data gap is missing or wrong data in Certinia or Salesforce that a person can fix (no Resource for an Emburse employee, no Project, no
 * Salesforce user, no Assignment, no Milestone). The Mule run report lists them in `gaps` (one entry per distinct gap, not per line) and,
 * in `cleared`, the gap keys whose lookup worked in that run. This class
 *  - writes a snapshot of the gaps on the run (Data_Gaps_Json__c, Data_Gap_Count__c): applySnapshot;
 *  - keeps the persistent register Emburse_Data_Gap__c, one record per gap, upserted on Gap_Key__c: sync.
 *
 * Auto-resolve rule: an open gap is resolved only on positive evidence, when its key is in `cleared`. A gap that is merely not seen again stays
 * Open (it becomes Stale after 14 days), because the 90 day scan window moves and old lines age out. A Resolved gap that is seen again is
 * reopened. Ignored gaps are never changed by the import. People change Status, Owner Team, Resolution and Notes; the import never writes Notes.
 * Owner Team is a tracking label only: no user, queue or team is linked and nobody is notified.
 *
 * Sharing: `without sharing` on purpose and only here. The register is a system-maintained log under Private sharing, and the poller can run as
 * an operator who does not own the records another run created, yet it must update them. The class is called only from the `with sharing`
 * poller, never from user input, and sync() refuses to run for a user without the Emburse_Import_Run custom permission. Writes are system
 * mode DML like Emburse_Import_Run__c (EmburseImportService.saveRun); reads and deletes by people respect sharing and field access.
 */
public without sharing class EmburseDataGapService {

    public static final String STATUS_OPEN = 'Open';
    public static final String STATUS_IN_PROGRESS = 'In progress';
    public static final String STATUS_RESOLVED = 'Resolved';
    public static final String RESOLUTION_AUTO = 'Auto';
    /** Custom permission every Emburse permission set grants (operators, admins, the scheduling user). */
    public static final String CUSTOM_PERMISSION = 'Emburse_Import_Run';
    /** Days a Resolved gap is kept before EmburseDataGapPurgeBatch deletes it. */
    @TestVisible public static final Integer RETENTION_DAYS_RESOLVED = 90;

    @TestVisible private static final Integer SNAPSHOT_MAX_CHARS = 131072;
    @TestVisible private static final Integer REPORTS_MAX_CHARS = 32768;
    /** DML rows left for the rest of the transaction. */
    @TestVisible private static final Integer DML_HEADROOM = 50;
    private static final Set<String> OPEN_STATUSES = new Set<String>{ STATUS_OPEN, STATUS_IN_PROGRESS };

    /** Default Owner Team per gap type. A tracking label only (no user, queue or team); an admin can change it. */
    @TestVisible private static final Map<String, String> OWNER_TEAM_BY_TYPE = new Map<String, String>{
        'RESOURCE_NOT_FOUND' => 'Resource Data',
        'RESOURCE_INACTIVE' => 'Resource Data',
        'SALESFORCE_USER_NOT_FOUND' => 'Salesforce User Admin',
        'SALESFORCE_USER_INACTIVE' => 'Salesforce User Admin',
        'PROJECT_NOT_FOUND' => 'Project Data',
        'MILESTONE_NOT_FOUND' => 'Project Data',
        // CRTN-265/246 2026-12-12: gaps are about the revenue milestone (the allocation key is the Milestone Id)
        'MILESTONE_KEY_INVALID' => 'Project Data',
        'MILESTONE_CLOSED' => 'Project Data',
        'ASSIGNMENT_REQUIRED_NOT_FOUND' => 'Assignment Data'
    };

    /** One gap of the Mule run report. */
    public class Gap {
        public String gapKey;
        public String gapType;
        public String entityKey;
        public String entityName;
        public String referenceId;
        public Integer lines;
        public Decimal amount;
        public String currencyCode;
        public Boolean mixedCurrency;
        public List<String> reports = new List<String>();
        public Date firstLineDate;
    }

    /** The gap part of a Mule run report. present is false for an older Mule build that sends no `gaps`. */
    public class GapReport {
        public Boolean present = false;
        public Integer total = 0;
        public Integer invalid = 0;
        public List<Gap> gaps = new List<Gap>();
        public Set<String> cleared = new Set<String>();
    }

    /** Result of one sync. errorText is a short technical reason (never a payload) or null. */
    public class SyncResult {
        public Integer created = 0;
        public Integer updated = 0;
        public Integer reopened = 0;
        public Integer resolved = 0;
        public Integer deferred = 0;
        public Integer invalid = 0;
        public String errorText;
    }

    // ---------------------------------------------------------------- reading the Mule report

    /**
     * @param responseBody body of GET .../expense-imports/{runId}
     * @return the gap part of the report; present is false when the body is not a JSON object or has no `gaps` list
     */
    public static GapReport parse(String responseBody) {
        if (String.isBlank(responseBody)) {
            return new GapReport();
        }
        try {
            return parse((Map<String, Object>) JSON.deserializeUntyped(responseBody));
        } catch (System.JSONException e) {
            return new GapReport();
        } catch (System.TypeException e) {
            return new GapReport();
        }
    }

    /**
     * @param report the parsed Mule report
     * @return the gap part of the report; present is false when there is no `gaps` list. Gaps with an unknown type or a missing or too long
     *         key are dropped and counted in invalid (a restricted picklist or a 255 character key would make the record fail anyway).
     */
    public static GapReport parse(Map<String, Object> report) {
        GapReport result = new GapReport();
        if (report == null || !(report.get('gaps') instanceof List<Object>)) {
            return result;
        }
        result.present = true;
        for (Object item : (List<Object>) report.get('gaps')) {
            Gap gap = toGap(item);
            if (gap == null) {
                result.invalid++;
            } else {
                result.gaps.add(gap);
            }
        }
        Decimal total = toDecimal(report.get('gapsTotal'));
        result.total = total == null ? result.gaps.size() : total.intValue();
        if (report.get('cleared') instanceof List<Object>) {
            for (Object key : (List<Object>) report.get('cleared')) {
                if (key instanceof String && !String.isBlank((String) key)) {
                    result.cleared.add((String) key);
                }
            }
        }
        return result;
    }

    private static Gap toGap(Object item) {
        if (!(item instanceof Map<String, Object>)) {
            return null;
        }
        Map<String, Object> values = (Map<String, Object>) item;
        Gap gap = new Gap();
        gap.gapKey = asString(values.get('gapKey'));
        gap.gapType = asString(values.get('gapType'));
        if (String.isBlank(gap.gapKey) || gap.gapKey.length() > 255 || !OWNER_TEAM_BY_TYPE.containsKey(gap.gapType)) {
            return null;
        }
        gap.entityKey = asString(values.get('key'));
        gap.entityName = asString(values.get('name'));
        gap.referenceId = asString(values.get('refId'));
        Decimal lines = toDecimal(values.get('lines'));
        gap.lines = lines == null ? null : lines.intValue();
        gap.amount = toDecimal(values.get('amount'));
        gap.currencyCode = asString(values.get('currency'));
        gap.mixedCurrency = values.get('mixedCurrency') == true;
        if (values.get('reports') instanceof List<Object>) {
            for (Object report : (List<Object>) values.get('reports')) {
                if (report instanceof String && !String.isBlank((String) report)) {
                    gap.reports.add((String) report);
                }
            }
        }
        gap.firstLineDate = toDate(values.get('firstLineDate'));
        return gap;
    }

    // ---------------------------------------------------------------- snapshot on the run

    /**
     * Copies the gaps of a Mule report onto the Run in memory: Data_Gap_Count__c and the Data_Gaps_Json__c snapshot. Does nothing when the report
     * has no `gaps` (an older Mule build), so an existing snapshot is kept. Does not save.
     * @param run the Run to update
     * @param report the parsed Mule report
     */
    public static void applySnapshot(Emburse_Import_Run__c run, Map<String, Object> report) {
        GapReport gapReport = parse(report);
        if (run == null || !gapReport.present) {
            return;
        }
        run.Data_Gap_Count__c = gapReport.total;
        run.Data_Gaps_Json__c = buildSnapshot(gapReport, System.now());
    }

    /**
     * @param gapReport the gaps of a run
     * @param generatedAt time written into the snapshot
     * @return JSON text of at most 131072 characters: generatedAt, gapsTotal, gapsStored, cut and the gaps grouped by type. When too long,
     *         gaps are dropped from the end (20 percent at a time) so the text is always complete JSON, and cut is true.
     */
    @TestVisible
    private static String buildSnapshot(GapReport gapReport, Datetime generatedAt) {
        List<Gap> kept = new List<Gap>(gapReport.gaps);
        String text = serializeSnapshot(kept, gapReport.total, generatedAt);
        while (text.length() > SNAPSHOT_MAX_CHARS && !kept.isEmpty()) {
            Integer keep = Integer.valueOf(Math.floor(kept.size() * 0.8));
            while (kept.size() > keep) {
                kept.remove(kept.size() - 1);
            }
            text = serializeSnapshot(kept, gapReport.total, generatedAt);
        }
        return text;
    }

    private static String serializeSnapshot(List<Gap> gaps, Integer total, Datetime generatedAt) {
        Map<String, List<Object>> byType = new Map<String, List<Object>>();
        for (Gap gap : gaps) {
            if (!byType.containsKey(gap.gapType)) {
                byType.put(gap.gapType, new List<Object>());
            }
            byType.get(gap.gapType).add(new Map<String, Object>{
                'key' => gap.entityKey,
                'name' => gap.entityName,
                'lines' => gap.lines,
                'amount' => gap.amount,
                'currency' => gap.currencyCode,
                'mixedCurrency' => gap.mixedCurrency,
                'reports' => gap.reports
            });
        }
        return JSON.serialize(new Map<String, Object>{
            'generatedAt' => generatedAt,
            'gapsTotal' => total,
            'gapsStored' => gaps.size(),
            'cut' => gaps.size() < total,
            'gaps' => byType
        });
    }

    // ---------------------------------------------------------------- register

    /**
     * Upserts the gaps of a finished run into the register and resolves the gaps the run proved fixed. Never throws for data problems: a failed
     * record is counted and the first reason is returned in errorText. Gaps beyond the DML row headroom are counted in deferred and come back
     * with the next run.
     * @param runId Id of the Emburse_Import_Run__c that found the gaps (becomes Last_Run__c)
     * @param gapReport the gap part of the run's Mule report
     * @param now time written to First_Seen__c and Last_Seen__c
     * @return what was done
     */
    public static SyncResult sync(Id runId, GapReport gapReport, Datetime now) {
        SyncResult result = new SyncResult();
        if (runId == null || gapReport == null || !gapReport.present) {
            return result;
        }
        if (!FeatureManagement.checkPermission(CUSTOM_PERMISSION)) {
            result.errorText = 'The data gap register was not updated: the running user does not have the ' + CUSTOM_PERMISSION + ' custom permission.';
            return result;
        }
        result.invalid = gapReport.invalid;
        Map<String, Gap> incoming = new Map<String, Gap>();
        for (Gap gap : gapReport.gaps) {
            incoming.put(gap.gapKey, gap);
        }
        Integer budget = Math.max(0, Limits.getLimitDmlRows() - Limits.getDmlRows() - DML_HEADROOM);

        Map<String, Emburse_Data_Gap__c> existing = loadByKey(incoming.keySet());
        List<Emburse_Data_Gap__c> toInsert = new List<Emburse_Data_Gap__c>();
        List<Emburse_Data_Gap__c> toUpdate = new List<Emburse_Data_Gap__c>();
        List<String> keys = new List<String>(incoming.keySet());
        keys.sort();
        for (String key : keys) {
            if (toInsert.size() + toUpdate.size() >= budget) {
                result.deferred++;
                continue;
            }
            Emburse_Data_Gap__c record = existing.get(key);
            if (record == null) {
                toInsert.add(newRecord(incoming.get(key), runId, now));
            } else {
                if (refresh(record, incoming.get(key), runId, now)) {
                    result.reopened++;
                }
                toUpdate.add(record);
            }
        }
        result.created = save(Database.insert(toInsert, false), result);
        result.updated = save(Database.update(toUpdate, false), result);

        Integer remaining = budget - toInsert.size() - toUpdate.size();
        result.resolved = resolveCleared(gapReport.cleared, incoming.keySet(), remaining, result);
        return result;
    }

    private static Map<String, Emburse_Data_Gap__c> loadByKey(Set<String> keys) {
        Map<String, Emburse_Data_Gap__c> byKey = new Map<String, Emburse_Data_Gap__c>();
        if (keys.isEmpty()) {
            return byKey;
        }
        for (Emburse_Data_Gap__c record : [
            SELECT Id, Gap_Key__c, Status__c, Seen_In_Runs__c, Reopen_Count__c, Last_Run__c, Entity_Name__c, Reference_Id__c
            FROM Emburse_Data_Gap__c
            WHERE Gap_Key__c IN :keys
        ]) {
            byKey.put(record.Gap_Key__c, record);
        }
        return byKey;
    }

    private static Emburse_Data_Gap__c newRecord(Gap gap, Id runId, Datetime now) {
        Emburse_Data_Gap__c record = new Emburse_Data_Gap__c(
            Gap_Key__c = gap.gapKey,
            Gap_Type__c = gap.gapType,
            Owner_Team__c = OWNER_TEAM_BY_TYPE.get(gap.gapType),
            Status__c = STATUS_OPEN,
            First_Seen__c = now,
            Seen_In_Runs__c = 1,
            Reopen_Count__c = 0
        );
        copyRunValues(record, gap, runId, now);
        return record;
    }

    /**
     * Updates an existing record with what the run saw. Owner Team, Notes and (unless reopened) Status are left alone.
     * @return true when a Resolved gap was reopened
     */
    private static Boolean refresh(Emburse_Data_Gap__c record, Gap gap, Id runId, Datetime now) {
        Boolean reopened = record.Status__c == STATUS_RESOLVED;
        if (record.Last_Run__c != runId) {
            record.Seen_In_Runs__c = (record.Seen_In_Runs__c == null ? 0 : record.Seen_In_Runs__c) + 1;
        }
        if (reopened) {
            record.Status__c = STATUS_OPEN;
            record.Resolution__c = null;
            record.Resolved_On__c = null;
            record.Reopen_Count__c = (record.Reopen_Count__c == null ? 0 : record.Reopen_Count__c) + 1;
        }
        copyRunValues(record, gap, runId, now);
        return reopened;
    }

    private static void copyRunValues(Emburse_Data_Gap__c record, Gap gap, Id runId, Datetime now) {
        record.Entity_Key__c = truncate(gap.entityKey, 120);
        if (!String.isBlank(gap.entityName)) {
            record.Entity_Name__c = truncate(gap.entityName, 255);
        }
        if (!String.isBlank(gap.referenceId)) {
            record.Reference_Id__c = truncate(gap.referenceId, 30);
        }
        record.Affected_Lines__c = gap.lines;
        record.Affected_Amount__c = gap.amount;
        record.Affected_Currency__c = truncate(gap.currencyCode, 3);
        record.Mixed_Currency__c = gap.mixedCurrency == true;
        record.Report_Numbers__c = joinReports(gap.reports);
        record.First_Line_Date__c = gap.firstLineDate;
        record.Last_Seen__c = now;
        record.Last_Run__c = runId;
    }

    private static String joinReports(List<String> reports) {
        String text = String.join(reports, '\n');
        if (text.length() <= REPORTS_MAX_CHARS) {
            return text;
        }
        String cut = text.left(REPORTS_MAX_CHARS);
        Integer lastBreak = cut.lastIndexOf('\n');
        return lastBreak > 0 ? cut.left(lastBreak) : cut;
    }

    /**
     * Resolves open gaps whose key the run cleared. A key that is also a gap in the same run is never cleared. Resolved is set only for Open and
     * In progress gaps; Ignored and already Resolved ones stay as they are.
     */
    private static Integer resolveCleared(Set<String> cleared, Set<String> gapKeys, Integer remaining, SyncResult result) {
        Set<String> toClear = new Set<String>(cleared);
        toClear.removeAll(gapKeys);
        if (toClear.isEmpty() || remaining <= 0) {
            return 0;
        }
        List<Emburse_Data_Gap__c> open = [
            SELECT Id FROM Emburse_Data_Gap__c
            WHERE Gap_Key__c IN :toClear AND Status__c IN :OPEN_STATUSES
            LIMIT :remaining
        ];
        for (Emburse_Data_Gap__c record : open) {
            record.Status__c = STATUS_RESOLVED;
            record.Resolution__c = RESOLUTION_AUTO;
            record.Resolved_On__c = Date.today();
        }
        return save(Database.update(open, false), result);
    }

    /** @return the number of successes; the first failure reason is kept in result.errorText */
    private static Integer save(List<Database.SaveResult> saved, SyncResult result) {
        Integer ok = 0;
        Integer failed = 0;
        for (Database.SaveResult item : saved) {
            if (item.isSuccess()) {
                ok++;
            } else {
                failed++;
                if (result.errorText == null && !item.getErrors().isEmpty()) {
                    result.errorText = 'Data gap register: a record failed (' + item.getErrors()[0].getStatusCode() + ': ' + truncate(item.getErrors()[0].getMessage(), 300) + ').';
                }
            }
        }
        return ok;
    }

    // ---------------------------------------------------------------- helpers

    private static String truncate(String text, Integer maxChars) {
        return (text == null || text.length() <= maxChars) ? text : text.left(maxChars);
    }

    private static String asString(Object value) {
        return value instanceof String ? (String) value : null;
    }

    private static Decimal toDecimal(Object value) {
        if (value instanceof Decimal) {
            return (Decimal) value;
        }
        if (value instanceof Integer) {
            return Decimal.valueOf((Integer) value);
        }
        if (value instanceof Long) {
            return Decimal.valueOf((Long) value);
        }
        return null;
    }

    private static Date toDate(Object value) {
        String text = asString(value);
        if (String.isBlank(text)) {
            return null;
        }
        try {
            return Date.valueOf(text);
        } catch (System.TypeException e) {
            return null;
        }
    }
}
