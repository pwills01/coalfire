/**
 * Service layer of the Emburse to Certinia expense import (CRTN-234/245, TDD-INT-001 section 4).
 *
 * Builds the request JSON for Mule, creates and updates Emburse_Import_Run__c records, maps the Mule run report
 * (see src/main/resources/dwl/prc-expense-import-run-state.dwl and prc-expense-import.oas.yaml) onto the Run fields,
 * validates ids and sends the failure notification.
 *
 * SHARING: this class is intentionally WITHOUT SHARING. The Run object is Private and read-only for users; every
 * write to it comes through this class, including writes made by the scheduler and by queueable jobs that run as
 * different users. It is only reached from entry points that check the custom permission first
 * (EmburseImportController checks Emburse_Import_Run / Emburse_Import_Admin; EmburseImportScheduler is started by
 * the admin-owned job). DML here runs in system mode on purpose and writes only the fields of the Run object.
 */
public without sharing class EmburseImportService {

    /** Trigger value of the daily scheduled run. */
    public static final String TRIGGER_SCHEDULED = 'SCHEDULED';
    /** Trigger value of a manual run with the standard look-back window. */
    public static final String TRIGGER_MANUAL_STANDARD = 'MANUAL_STANDARD';
    /** Trigger value of a manual run for a list of Emburse report ids. */
    public static final String TRIGGER_MANUAL_BY_REPORT = 'MANUAL_BY_REPORT';

    public static final String STATUS_QUEUED = 'QUEUED';
    public static final String STATUS_RUNNING = 'RUNNING';
    public static final String STATUS_COMPLETED = 'COMPLETED';
    public static final String STATUS_COMPLETED_WITH_ERRORS = 'COMPLETED_WITH_ERRORS';
    public static final String STATUS_FAILED = 'FAILED';
    public static final String STATUS_CONFLICT = 'CONFLICT';
    public static final String STATUS_UNKNOWN = 'UNKNOWN';

    /** Statuses that Mule itself reports in the run report. */
    public static final Set<String> MULE_STATUSES = new Set<String>{
        STATUS_QUEUED, STATUS_RUNNING, STATUS_COMPLETED, STATUS_COMPLETED_WITH_ERRORS, STATUS_FAILED
    };
    /** A run in one of these statuses blocks a second run. */
    public static final Set<String> ACTIVE_STATUSES = new Set<String>{ STATUS_QUEUED, STATUS_RUNNING };
    /** Final statuses: nothing changes after them. */
    public static final Set<String> TERMINAL_STATUSES = new Set<String>{
        STATUS_COMPLETED, STATUS_COMPLETED_WITH_ERRORS, STATUS_FAILED, STATUS_CONFLICT, STATUS_UNKNOWN
    };
    /** Final statuses that trigger the notification email. */
    public static final Set<String> NOTIFY_STATUSES = new Set<String>{
        STATUS_FAILED, STATUS_COMPLETED_WITH_ERRORS, STATUS_CONFLICT, STATUS_UNKNOWN
    };

    /** Custom permission that every operator method checks. */
    public static final String PERMISSION_RUN = 'Emburse_Import_Run';
    /** Custom permission that every admin method checks. */
    public static final String PERMISSION_ADMIN = 'Emburse_Import_Admin';
    /** Named Credential (and External Credential) that holds the Mule base URL and the X-APIM-ID header. */
    public static final String NAMED_CREDENTIAL = 'Mule_Integration_API';
    /** Default Mule path, used when the setting record or its field is missing. */
    public static final String DEFAULT_MULE_PATH = '/prc-expense-import/api/v1/expense-imports';

    /** Largest number of report ids (or filter ids) of one request. */
    public static final Integer MAX_IDS = 20;
    /** Line status imported when the setting fields are blank. */
    public static final String DEFAULT_LINE_STATUSES = 'Approved,Exported,Paid,Partially Paid';
    /** A QUEUED or RUNNING run older than this is treated as stuck and no longer blocks a new run. */
    public static final Integer ACTIVE_RUN_STALE_HOURS = 6;

    @TestVisible private static final Integer EXCEPTIONS_MAX_CHARS = 131072;
    private static final Integer ERROR_TEXT_MAX_CHARS = 32768;
    private static final Integer REASONS_MAX_CHARS = 32768; // CRTN-234/245 2026-11-30: size of Reasons_Json__c
    private static final Integer REPORT_IDS_MAX_CHARS = 1000;
    private static final Integer FILTER_IDS_MAX_CHARS = 255;
    private static final Pattern REPORT_ID_PATTERN = Pattern.compile('[A-Z0-9]{1,40}');
    private static final Pattern FILTER_ID_PATTERN = Pattern.compile('[A-Z0-9._-]{1,40}');
    private static final Map<String, String> COUNT_FIELDS = new Map<String, String>{
        'received' => 'Received__c',
        'created' => 'Created_Count__c',
        'updated' => 'Updated_Count__c',
        'skippedDuplicate' => 'Skipped_Duplicate__c',
        'adjusted' => 'Adjusted__c',
        'excluded' => 'Excluded__c',
        'rejected' => 'Rejected__c',
        'failed' => 'Failed__c'
    };

    /** Values of the Emburse_Import_Setting__mdt record Default, with safe defaults when it is missing. */
    public class Settings {
        public Boolean enabled = false;
        public Integer startHour = 10;
        public Integer startMinute = 0;
        public String daysOfWeek = 'MON,TUE,WED,THU,FRI,SAT,SUN';
        public Boolean defaultDryRun = true;
        public Integer lookbackDays = 90;
        public String notifyEmail;
        public String mulePath = DEFAULT_MULE_PATH;
        public Integer maxPollAttempts = 30;
        /** Shows the Dry run button in the console. Off for business users; the developer turns it on for testing. */
        public Boolean showDryRun = false;
        /** Emburse line statuses imported by the scheduled run, comma separated. */
        public String scheduledLineStatuses = DEFAULT_LINE_STATUSES;
        /** Emburse line statuses imported by a manual run, comma separated. */
        public String manualLineStatuses = DEFAULT_LINE_STATUSES;
    }

    /** Lets tests supply settings, because Custom Metadata records cannot be created in a test. */
    @TestVisible private static Settings settingsOverride;

    // ---------------------------------------------------------------- settings and endpoints

    /**
     * Reads the Default setting record (no SOQL: Custom Metadata getInstance).
     * @return the settings; defaults when the record is missing, Enabled false
     */
    public static Settings getSettings() {
        if (settingsOverride != null) {
            return settingsOverride;
        }
        Settings result = new Settings();
        Emburse_Import_Setting__mdt record = Emburse_Import_Setting__mdt.getInstance('Default');
        if (record == null) {
            return result;
        }
        result.enabled = record.Enabled__c == true;
        result.startHour = record.Start_Hour__c?.intValue() ?? result.startHour;
        result.startMinute = record.Start_Minute__c?.intValue() ?? result.startMinute;
        result.daysOfWeek = record.Days_Of_Week__c;
        result.defaultDryRun = record.Default_Dry_Run__c == true;
        result.lookbackDays = record.Lookback_Days__c?.intValue() ?? result.lookbackDays;
        result.notifyEmail = record.Notify_Email__c;
        result.mulePath = normalizePath(record.Mule_Path__c);
        result.maxPollAttempts = record.Max_Poll_Attempts__c?.intValue() ?? result.maxPollAttempts;
        result.showDryRun = record.Show_Dry_Run__c == true;
        result.scheduledLineStatuses = String.isBlank(record.Scheduled_Line_Statuses__c) ? DEFAULT_LINE_STATUSES : record.Scheduled_Line_Statuses__c.trim();
        result.manualLineStatuses = String.isBlank(record.Manual_Line_Statuses__c) ? DEFAULT_LINE_STATUSES : record.Manual_Line_Statuses__c.trim();
        return result;
    }

    /**
     * Endpoint of the run collection. The host and the X-APIM-ID header come from the Named Credential and its
     * External Credential, never from code.
     * @return callout:Mule_Integration_API plus the configured path
     */
    public static String runsEndpoint() {
        return 'callout:' + NAMED_CREDENTIAL + normalizePath(getSettings().mulePath);
    }

    /**
     * Endpoint of one run report.
     * @param muleRunId run id returned by Mule
     * @return the runs endpoint, a slash and the url-encoded run id
     */
    public static String runEndpoint(String muleRunId) {
        return runsEndpoint() + '/' + EncodingUtil.urlEncode(muleRunId, 'UTF-8');
    }

    // ---------------------------------------------------------------- id validation

    /**
     * Parses the report ids typed by an operator: separated by commas, semicolons, blanks or new lines; trimmed,
     * upper-cased, letters and digits only, duplicates removed.
     * @param rawText text of the input box
     * @return one to 20 normalized ids
     * @throws EmburseImportException when empty, invalid, or more than 20 ids
     */
    public static List<String> parseReportIds(String rawText) {
        List<String> ids = tokenize(rawText, REPORT_ID_PATTERN, 'Report ids may contain letters and digits only');
        if (ids.isEmpty()) {
            throw new EmburseImportException('Enter at least one Emburse report id.');
        }
        if (ids.size() > MAX_IDS) {
            throw new EmburseImportException('Enter at most ' + MAX_IDS + ' Emburse report ids per request.');
        }
        if (joinIds(ids).length() > REPORT_IDS_MAX_CHARS) {
            throw new EmburseImportException('The report ids are too long. Use fewer ids.');
        }
        return ids;
    }

    /**
     * Parses an optional filter list (employee ids or project keys): trimmed, upper-cased, letters, digits and . _ -
     * @param rawText text of the input
     * @param label name used in error messages
     * @return zero to 20 normalized values
     * @throws EmburseImportException when invalid or too many
     */
    public static List<String> parseFilterIds(String rawText, String label) {
        List<String> ids = tokenize(rawText, FILTER_ID_PATTERN, label + ' may contain letters, digits and . _ - only');
        if (ids.size() > MAX_IDS) {
            throw new EmburseImportException('Enter at most ' + MAX_IDS + ' values for ' + label + '.');
        }
        String joined = joinIds(ids);
        if (joined != null && joined.length() > FILTER_IDS_MAX_CHARS) {
            throw new EmburseImportException(label + ' is too long. Use fewer values.');
        }
        return ids;
    }

    /**
     * @param ids list of ids
     * @return comma separated string, or null for a null or empty list
     */
    public static String joinIds(List<String> ids) {
        return (ids == null || ids.isEmpty()) ? null : String.join(ids, ',');
    }

    /**
     * @param stored comma separated ids as stored on the Run
     * @return list of ids; empty list for blank text
     */
    public static List<String> splitStored(String stored) {
        List<String> result = new List<String>();
        if (String.isBlank(stored)) {
            return result;
        }
        for (String part : stored.split(',')) {
            if (String.isNotBlank(part)) {
                result.add(part.trim());
            }
        }
        return result;
    }

    // ---------------------------------------------------------------- run records

    /**
     * Creates a Run record in status QUEUED (system mode, see class comment).
     * @param triggerType SCHEDULED, MANUAL_STANDARD or MANUAL_BY_REPORT
     * @param dryRun true for a dry run
     * @param lookbackDays look-back window in days
     * @param reportIds report ids (by-report runs), may be null
     * @param employeeIds employee id filter, may be null
     * @param projectKeys project key filter, may be null
     * @return the inserted Run, re-read so that the auto number Name is filled
     */
    public static Emburse_Import_Run__c createRun(
        String triggerType, Boolean dryRun, Integer lookbackDays,
        List<String> reportIds, List<String> employeeIds, List<String> projectKeys
    ) {
        return createRun(triggerType, dryRun, lookbackDays, reportIds, employeeIds, projectKeys, null, null);
    }

    /**
     * Creates a Run record in status QUEUED including the milestone filter and the line statuses of the run.
     * @param triggerType SCHEDULED, MANUAL_STANDARD or MANUAL_BY_REPORT
     * @param dryRun true for a dry run
     * @param lookbackDays look-back window in days
     * @param reportIds report ids (by-report runs), may be null
     * @param employeeIds employee id filter, may be null
     * @param projectKeys project key filter, may be null
     * @param milestoneKeys milestone id filter (Emburse allocation ids), may be null
     * @param lineStatuses Emburse line statuses to import, comma separated, may be null (import service default)
     * @return the inserted Run, re-read so that the auto number Name is filled
     */
    public static Emburse_Import_Run__c createRun(
        String triggerType, Boolean dryRun, Integer lookbackDays,
        List<String> reportIds, List<String> employeeIds, List<String> projectKeys,
        List<String> milestoneKeys, String lineStatuses
    ) {
        Emburse_Import_Run__c run = new Emburse_Import_Run__c(
            Trigger__c = triggerType,
            Status__c = STATUS_QUEUED,
            Dry_Run__c = dryRun == true,
            Lookback_Days__c = lookbackDays,
            Report_Ids__c = joinIds(reportIds),
            Employee_Ids__c = joinIds(employeeIds),
            Project_Keys__c = joinIds(projectKeys),
            Milestone_Keys__c = joinIds(milestoneKeys),
            Line_Statuses__c = String.isBlank(lineStatuses) ? null : lineStatuses,
            Requested_By__c = UserInfo.getUserId(),
            Started_At__c = System.now(),
            Poll_Attempts__c = 0
        );
        insert run;
        return getRunForJob(run.Id);
    }

    /**
     * Reads a Run for the background jobs (system mode). Exceptions_Json__c is not selected: it is only written.
     * @param runRecordId Id of the Run
     * @return the Run, or null when it does not exist
     */
    public static Emburse_Import_Run__c getRunForJob(Id runRecordId) {
        if (runRecordId == null) {
            return null;
        }
        List<Emburse_Import_Run__c> runs = [
            SELECT Id, Name, Run_Id__c, Trigger__c, Dry_Run__c, Report_Ids__c, Employee_Ids__c, Project_Keys__c,
                   Milestone_Keys__c, Line_Statuses__c, Lookback_Days__c, Status__c, Started_At__c, Finished_At__c, Received__c, Created_Count__c,
                   Updated_Count__c, Skipped_Duplicate__c, Adjusted__c, Excluded__c, Rejected__c, Failed__c,
                   Error_Text__c, Requested_By__c, Requested_By__r.Name, Poll_Attempts__c
            FROM Emburse_Import_Run__c
            WHERE Id = :runRecordId
            LIMIT 1
        ];
        return runs.isEmpty() ? null : runs[0];
    }

    /**
     * Finds a run that is still QUEUED or RUNNING and younger than ACTIVE_RUN_STALE_HOURS. Sees all users' runs.
     * @return Id of the newest active run, or null
     */
    public static Id findActiveRunId() {
        Datetime cutoff = System.now().addHours(-ACTIVE_RUN_STALE_HOURS);
        List<Emburse_Import_Run__c> runs = [
            SELECT Id FROM Emburse_Import_Run__c
            WHERE Status__c IN :ACTIVE_STATUSES AND CreatedDate >= :cutoff
            ORDER BY CreatedDate DESC
            LIMIT 1
        ];
        return runs.isEmpty() ? null : runs[0].Id;
    }

    /**
     * Saves changes made to a Run in memory (system mode).
     * @param run the Run to update
     */
    public static void saveRun(Emburse_Import_Run__c run) {
        update run;
    }

    /**
     * Sets a final status, the error text and the finish time in memory. Does not save.
     * @param run the Run
     * @param status the final status
     * @param errorText short technical reason, never a payload
     */
    public static void markFinal(Emburse_Import_Run__c run, String status, String errorText) {
        run.Status__c = status;
        run.Error_Text__c = truncate(errorText, ERROR_TEXT_MAX_CHARS);
        if (run.Finished_At__c == null) {
            run.Finished_At__c = System.now();
        }
    }

    /**
     * @param status a run status
     * @return true when the status is final
     */
    public static Boolean isTerminal(String status) {
        return status != null && TERMINAL_STATUSES.contains(status);
    }

    // ---------------------------------------------------------------- request and report mapping

    /**
     * Builds the JSON body of the POST to Mule: trigger, requestedBy (user id only), dryRun, lookbackDays,
     * reportIds[], employeeIds[], projectKeys[].
     * @param run the Run to start
     * @return the JSON text
     */
    public static String buildRequestJson(Emburse_Import_Run__c run) {
        Integer lookback = run.Lookback_Days__c == null ? null : run.Lookback_Days__c.intValue();
        Map<String, Object> body = new Map<String, Object>{
            'trigger' => run.Trigger__c,
            'requestedBy' => run.Requested_By__c,
            'dryRun' => run.Dry_Run__c == true,
            'lookbackDays' => lookback,
            'reportIds' => splitStored(run.Report_Ids__c),
            'employeeIds' => splitStored(run.Employee_Ids__c),
            'projectKeys' => splitStored(run.Project_Keys__c),
            'milestoneKeys' => splitStored(run.Milestone_Keys__c),
            'lineStatuses' => splitStored(run.Line_Statuses__c)
        };
        return JSON.serialize(body);
    }

    /**
     * Days Emburse did not answer for (CRTN-234/245, 2026-11-27): the run skipped them and went on; a rerun reads them.
     * Sets the count (zero when none) and the list, one entry per line. Does not save.
     * @param run the Run to update
     * @param failedDaysValue the failedDays value of the Mule report (a list of text, or null)
     */
    private static void applyFailedDays(Emburse_Import_Run__c run, Object failedDaysValue) {
        List<String> failedDays = new List<String>();
        if (failedDaysValue instanceof List<Object>) {
            for (Object entry : (List<Object>) failedDaysValue) {
                String text = asString(entry);
                if (text != null) {
                    failedDays.add(text);
                }
            }
        }
        run.Failed_Days_Count__c = failedDays.size();
        run.Failed_Days__c = failedDays.isEmpty() ? null : truncate(String.join(failedDays, '\n'), 5000);
    }

    /**
     * Reasons and totals of the Mule report (CRTN-234/245, 2026-11-30): the count per reason code of every line that was not
     * imported (so a large Excluded number can be explained), and how many REJECTED or FAILED lines the report holds
     * against how many were stored in Exceptions_Json__c (the Mule list is capped at 1000 and the stored text is cut
     * to fit the field). Does nothing when the report has none of these keys (an older Mule build). Does not save.
     * @param run the Run to update
     * @param report the parsed Mule report
     */
    @TestVisible
    private static void applyReasons(Emburse_Import_Run__c run, Map<String, Object> report) {
        Object reasonsValue = report.get('reasons');
        Decimal total = asDecimal(report.get('exceptionsTotal'));
        if (!(reasonsValue instanceof Map<String, Object>) && total == null) {
            return;
        }
        Map<String, Object> summary = new Map<String, Object>();
        if (reasonsValue instanceof Map<String, Object>) {
            summary.put('reasons', reasonsValue);
        }
        if (total != null) {
            Integer stored = countStoredExceptions(run.Exceptions_Json__c);
            summary.put('exceptionsTotal', total.intValue());
            summary.put('exceptionsStored', stored);
            summary.put('exceptionsCut', stored < total.intValue());
        }
        String text = JSON.serialize(summary);
        if (text.length() > REASONS_MAX_CHARS) {
            summary.remove('reasons');
            text = JSON.serialize(summary);
        }
        run.Reasons_Json__c = text;
    }

    private static Integer countStoredExceptions(String exceptionsJson) {
        if (String.isBlank(exceptionsJson)) {
            return 0;
        }
        try {
            return ((List<Object>) JSON.deserializeUntyped(exceptionsJson)).size();
        } catch (System.JSONException e) {
            return 0;
        } catch (System.TypeException e) {
            return 0;
        }
    }

    /**
     * Copies a Mule run report onto the Run in memory: status (only the statuses Mule reports), counts,
     * exceptions, finish time and error. The Mule report is authoritative, so the error text is replaced.
     * Does not save.
     * @param run the Run to update
     * @param responseBody body of GET .../expense-imports/{runId}
     * @throws EmburseImportException when the body is not a JSON object
     */
    public static void applyRunReport(Emburse_Import_Run__c run, String responseBody) {
        Map<String, Object> report;
        try {
            report = (Map<String, Object>) JSON.deserializeUntyped(responseBody);
        } catch (System.JSONException e) {
            throw new EmburseImportException('The result report of the import could not be read.', e);
        } catch (System.TypeException e) {
            throw new EmburseImportException('The result report of the import has an unexpected shape.', e);
        } catch (System.NullPointerException e) {
            throw new EmburseImportException('The result report of the import is empty.', e);
        }

        String status = asString(report.get('status'));
        if (status != null && MULE_STATUSES.contains(status)) {
            run.Status__c = status;
        }

        Object countsValue = report.get('counts');
        if (countsValue instanceof Map<String, Object>) {
            Map<String, Object> counts = (Map<String, Object>) countsValue;
            for (String key : COUNT_FIELDS.keySet()) {
                if (counts.containsKey(key)) {
                    run.put(COUNT_FIELDS.get(key), asDecimal(counts.get(key)));
                }
            }
        }

        Object exceptionsValue = report.get('exceptions');
        if (exceptionsValue instanceof List<Object>) {
            run.Exceptions_Json__c = serializeExceptions((List<Object>) exceptionsValue);
        }

        applyFailedDays(run, report.get('failedDays'));
        applyReasons(run, report); // CRTN-234/245 2026-11-30: reason counts and exception totals
        EmburseDataGapService.applySnapshot(run, report); // CRTN-234/245 2026-12-04: data-gap snapshot and count

        Datetime finishedAt = parseDatetime(report.get('finishedAt'));
        if (finishedAt != null) {
            run.Finished_At__c = finishedAt;
        }

        Object errorValue = report.get('error');
        if (errorValue instanceof Map<String, Object>) {
            Map<String, Object> error = (Map<String, Object>) errorValue;
            String code = asString(error.get('code'));
            String message = asString(error.get('message'));
            run.Error_Text__c = truncate(
                String.join(new List<String>{ code ?? 'ERROR', message ?? '' }, ': '), 2000
            );
        } else {
            run.Error_Text__c = null;
        }

        if (isTerminal(run.Status__c) && run.Finished_At__c == null) {
            run.Finished_At__c = System.now();
        }
    }

    /**
     * Serializes the exception list and, when longer than the field, drops entries from the end (20 percent at a
     * time) so the stored text is always a complete JSON array.
     * @param items list parsed from the Mule report
     * @return JSON array text of at most 131072 characters
     */
    public static String serializeExceptions(List<Object> items) {
        List<Object> kept = new List<Object>();
        if (items != null) {
            kept.addAll(items);
        }
        String serialized = JSON.serialize(kept);
        while (serialized.length() > EXCEPTIONS_MAX_CHARS && !kept.isEmpty()) {
            Integer keep = Integer.valueOf(Math.floor(kept.size() * 0.8));
            while (kept.size() > keep) {
                kept.remove(kept.size() - 1);
            }
            serialized = JSON.serialize(kept);
        }
        return serialized;
    }

    // ---------------------------------------------------------------- notification

    /**
     * Builds the failure email: run name, trigger, status and counts only. No exception text, no payload.
     * @param run the final Run (Name must be loaded)
     * @param recipient email address
     * @return the message, not sent
     */
    public static Messaging.SingleEmailMessage buildNotification(Emburse_Import_Run__c run, String recipient) {
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ recipient });
        mail.setSubject('Emburse import ' + run.Name + ': ' + run.Status__c);
        mail.setPlainTextBody(String.join(new List<String>{
            'Emburse to Certinia expense import',
            'Run: ' + run.Name,
            'Trigger: ' + run.Trigger__c,
            'Status: ' + run.Status__c,
            'Dry run: ' + (run.Dry_Run__c == true),
            'Received: ' + nz(run.Received__c),
            'Created: ' + nz(run.Created_Count__c),
            'Updated: ' + nz(run.Updated_Count__c),
            'Skipped duplicate: ' + nz(run.Skipped_Duplicate__c),
            'Adjusted: ' + nz(run.Adjusted__c),
            'Excluded: ' + nz(run.Excluded__c),
            'Rejected: ' + nz(run.Rejected__c),
            'Failed: ' + nz(run.Failed__c),
            '',
            'Open the Expense Import Run record in Salesforce for the details.'
        }, '\n'));
        mail.setSaveAsActivity(false);
        return mail;
    }

    /**
     * Sends the failure email when the final status is FAILED, COMPLETED_WITH_ERRORS, CONFLICT or UNKNOWN and a
     * recipient is configured. Never throws: a mail problem must not hide the run result.
     * @param run the final Run
     * @return true when a mail was handed to the mail service
     */
    public static Boolean notifyIfNeeded(Emburse_Import_Run__c run) {
        if (run == null || !NOTIFY_STATUSES.contains(run.Status__c)) {
            return false;
        }
        String recipient = getSettings().notifyEmail;
        if (String.isBlank(recipient)) {
            return false;
        }
        try {
            List<Messaging.SendEmailResult> results = Messaging.sendEmail(
                new List<Messaging.SingleEmailMessage>{ buildNotification(run, recipient) }, false
            );
            return !results.isEmpty() && results[0].isSuccess();
        } catch (System.EmailException e) {
            return false;
        } catch (System.NoAccessException e) {
            return false;
        }
    }

    // ---------------------------------------------------------------- helpers

    private static List<String> tokenize(String rawText, Pattern allowed, String invalidMessage) {
        List<String> result = new List<String>();
        if (String.isBlank(rawText)) {
            return result;
        }
        Set<String> seen = new Set<String>();
        for (String token : rawText.split('[,;\\s]+')) {
            String value = token.trim().toUpperCase('en_US');
            if (String.isEmpty(value)) {
                continue;
            }
            if (!allowed.matcher(value).matches()) {
                throw new EmburseImportException(invalidMessage + ': "' + value.abbreviate(24) + '".');
            }
            if (seen.add(value)) {
                result.add(value);
            }
        }
        return result;
    }

    private static String normalizePath(String path) {
        String value = String.isBlank(path) ? DEFAULT_MULE_PATH : path.trim();
        if (!value.startsWith('/')) {
            value = '/' + value;
        }
        return value.endsWith('/') ? value.substring(0, value.length() - 1) : value;
    }

    private static String truncate(String text, Integer maxChars) {
        return (text == null || text.length() <= maxChars) ? text : text.abbreviate(maxChars);
    }

    private static String asString(Object value) {
        return value instanceof String ? (String) value : null;
    }

    private static Decimal asDecimal(Object value) {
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

    private static Datetime parseDatetime(Object value) {
        String text = asString(value);
        if (String.isBlank(text)) {
            return null;
        }
        try {
            return (Datetime) JSON.deserialize('"' + text + '"', Datetime.class);
        } catch (System.JSONException e) {
            return null;
        }
    }

    private static Decimal nz(Decimal value) {
        return value == null ? 0 : value;
    }
}
