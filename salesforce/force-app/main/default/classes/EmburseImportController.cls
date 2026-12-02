/**
 * Apex controller of the emburseImportConsole LWC (CRTN-234/245).
 *
 * Every method first checks the custom permission with FeatureManagement.checkPermission: Emburse_Import_Run for
 * operator methods, Emburse_Import_Admin for admin methods. Reads of Run records use WITH USER_MODE, so the object
 * and field access of the permission sets applies. Writes (creating a Run, updating it) are done by
 * EmburseImportService, which is without sharing on purpose; the entry points here are the guard.
 *
 * A second run is refused while another Run is QUEUED or RUNNING (and younger than six hours).
 *
 * RESCHEDULING AND CUSTOM METADATA: Custom Metadata records cannot be changed with DML. Metadata.Operations
 * (enqueueDeployment) could write them, but it is asynchronous, needs a deploy-capable user, cannot be tested
 * without an org and is blocked by change-set rules in some orgs, so it is NOT used. Instead rescheduleJob() takes
 * hour, minute, days and enabled from the Admin tab and encodes them in the cron of the scheduled job (abort and
 * schedule again). The record Emburse_Import_Setting.Default stays the master switch (Enabled) and an extra day
 * guard; it is edited in Setup (Custom Metadata Types, Emburse Import Setting, Manage Records).
 */
public with sharing class EmburseImportController {

    private static final Integer DEFAULT_HISTORY_SIZE = 20;
    private static final Integer MAX_HISTORY_SIZE = 50;
    private static final String NO_PERMISSION_MESSAGE =
        'You do not have permission to use the Emburse import. Ask an administrator for the Emburse Certinia Integration permission set.';
    private static final String NO_ADMIN_PERMISSION_MESSAGE =
        'You do not have permission to change the Emburse import schedule. Ask an administrator for the Emburse Certinia Integration permission set.';
    private static final String GENERIC_ERROR_MESSAGE = 'The request could not be completed. Contact your administrator.';

    /** Run data returned to the console. */
    public class RunDto {
        @AuraEnabled public Id recordId;
        @AuraEnabled public String name;
        @AuraEnabled public String runId;
        @AuraEnabled public String triggerType;
        @AuraEnabled public String status;
        @AuraEnabled public Boolean dryRun;
        @AuraEnabled public String reportIds;
        @AuraEnabled public String employeeIds;
        @AuraEnabled public String projectKeys;
        @AuraEnabled public String milestoneKeys;
        @AuraEnabled public String lineStatuses;
        @AuraEnabled public Integer lookbackDays;
        @AuraEnabled public Datetime startedAt;
        @AuraEnabled public Datetime finishedAt;
        @AuraEnabled public Integer durationSeconds;
        @AuraEnabled public Integer received;
        @AuraEnabled public Integer createdCount;
        @AuraEnabled public Integer updatedCount;
        @AuraEnabled public Integer skippedDuplicate;
        @AuraEnabled public Integer adjusted;
        @AuraEnabled public Integer excluded;
        @AuraEnabled public Integer rejected;
        @AuraEnabled public Integer failed;
        @AuraEnabled public String exceptionsJson;
        @AuraEnabled public String errorText;
        @AuraEnabled public Integer pollAttempts;
        @AuraEnabled public String requestedByName;
        @AuraEnabled public Boolean isTerminal;
    }

    /** Settings and environment data returned to the console. */
    public class SettingsDto {
        /** What the scheduled job actually holds now (read from the job, not from the setting record). */
        @AuraEnabled public Integer scheduledHour;
        @AuraEnabled public Integer scheduledMinute;
        @AuraEnabled public String scheduledDays;
        @AuraEnabled public String scheduledTimeZone;
        @AuraEnabled public Boolean enabled;
        @AuraEnabled public Integer startHour;
        @AuraEnabled public Integer startMinute;
        @AuraEnabled public String daysOfWeek;
        @AuraEnabled public Boolean defaultDryRun;
        @AuraEnabled public Integer lookbackDays;
        @AuraEnabled public Integer maxReportIds;
        @AuraEnabled public Boolean isAdmin;
        @AuraEnabled public Boolean isSandbox;
        @AuraEnabled public Boolean jobScheduled;
        @AuraEnabled public Datetime nextFireTime;
        @AuraEnabled public String userTimeZone;
        @AuraEnabled public String notifyEmail;
        @AuraEnabled public Id activeRunRecordId;
        @AuraEnabled public Boolean showDryRun;
        @AuraEnabled public String manualLineStatuses;
        @AuraEnabled public String scheduledLineStatuses;
    }

    // ---------------------------------------------------------------- operator methods

    /**
     * Starts a run with the standard look-back window.
     * @param dryRun true for a dry run; null uses the Default_Dry_Run__c setting
     * @return the queued Run
     * @throws AuraHandledException without permission, while a run is active, or on an unexpected error
     */
    @AuraEnabled
    public static RunDto startStandardRun(Boolean dryRun) {
        requirePermission(EmburseImportService.PERMISSION_RUN, NO_PERMISSION_MESSAGE);
        try {
            EmburseImportService.Settings settings = EmburseImportService.getSettings();
            return launch(
                EmburseImportService.TRIGGER_MANUAL_STANDARD, resolveDryRun(dryRun, settings),
                settings.lookbackDays, null, null, null, null, settings.manualLineStatuses
            );
        } catch (EmburseImportException e) {
            throw auraError(e.getMessage());
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    /**
     * Starts a run for a list of Emburse report ids, ignoring the look-back window.
     * @param reportIdsText ids separated by commas or new lines; trimmed, upper-cased, letters and digits only, 1 to 20
     * @param employeeIds optional employee id filter
     * @param projectKeys optional project key filter
     * @param milestoneKeys optional milestone id filter (Emburse allocation ids, for example 65556_1)
     * @param dryRun true for a dry run (only when the setting Show Dry Run is on); null means a normal import
     * @return the queued Run
     * @throws AuraHandledException without permission, for invalid ids, while a run is active, or on an unexpected error
     */
    @AuraEnabled
    public static RunDto startRunByReportIds(
        String reportIdsText, String employeeIds, String projectKeys, String milestoneKeys, Boolean dryRun
    ) {
        requirePermission(EmburseImportService.PERMISSION_RUN, NO_PERMISSION_MESSAGE);
        try {
            // Report ids are optional: blank ids with at least one filter start a standard run (look-back window) narrowed by the filters.
            List<String> reportIds = String.isBlank(reportIdsText) ? new List<String>() : EmburseImportService.parseReportIds(reportIdsText);
            List<String> employees = EmburseImportService.parseFilterIds(employeeIds, 'Employee ids');
            List<String> projects = EmburseImportService.parseFilterIds(projectKeys, 'Project keys');
            List<String> milestones = EmburseImportService.parseFilterIds(milestoneKeys, 'Milestone ids');
            if (reportIds.isEmpty() && employees.isEmpty() && projects.isEmpty() && milestones.isEmpty()) {
                throw new EmburseImportException('Enter at least one filter: report ids, a report owner, project numbers or milestone ids.');
            }
            String triggerType = reportIds.isEmpty()
                ? EmburseImportService.TRIGGER_MANUAL_STANDARD
                : EmburseImportService.TRIGGER_MANUAL_BY_REPORT;
            EmburseImportService.Settings settings = EmburseImportService.getSettings();
            return launch(
                triggerType, resolveDryRun(dryRun, settings),
                settings.lookbackDays, reportIds, employees, projects, milestones, settings.manualLineStatuses
            );
        } catch (EmburseImportException e) {
            throw auraError(e.getMessage());
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    /**
     * Imports the Emburse expenses of one Certinia expense report again (record page quick action). The Emburse
     * report id is read from the report (Emburse_Report_ID__c; a split report keeps the Emburse id before the
     * first hyphen). Every line of that Emburse report is read, whatever the employee, project or milestone; the
     * configured line statuses still apply.
     * @param expenseReportId Id of the Certinia expense report the action was started on
     * @return the queued Run
     * @throws AuraHandledException without permission, for a report that is not from Emburse, while a run is active, or on an unexpected error
     */
    @AuraEnabled
    public static RunDto startRunForExpenseReport(Id expenseReportId) {
        requirePermission(EmburseImportService.PERMISSION_RUN, NO_PERMISSION_MESSAGE);
        try {
            List<pse__Expense_Report__c> reports = [
                SELECT Id, Emburse_Report_ID__c FROM pse__Expense_Report__c WHERE Id = :expenseReportId WITH USER_MODE LIMIT 1
            ];
            if (reports.isEmpty()) {
                throw new EmburseImportException('The expense report was not found or you cannot see it.');
            }
            List<String> reportIds = EmburseImportService.parseReportIds(resolveEmburseReportId(reports[0].Emburse_Report_ID__c));
            EmburseImportService.Settings settings = EmburseImportService.getSettings();
            return launch(
                EmburseImportService.TRIGGER_MANUAL_BY_REPORT, false, settings.lookbackDays,
                reportIds, null, null, null, settings.manualLineStatuses
            );
        } catch (EmburseImportException e) {
            throw auraError(e.getMessage());
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    /**
     * Turns the key stored on a Certinia expense report into the Emburse report id. A report that Emburse split by
     * milestone or project has the key PR123-65556_2; the Emburse report id is the part before the first hyphen.
     * @param storedKey value of Emburse_Report_ID__c
     * @return the Emburse report id
     * @throws EmburseImportException when the report has no Emburse report id
     */
    @TestVisible
    private static String resolveEmburseReportId(String storedKey) {
        if (String.isBlank(storedKey)) {
            throw new EmburseImportException('This expense report was not created by the Emburse import, so it has no Emburse report id.');
        }
        String trimmed = storedKey.trim();
        return trimmed.contains('-') ? trimmed.substringBefore('-') : trimmed;
    }

    /**
     * A dry run is only possible while the setting Show Dry Run is on (developer testing). Otherwise the request is
     * refused, and an empty value means a normal import.
     * @param requested value sent by the console, may be null
     * @param settings the settings record
     * @return true for a dry run
     * @throws EmburseImportException when a dry run is requested but not enabled
     */
    private static Boolean resolveDryRun(Boolean requested, EmburseImportService.Settings settings) {
        Boolean dry = requested ?? (settings.showDryRun == true && settings.defaultDryRun == true);
        if (dry && settings.showDryRun != true) {
            throw new EmburseImportException('Dry runs are not available. Start a normal import.');
        }
        return dry;
    }

    /**
     * Reads one Run for the status panel (not cacheable: the console polls it).
     * @param recordId Id of the Run; blank returns the newest Run
     * @return the Run including the exceptions JSON, or null when there is no Run
     * @throws AuraHandledException without permission, for an invalid or inaccessible Id
     */
    @AuraEnabled
    public static RunDto getRun(String recordId) {
        requirePermission(EmburseImportService.PERMISSION_RUN, NO_PERMISSION_MESSAGE);
        List<Emburse_Import_Run__c> runs;
        if (String.isBlank(recordId)) {
            runs = [
                SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Report_Ids__c, Employee_Ids__c,
                       Project_Keys__c, Milestone_Keys__c, Line_Statuses__c, Lookback_Days__c, Started_At__c, Finished_At__c, Received__c,
                       Created_Count__c, Updated_Count__c, Skipped_Duplicate__c, Adjusted__c, Excluded__c,
                       Rejected__c, Failed__c, Exceptions_Json__c, Error_Text__c, Poll_Attempts__c,
                       Requested_By__r.Name
                FROM Emburse_Import_Run__c
                WITH USER_MODE
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
        } else {
            Id parsedId = parseRunId(recordId);
            runs = [
                SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Report_Ids__c, Employee_Ids__c,
                       Project_Keys__c, Milestone_Keys__c, Line_Statuses__c, Lookback_Days__c, Started_At__c, Finished_At__c, Received__c,
                       Created_Count__c, Updated_Count__c, Skipped_Duplicate__c, Adjusted__c, Excluded__c,
                       Rejected__c, Failed__c, Exceptions_Json__c, Error_Text__c, Poll_Attempts__c,
                       Requested_By__r.Name
                FROM Emburse_Import_Run__c
                WHERE Id = :parsedId
                WITH USER_MODE
                LIMIT 1
            ];
            if (runs.isEmpty()) {
                throw auraError('Run not found or not accessible.');
            }
        }
        return runs.isEmpty() ? null : toDto(runs[0], true);
    }

    /**
     * Reads the latest Runs for the history tab (without the exceptions JSON).
     * @param limitSize number of rows; default 20, between 1 and 50
     * @return Runs, newest first
     * @throws AuraHandledException without permission
     */
    @AuraEnabled
    public static List<RunDto> getHistory(Integer limitSize) {
        requirePermission(EmburseImportService.PERMISSION_RUN, NO_PERMISSION_MESSAGE);
        Integer rowLimit = Math.min(Math.max(limitSize ?? DEFAULT_HISTORY_SIZE, 1), MAX_HISTORY_SIZE);
        List<RunDto> result = new List<RunDto>();
        for (Emburse_Import_Run__c run : [
            SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Milestone_Keys__c, Line_Statuses__c, Lookback_Days__c, Started_At__c,
                   Finished_At__c, Received__c, Created_Count__c, Updated_Count__c, Skipped_Duplicate__c,
                   Adjusted__c, Excluded__c, Rejected__c, Failed__c, Poll_Attempts__c, Requested_By__r.Name,
                   Report_Ids__c, Employee_Ids__c, Project_Keys__c, Error_Text__c
            FROM Emburse_Import_Run__c
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT :rowLimit
        ]) {
            result.add(toDto(run, false));
        }
        return result;
    }

    /**
     * Returns the settings, the environment label data and the state of the scheduled job. The notification
     * address is only returned to administrators.
     * @return settings for the console
     * @throws AuraHandledException without permission
     */
    @AuraEnabled
    public static SettingsDto getSettings() {
        requirePermission(EmburseImportService.PERMISSION_RUN, NO_PERMISSION_MESSAGE);
        return buildSettingsDto();
    }

    // ---------------------------------------------------------------- admin methods

    /**
     * Aborts the scheduled job and, when enabled, schedules it again with the values from the Admin tab.
     * Does not change the Custom Metadata record (see the class comment). The job runs in the time zone of the
     * user who calls this method.
     * @param hour hour 0 to 23
     * @param minute minute 0 to 59
     * @param days comma separated MON,TUE,...; blank means every day
     * @param enabled true to schedule, false to only abort the job
     * @return the settings after the change
     * @throws AuraHandledException without the admin permission or for invalid values
     */
    @AuraEnabled
    public static SettingsDto rescheduleJob(Integer hour, Integer minute, String days, Boolean enabled) {
        requirePermission(EmburseImportService.PERMISSION_ADMIN, NO_ADMIN_PERMISSION_MESSAGE);
        try {
            if (enabled == true) {
                EmburseImportScheduler.schedule(hour, minute, days);
            } else {
                EmburseImportScheduler.unschedule();
            }
            return buildSettingsDto();
        } catch (EmburseImportException e) {
            throw auraError(e.getMessage());
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    // ---------------------------------------------------------------- helpers

    private static RunDto launch(
        String triggerType, Boolean dryRun, Integer lookbackDays,
        List<String> reportIds, List<String> employeeIds, List<String> projectKeys,
        List<String> milestoneKeys, String lineStatuses
    ) {
        if (EmburseImportService.findActiveRunId() != null) {
            throw new EmburseImportException('A run is already in progress. Wait for it to finish before starting another one.');
        }
        Emburse_Import_Run__c run = EmburseImportService.createRun(
            triggerType, dryRun, lookbackDays, reportIds, employeeIds, projectKeys, milestoneKeys, lineStatuses
        );
        System.enqueueJob(new EmburseImportCallout(run.Id, 1));
        return toDto(run, false);
    }

    private static SettingsDto buildSettingsDto() {
        EmburseImportService.Settings settings = EmburseImportService.getSettings();
        Boolean admin = FeatureManagement.checkPermission(EmburseImportService.PERMISSION_ADMIN);
        List<CronTrigger> jobs = EmburseImportScheduler.findJobsOrEmpty();
        SettingsDto dto = new SettingsDto();
        dto.enabled = settings.enabled;
        dto.startHour = settings.startHour;
        dto.startMinute = settings.startMinute;
        dto.daysOfWeek = settings.daysOfWeek;
        dto.defaultDryRun = settings.defaultDryRun;
        dto.lookbackDays = settings.lookbackDays;
        dto.maxReportIds = EmburseImportService.MAX_IDS;
        dto.isAdmin = admin;
        // Sandbox hosts contain '.sandbox.' (Organization is not readable by every user).
        dto.isSandbox = URL.getOrgDomainUrl().getHost().contains('.sandbox.');
        dto.jobScheduled = !jobs.isEmpty();
        dto.nextFireTime = jobs.isEmpty() ? null : jobs[0].NextFireTime;
        if (!jobs.isEmpty()) {
            dto.scheduledTimeZone = jobs[0].TimeZoneSidKey;
            EmburseImportScheduler.CronParts parts = EmburseImportScheduler.parseCron(jobs[0].CronExpression);
            if (parts != null) {
                dto.scheduledHour = parts.hour;
                dto.scheduledMinute = parts.minute;
                dto.scheduledDays = parts.days;
            }
        }
        dto.userTimeZone = UserInfo.getTimeZone().getID();
        dto.notifyEmail = admin ? settings.notifyEmail : null;
        dto.activeRunRecordId = EmburseImportService.findActiveRunId();
        dto.showDryRun = settings.showDryRun;
        dto.manualLineStatuses = settings.manualLineStatuses;
        dto.scheduledLineStatuses = settings.scheduledLineStatuses;
        return dto;
    }

    private static RunDto toDto(Emburse_Import_Run__c run, Boolean includeExceptions) {
        RunDto dto = new RunDto();
        dto.recordId = run.Id;
        dto.name = run.Name;
        dto.runId = run.Run_Id__c;
        dto.triggerType = run.Trigger__c;
        dto.status = run.Status__c;
        dto.dryRun = run.Dry_Run__c;
        dto.reportIds = run.Report_Ids__c;
        dto.employeeIds = run.Employee_Ids__c;
        dto.projectKeys = run.Project_Keys__c;
        dto.milestoneKeys = run.Milestone_Keys__c;
        dto.lineStatuses = run.Line_Statuses__c;
        dto.lookbackDays = toInteger(run.Lookback_Days__c);
        dto.startedAt = run.Started_At__c;
        dto.finishedAt = run.Finished_At__c;
        dto.durationSeconds = secondsBetween(run.Started_At__c, run.Finished_At__c); // same value as the formula Duration_Seconds__c
        dto.received = toInteger(run.Received__c);
        dto.createdCount = toInteger(run.Created_Count__c);
        dto.updatedCount = toInteger(run.Updated_Count__c);
        dto.skippedDuplicate = toInteger(run.Skipped_Duplicate__c);
        dto.adjusted = toInteger(run.Adjusted__c);
        dto.excluded = toInteger(run.Excluded__c);
        dto.rejected = toInteger(run.Rejected__c);
        dto.failed = toInteger(run.Failed__c);
        dto.errorText = run.Error_Text__c;
        dto.pollAttempts = toInteger(run.Poll_Attempts__c);
        dto.requestedByName = run.Requested_By__r?.Name;
        dto.isTerminal = EmburseImportService.isTerminal(run.Status__c);
        if (includeExceptions) {
            dto.exceptionsJson = run.Exceptions_Json__c;
        }
        return dto;
    }

    /**
     * Whole seconds between two times, rounded like the formula field Duration_Seconds__c.
     * @param startedAt start time
     * @param finishedAt finish time
     * @return seconds, or null when either time is missing or the order is wrong
     */
    private static Integer secondsBetween(Datetime startedAt, Datetime finishedAt) {
        if (startedAt == null || finishedAt == null || finishedAt < startedAt) {
            return null;
        }
        return Math.round((finishedAt.getTime() - startedAt.getTime()) / 1000.0);
    }

    private static Integer toInteger(Decimal value) {
        return value == null ? null : value.intValue();
    }

    private static Id parseRunId(String recordId) {
        try {
            Id parsed = Id.valueOf(recordId);
            if (parsed.getSObjectType() != Emburse_Import_Run__c.SObjectType) {
                throw auraError('Run not found or not accessible.');
            }
            return parsed;
        } catch (System.StringException e) {
            throw auraError('Run not found or not accessible.');
        }
    }

    private static void requirePermission(String permissionName, String message) {
        if (!FeatureManagement.checkPermission(permissionName)) {
            throw auraError(message);
        }
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }

    // The cause is kept for logs and tests; the user only sees the sanitized message.
    private static AuraHandledException auraError(String message, Exception cause) {
        AuraHandledException error = auraError(message);
        error.initCause(cause);
        return error;
    }
}
