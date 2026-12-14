/**
 * Service layer of the Certinia to Emburse project (allocation) sync (CRTN-265/246, TDD-INT-002 and TDD-INT-003).
 *
 * Builds the request JSON for Mule (POST /prc-project-feed/api/v1/feed-runs), creates and updates
 * Emburse_Project_Sync_Run__c and Emburse_Project_Sync_Item__c records, maps the Mule run report (see
 * src/main/resources/api/prc-project-feed.oas.yaml, FeedRunReport with `outcomes`) onto them, keeps the sync status
 * fields of pse__Milestone__c up to date, classifies reasons for retry and starts automatic retries.
 *
 * SHARING: this class is intentionally WITHOUT SHARING, for the same reason as EmburseImportService. The Run and Item
 * objects are Private and read-only for users; every write to them comes through this class, including writes made by
 * the scheduler and by queueable jobs that run as different users. The same applies to the four sync fields it writes
 * on pse__Milestone__c (status, last synced, message, last run), which no user edits by hand. It is only reached from
 * entry points that check the custom permission first (EmburseProjectSyncController checks Emburse_Project_Sync_Run or
 * Emburse_Project_Sync_Admin; EmburseProjectSyncScheduler is started by the admin-owned job). DML here runs in system
 * mode on purpose and writes only those fields.
 */
public without sharing class EmburseProjectSyncService {

    /** Trigger value of the daily scheduled run. */
    public static final String TRIGGER_SCHEDULED = 'SCHEDULED';
    /** Trigger value of a run started by a person (quick action or console). */
    public static final String TRIGGER_MANUAL = 'MANUAL';
    /** Trigger value of a run started by a person to retry failed milestones. */
    public static final String TRIGGER_RETRY = 'RETRY';
    /** Trigger value of a run started by the system to retry failed milestones of a scheduled run. */
    public static final String TRIGGER_AUTO_RETRY = 'AUTO_RETRY';
    /** Run started by a change in Salesforce (EmburseEventSyncQueueable), after the event sync kill switch is turned on. */
    public static final String TRIGGER_EVENT = 'EVENT';

    public static final String MODE_ALL = 'ALL';
    public static final String MODE_BY_ID = 'BY_ID';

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

    public static final String OUTCOME_SENT = 'SENT';
    public static final String OUTCOME_CLOSED = 'CLOSED';
    /** Message of the exception that startByMilestones throws while another run is active (the event sync waits and tries again on it). */
    public static final String ACTIVE_RUN_MESSAGE = 'An allocation sync is already in progress. Wait for it to finish before starting another one.';
    public static final String OUTCOME_WOULD_SEND = 'WOULD_SEND';
    public static final String OUTCOME_WOULD_CLOSE = 'WOULD_CLOSE';
    public static final String OUTCOME_UNCHANGED = 'UNCHANGED';
    public static final String OUTCOME_HELD = 'HELD';
    public static final String OUTCOME_SKIPPED = 'SKIPPED';
    public static final String OUTCOME_FAILED = 'FAILED';
    /** The outcome values of the Item picklist (Mule outcome values). */
    public static final Set<String> OUTCOME_VALUES = new Set<String>{
        OUTCOME_SENT, OUTCOME_CLOSED, OUTCOME_WOULD_SEND, OUTCOME_WOULD_CLOSE, OUTCOME_UNCHANGED,
        OUTCOME_HELD, OUTCOME_SKIPPED, OUTCOME_FAILED
    };

    public static final String RETRY_RETRYABLE = 'RETRYABLE';
    public static final String RETRY_DATA_FIX = 'DATA_FIX';
    public static final String RETRY_BLOCKED = 'BLOCKED';
    public static final String RETRY_NONE = 'NONE';

    /** Reasons that only a data change can fix (key, client number, person). */
    @TestVisible private static final Set<String> DATA_FIX_REASONS = new Set<String>{
        'KEY_MISSING', 'CLIENT_MISSING', 'PERSON_NOT_IN_EMBURSE'
    };
    /** Reasons that need a decision or a configuration change, not a retry. */
    @TestVisible private static final Set<String> BLOCKED_REASONS = new Set<String>{
        'REOPEN_NOT_CONFIRMED', 'WRITE_DISABLED', 'NOT_OPEN_NOT_SENT'
    };

    /**
     * Reasons of a SENT result that mean "sent, but data is missing": the milestone stays Synced, keeps the reason as its message
     * and the repair list of the console includes it, so a data gap never hides behind a green status.
     */
    public static final Set<String> NOTICE_REASONS = new Set<String>{ 'APPROVER_OMITTED', 'RESOURCE_ID_MISSING' };

    public static final String SYNC_NOT_SYNCED = 'Not Synced';
    public static final String SYNC_QUEUED = 'Queued';
    public static final String SYNC_SYNCED = 'Synced';
    public static final String SYNC_CLOSED = 'Closed in Emburse';
    public static final String SYNC_HELD = 'Held';
    public static final String SYNC_FAILED = 'Failed';
    public static final String SYNC_SKIPPED = 'Skipped';
    /** Milestone statuses that mean "nothing was sent yet or the last attempt did not succeed". */
    private static final Set<String> OPEN_SYNC_STATUSES = new Set<String>{
        SYNC_NOT_SYNCED, SYNC_QUEUED, SYNC_HELD, SYNC_FAILED, SYNC_SKIPPED
    };

    /** Custom permission that every operator method checks. */
    public static final String PERMISSION_RUN = 'Emburse_Project_Sync_Run';
    /** Custom permission that every admin method checks. */
    public static final String PERMISSION_ADMIN = 'Emburse_Project_Sync_Admin';
    /** Named Credential (and External Credential) that holds the Mule base URL and the X-APIM-ID header. */
    public static final String NAMED_CREDENTIAL = 'Mule_Integration_API';
    /** Default Mule path, used when the setting record or its field is missing. */
    public static final String DEFAULT_MULE_PATH = '/prc-project-feed/api/v1/feed-runs';

    /** Largest number of milestones of one request: the Mule maxItems of milestoneIds. */
    public static final Integer MAX_MILESTONES_HARD = 200;
    /** Most outcomes of one report that are applied in one transaction (Mule caps the list at 2000). */
    public static final Integer MAX_OUTCOMES = 3000;
    /** A QUEUED or RUNNING run older than this is treated as stuck and no longer blocks a new run. */
    public static final Integer ACTIVE_RUN_STALE_HOURS = 6;
    /** Delay before an automatic retry run starts. */
    public static final Integer AUTO_RETRY_DELAY_MINUTES = 10;

    private static final Integer ERROR_TEXT_MAX_CHARS = 32768;
    private static final Integer REASONS_MAX_CHARS = 32768;
    private static final Integer TEXT_FIELD_MAX_CHARS = 255;
    private static final Map<String, String> COUNT_FIELDS = new Map<String, String>{
        'received' => 'Received__c',
        'sent' => 'Sent_Count__c',
        'closed' => 'Closed_Count__c',
        'wouldSend' => 'Would_Send_Count__c',
        'wouldClose' => 'Would_Close_Count__c',
        'unchanged' => 'Unchanged_Count__c',
        'held' => 'Held_Count__c',
        'skipped' => 'Skipped_Count__c',
        'failed' => 'Failed_Count__c'
    };

    /** Values of the Emburse_Project_Sync_Setting__mdt record Default, with safe defaults when it is missing. */
    public class Settings {
        public Boolean enabled = false;
        public Integer startHour = 5;
        public Integer startMinute = 0;
        public String daysOfWeek = 'MON,TUE,WED,THU,FRI,SAT,SUN';
        public Boolean defaultDryRun = true;
        public String mulePath = DEFAULT_MULE_PATH;
        public Integer maxPollAttempts = 30;
        public Integer autoRetryMax = 2;
        public String notifyEmail;
        public Integer retentionDays = 90;
        public Integer maxMilestonesPerRun = MAX_MILESTONES_HARD;
        /** Milestone names must end with this text to be listed and synced (Mule allocationSync.revenueMilestoneNameSuffix). Blank = no rule. */
        public String revenueMilestoneSuffix = 'Revenue Milestone';
        /** Kill switch of the change-driven sync (Event_Sync_Enabled__c). False until the developer turns it on. */
        public Boolean eventSyncEnabled = false;
    }

    /** One record result of the Mule report: a milestone id, the allocation key, the outcome and the reason. */
    public class Outcome {
        public Id milestoneId;
        public String key;
        public String outcome;
        public String reason;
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
        Emburse_Project_Sync_Setting__mdt record = Emburse_Project_Sync_Setting__mdt.getInstance('Default');
        if (record == null) {
            return result;
        }
        result.enabled = record.Enabled__c == true;
        result.startHour = record.Start_Hour__c?.intValue() ?? result.startHour;
        result.startMinute = record.Start_Minute__c?.intValue() ?? result.startMinute;
        result.daysOfWeek = record.Days_Of_Week__c;
        result.defaultDryRun = record.Default_Dry_Run__c != false;
        result.mulePath = normalizePath(record.Mule_Path__c);
        result.maxPollAttempts = record.Max_Poll_Attempts__c?.intValue() ?? result.maxPollAttempts;
        result.autoRetryMax = record.Auto_Retry_Max__c?.intValue() ?? result.autoRetryMax;
        result.notifyEmail = record.Notify_Email__c;
        result.retentionDays = record.Retention_Days__c?.intValue() ?? result.retentionDays;
        result.maxMilestonesPerRun = clampMaxMilestones(record.Max_Milestones_Per_Run__c?.intValue());
        result.revenueMilestoneSuffix = record.Revenue_Milestone_Suffix__c;
        result.eventSyncEnabled = record.Event_Sync_Enabled__c == true;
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

    /**
     * @param value configured maximum, may be null
     * @return a value between 1 and MAX_MILESTONES_HARD (the Mule limit); the hard limit when null
     */
    public static Integer clampMaxMilestones(Integer value) {
        if (value == null || value < 1) {
            return MAX_MILESTONES_HARD;
        }
        return Math.min(value, MAX_MILESTONES_HARD);
    }

    // ---------------------------------------------------------------- id validation

    /**
     * Validates the milestone ids chosen by a user: Salesforce ids of pse__Milestone__c, duplicates removed.
     * @param rawIds ids as text (15 or 18 characters)
     * @param maxCount largest allowed number of milestones
     * @return one or more 18 character ids in the given order
     * @throws EmburseProjectSyncException when empty, invalid, of another object, or more than maxCount
     */
    public static List<Id> parseMilestoneIds(List<String> rawIds, Integer maxCount) {
        List<Id> result = new List<Id>();
        if (rawIds == null || rawIds.isEmpty()) {
            throw new EmburseProjectSyncException('Select at least one milestone.');
        }
        Set<Id> seen = new Set<Id>();
        for (String text : rawIds) {
            if (String.isBlank(text)) {
                continue;
            }
            Id parsed = parseMilestoneId(text.trim());
            if (parsed == null) {
                throw new EmburseProjectSyncException('A selected value is not a milestone id.');
            }
            if (seen.add(parsed)) {
                result.add(parsed);
            }
        }
        if (result.isEmpty()) {
            throw new EmburseProjectSyncException('Select at least one milestone.');
        }
        Integer limitSize = clampMaxMilestones(maxCount);
        if (result.size() > limitSize) {
            throw new EmburseProjectSyncException('Select at most ' + limitSize + ' milestones per sync.');
        }
        return result;
    }

    /**
     * @param text a Salesforce id as text
     * @return the 18 character id when it is the id of a pse__Milestone__c, otherwise null
     */
    public static Id parseMilestoneId(String text) {
        if (String.isBlank(text)) {
            return null;
        }
        try {
            Id parsed = Id.valueOf(text);
            return parsed.getSObjectType() == pse__Milestone__c.SObjectType ? parsed : null;
        } catch (System.StringException e) {
            return null;
        }
    }

    // ---------------------------------------------------------------- run records

    /**
     * Creates a Run record in status QUEUED (system mode, see class comment).
     * @param triggerType SCHEDULED, MANUAL, RETRY, AUTO_RETRY or EVENT
     * @param dryRun true for a dry run
     * @param mode ALL or BY_ID
     * @param retryOfRunId the Run this one retries, may be null
     * @param retryAttempt number of the retry (0 or null for a first run)
     * @return the inserted Run, re-read so that the auto number Name is filled
     */
    public static Emburse_Project_Sync_Run__c createRun(
        String triggerType, Boolean dryRun, String mode, Id retryOfRunId, Integer retryAttempt
    ) {
        Emburse_Project_Sync_Run__c run = new Emburse_Project_Sync_Run__c(
            Trigger__c = triggerType,
            Status__c = STATUS_QUEUED,
            Dry_Run__c = dryRun == true,
            Mode__c = mode ?? MODE_ALL,
            Requested_By__c = UserInfo.getUserId(),
            Started_At__c = System.now(),
            Poll_Attempts__c = 0,
            Retry_Of__c = retryOfRunId,
            Retry_Attempt__c = retryAttempt ?? 0
        );
        insert run;
        return getRunForJob(run.Id);
    }

    /**
     * Reads a Run for the background jobs (system mode).
     * @param runRecordId Id of the Run
     * @return the Run, or null when it does not exist
     */
    public static Emburse_Project_Sync_Run__c getRunForJob(Id runRecordId) {
        if (runRecordId == null) {
            return null;
        }
        List<Emburse_Project_Sync_Run__c> runs = [
            SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Mode__c, Write_Active__c, Requested_By__c,
                   Started_At__c, Finished_At__c, Received__c, Sent_Count__c, Closed_Count__c, Would_Send_Count__c,
                   Would_Close_Count__c, Unchanged_Count__c, Held_Count__c, Skipped_Count__c, Failed_Count__c,
                   Error_Text__c, Poll_Attempts__c, Retry_Of__c, Retry_Of__r.Name, Retry_Attempt__c, Requested_By__r.Name
            FROM Emburse_Project_Sync_Run__c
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
        List<Emburse_Project_Sync_Run__c> runs = [
            SELECT Id FROM Emburse_Project_Sync_Run__c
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
    public static void saveRun(Emburse_Project_Sync_Run__c run) {
        update run;
    }

    /**
     * Sets a final status, the error text and the finish time in memory. Does not save.
     * @param run the Run
     * @param status the final status
     * @param errorText short technical reason, never a payload
     */
    public static void markFinal(Emburse_Project_Sync_Run__c run, String status, String errorText) {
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

    // ---------------------------------------------------------------- starting a sync

    /**
     * Starts a sync of the given milestones: checks that no run is active, creates the Run (BY_ID) and one pending Item
     * per milestone (they hold the request), marks the milestones Queued (real runs only) and enqueues the callout.
     * @param milestoneIds validated milestone ids (at most MAX_MILESTONES_HARD)
     * @param dryRun true for a dry run
     * @param triggerType MANUAL, RETRY, AUTO_RETRY or EVENT
     * @param retryOfRunId the Run that is retried, may be null
     * @param retryAttempt number of the retry, may be null
     * @param delayMinutes minutes before the callout starts, null or 0 for at once
     * @return the queued Run
     * @throws EmburseProjectSyncException while a run is active or when a milestone no longer exists
     */
    public static Emburse_Project_Sync_Run__c startByMilestones(
        List<Id> milestoneIds, Boolean dryRun, String triggerType, Id retryOfRunId, Integer retryAttempt, Integer delayMinutes
    ) {
        if (findActiveRunId() != null) {
            throw new EmburseProjectSyncException(ACTIVE_RUN_MESSAGE);
        }
        Map<Id, pse__Milestone__c> milestones = loadMilestones(new Set<Id>(milestoneIds));
        if (milestones.size() != new Set<Id>(milestoneIds).size()) {
            throw new EmburseProjectSyncException('One or more milestones were not found.');
        }
        Emburse_Project_Sync_Run__c run = createRun(triggerType, dryRun, MODE_BY_ID, retryOfRunId, retryAttempt);
        List<Emburse_Project_Sync_Item__c> pending = new List<Emburse_Project_Sync_Item__c>();
        for (Id milestoneId : milestoneIds) {
            pse__Milestone__c milestone = milestones.get(milestoneId);
            pending.add(new Emburse_Project_Sync_Item__c(
                Run__c = run.Id,
                Milestone__c = milestone.Id,
                Milestone_Id__c = String.valueOf(milestone.Id),
                Project__c = milestone.pse__Project__c,
                Allocation_Key__c = String.valueOf(milestone.Id), // the allocation key sent to Emburse is the Milestone Id (2026-12-11)
                Retry_Count__c = run.Retry_Attempt__c
            ));
        }
        insert pending;
        if (dryRun != true) {
            queueMilestones(milestones.values());
        }
        Queueable job = new EmburseProjectSyncCallout(run.Id, 1);
        if (delayMinutes != null && delayMinutes > 0) {
            System.enqueueJob(job, delayMinutes);
        } else {
            System.enqueueJob(job);
        }
        return run;
    }

    /**
     * Marks milestones whose last attempt did not succeed (or that were never synced) as Queued. A milestone that is
     * already Synced or Closed in Emburse keeps its status, so a re-sync never hides a good state. Failures of this
     * write are ignored: the status is informational and the run goes on.
     * @param milestones milestones read with the sync fields
     */
    private static void queueMilestones(List<pse__Milestone__c> milestones) {
        List<pse__Milestone__c> changed = new List<pse__Milestone__c>();
        for (pse__Milestone__c milestone : milestones) {
            String current = milestone.Emburse_Allocation_Sync_Status__c ?? SYNC_NOT_SYNCED;
            if (OPEN_SYNC_STATUSES.contains(current) && current != SYNC_QUEUED) {
                milestone.Emburse_Allocation_Sync_Status__c = SYNC_QUEUED;
                milestone.Emburse_Allocation_Sync_Message__c = null;
                changed.add(milestone);
            }
        }
        if (!changed.isEmpty()) {
            Database.update(changed, false);
        }
    }

    private static Map<Id, pse__Milestone__c> loadMilestones(Set<Id> milestoneIds) {
        return new Map<Id, pse__Milestone__c>([
            SELECT Id, pse__Project__c, Emburse_Allocation_Sync_Status__c,
                   Emburse_Allocation_Last_Synced__c, Emburse_Allocation_Sync_Message__c, Emburse_Allocation_Last_Run__c
            FROM pse__Milestone__c
            WHERE Id IN :milestoneIds
        ]);
    }

    /**
     * @param runRecordId the Run whose request is read
     * @return the milestone ids stored on the pending Items of a BY_ID Run, oldest first, at most the setting maximum
     */
    public static List<String> loadRequestMilestoneIds(Id runRecordId) {
        Integer maxCount = getSettings().maxMilestonesPerRun;
        List<String> ids = new List<String>();
        for (Emburse_Project_Sync_Item__c item : [
            SELECT Milestone_Id__c
            FROM Emburse_Project_Sync_Item__c
            WHERE Run__c = :runRecordId
            ORDER BY CreatedDate ASC, Id ASC
            LIMIT :maxCount
        ]) {
            if (String.isNotBlank(item.Milestone_Id__c)) {
                ids.add(item.Milestone_Id__c);
            }
        }
        return ids;
    }

    // ---------------------------------------------------------------- request and report mapping

    /**
     * @param triggerType the Run trigger
     * @return the value of the Mule trigger enum: SCHEDULED for the daily job and its automatic retries, EVENT for a change-driven run, MANUAL otherwise
     */
    public static String muleTrigger(String triggerType) {
        if (triggerType == TRIGGER_EVENT) {
            return 'EVENT';
        }
        return (triggerType == TRIGGER_SCHEDULED || triggerType == TRIGGER_AUTO_RETRY) ? 'SCHEDULED' : 'MANUAL';
    }

    /**
     * Builds the JSON body of the POST to Mule: dryRun, mode, trigger, requestedBy (user id only) and, for BY_ID,
     * milestoneIds[]. Nothing else: the Mule contract rejects unknown fields.
     * @param run the Run to start
     * @param milestoneIds milestone ids of a BY_ID run (ignored for ALL)
     * @return the JSON text
     */
    public static String buildRequestJson(Emburse_Project_Sync_Run__c run, List<String> milestoneIds) {
        String mode = run.Mode__c ?? MODE_ALL;
        Map<String, Object> body = new Map<String, Object>{
            'dryRun' => run.Dry_Run__c == true,
            'mode' => mode,
            'trigger' => muleTrigger(run.Trigger__c)
        };
        if (run.Requested_By__c != null) {
            body.put('requestedBy', String.valueOf(run.Requested_By__c));
        }
        if (mode == MODE_BY_ID) {
            body.put('milestoneIds', milestoneIds ?? new List<String>());
        }
        return JSON.serialize(body);
    }

    /**
     * Parses the body of GET .../feed-runs/{runId}.
     * @param responseBody the JSON text
     * @return the report as a map
     * @throws EmburseProjectSyncException when the body is not a JSON object
     */
    public static Map<String, Object> parseReport(String responseBody) {
        try {
            return (Map<String, Object>) JSON.deserializeUntyped(responseBody);
        } catch (System.JSONException e) {
            throw new EmburseProjectSyncException('The result report of the sync could not be read.', e);
        } catch (System.TypeException e) {
            throw new EmburseProjectSyncException('The result report of the sync has an unexpected shape.', e);
        } catch (System.NullPointerException e) {
            throw new EmburseProjectSyncException('The result report of the sync is empty.', e);
        }
    }

    /**
     * Copies a Mule run report onto the Run in memory: status (only the statuses Mule reports), counts, write flag,
     * reasons, finish time and error. The Mule report is authoritative, so the error text is replaced. Does not save.
     * @param run the Run to update
     * @param report the parsed Mule report
     */
    public static void applyRunReport(Emburse_Project_Sync_Run__c run, Map<String, Object> report) {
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
        if (report.get('writeActive') instanceof Boolean) {
            run.Write_Active__c = (Boolean) report.get('writeActive');
        }
        applyReasons(run, report);

        Datetime finishedAt = parseDatetime(report.get('finishedAt'));
        if (finishedAt != null) {
            run.Finished_At__c = finishedAt;
        }
        Object errorValue = report.get('error');
        if (errorValue instanceof Map<String, Object>) {
            Map<String, Object> error = (Map<String, Object>) errorValue;
            String code = asString(error.get('code'));
            String message = asString(error.get('message'));
            run.Error_Text__c = truncate(String.join(new List<String>{ code ?? 'ERROR', message ?? '' }, ': '), 2000);
        } else {
            run.Error_Text__c = null;
        }
        if (isTerminal(run.Status__c) && run.Finished_At__c == null) {
            run.Finished_At__c = System.now();
        }
    }

    private static void applyReasons(Emburse_Project_Sync_Run__c run, Map<String, Object> report) {
        Object reasonsValue = report.get('reasons');
        Decimal exceptionsTotal = asDecimal(report.get('exceptionsTotal'));
        Decimal outcomesTotal = asDecimal(report.get('outcomesTotal'));
        if (!(reasonsValue instanceof Map<String, Object>) && exceptionsTotal == null && outcomesTotal == null) {
            return;
        }
        Map<String, Object> summary = new Map<String, Object>();
        if (reasonsValue instanceof Map<String, Object>) {
            summary.put('reasons', reasonsValue);
        }
        if (exceptionsTotal != null) {
            summary.put('exceptionsTotal', exceptionsTotal.intValue());
        }
        if (outcomesTotal != null) {
            summary.put('outcomesTotal', outcomesTotal.intValue());
        }
        String text = JSON.serialize(summary);
        if (text.length() > REASONS_MAX_CHARS) {
            summary.remove('reasons');
            text = JSON.serialize(summary);
        }
        run.Reasons_Json__c = text;
    }

    /**
     * @param report the parsed Mule report
     * @return true when the report carries the full `outcomes` list (a Mule build that has it)
     */
    public static Boolean hasOutcomes(Map<String, Object> report) {
        return report != null && report.get('outcomes') instanceof List<Object>;
    }

    /**
     * Reads the per record results of a report: the `outcomes` list, or, when Mule does not send it, the `exceptions`
     * list (held and failed records only). Entries without a milestone id (a Salesforce id of pse__Milestone__c) or
     * without an outcome are ignored.
     * @param report the parsed Mule report
     * @return the outcomes, at most MAX_OUTCOMES
     */
    public static List<Outcome> parseOutcomes(Map<String, Object> report) {
        List<Outcome> result = new List<Outcome>();
        Object source = hasOutcomes(report) ? report.get('outcomes') : report?.get('exceptions');
        if (!(source instanceof List<Object>)) {
            return result;
        }
        for (Object entry : (List<Object>) source) {
            if (result.size() >= MAX_OUTCOMES) {
                break;
            }
            if (!(entry instanceof Map<String, Object>)) {
                continue;
            }
            Map<String, Object> row = (Map<String, Object>) entry;
            Id milestoneId = parseMilestoneId(asString(row.get('recordId')));
            String outcomeValue = asString(row.get('outcome'));
            if (milestoneId == null || outcomeValue == null) {
                continue;
            }
            Outcome outcome = new Outcome();
            outcome.milestoneId = milestoneId;
            outcome.key = asString(row.get('key'));
            outcome.outcome = outcomeValue;
            outcome.reason = asString(row.get('reason'));
            result.add(outcome);
        }
        return result;
    }

    // ---------------------------------------------------------------- applying outcomes

    /**
     * Retry class of one result. SENT, CLOSED, UNCHANGED and the dry-run outcomes need nothing; a held record needs a
     * data fix; a failed record is retryable unless its reason says it needs a data fix or a decision.
     * @param outcome one of OUTCOME_VALUES
     * @param reason reason code or Emburse message, may be null
     * @return RETRYABLE, DATA_FIX, BLOCKED or NONE
     */
    public static String classify(String outcome, String reason) {
        if (outcome == OUTCOME_HELD || outcome == OUTCOME_FAILED || outcome == OUTCOME_SKIPPED) {
            if (reason != null && DATA_FIX_REASONS.contains(reason)) {
                return RETRY_DATA_FIX;
            }
            if (reason != null && BLOCKED_REASONS.contains(reason)) {
                return RETRY_BLOCKED;
            }
            if (outcome == OUTCOME_HELD) {
                return RETRY_DATA_FIX;
            }
            if (outcome == OUTCOME_FAILED) {
                return RETRY_RETRYABLE;
            }
        }
        return RETRY_NONE;
    }

    /**
     * Applies the per record results of a finished run: updates the Items of the run (BY_ID runs created them as
     * pending), inserts Items for the records of an ALL run (except UNCHANGED ones), keeps Is_Latest__c on the newest
     * Item per milestone and updates the sync fields of the milestones, writing only milestones whose values change.
     * Safe to call again for the same run: existing Items are updated, never duplicated.
     * @param run the finished Run (Retry_Attempt__c and Dry_Run__c are read)
     * @param outcomes results from parseOutcomes
     * @param complete false when the list only holds held and failed records: pending Items that are not listed are
     *        then marked as inferred from the counts (SENT, or WOULD_SEND in a dry run)
     */
    public static void applyOutcomes(Emburse_Project_Sync_Run__c run, List<Outcome> outcomes, Boolean complete) {
        Map<Id, Outcome> outcomeByMilestone = new Map<Id, Outcome>();
        for (Outcome outcome : outcomes ?? new List<Outcome>()) {
            outcomeByMilestone.put(outcome.milestoneId, outcome);
        }
        Map<Id, Emburse_Project_Sync_Item__c> itemsByMilestone = loadItemsByMilestone(run.Id);
        if (complete != true) {
            for (Id milestoneId : itemsByMilestone.keySet()) {
                if (!outcomeByMilestone.containsKey(milestoneId) && itemsByMilestone.get(milestoneId).Outcome__c == null) {
                    Outcome inferred = new Outcome();
                    inferred.milestoneId = milestoneId;
                    inferred.outcome = run.Dry_Run__c == true ? OUTCOME_WOULD_SEND : OUTCOME_SENT;
                    inferred.reason = 'INFERRED_FROM_COUNTS';
                    outcomeByMilestone.put(milestoneId, inferred);
                }
            }
        }
        if (outcomeByMilestone.isEmpty()) {
            return;
        }
        Map<Id, pse__Milestone__c> milestones = loadMilestones(outcomeByMilestone.keySet());
        Datetime now = System.now();
        Integer retryCount = (run.Retry_Attempt__c ?? 0).intValue();
        List<Emburse_Project_Sync_Item__c> itemsToUpdate = new List<Emburse_Project_Sync_Item__c>();
        List<Emburse_Project_Sync_Item__c> itemsToInsert = new List<Emburse_Project_Sync_Item__c>();
        List<pse__Milestone__c> milestonesToUpdate = new List<pse__Milestone__c>();
        Set<Id> latestMilestoneIds = new Set<Id>();

        for (Outcome outcome : outcomeByMilestone.values()) {
            pse__Milestone__c milestone = milestones.get(outcome.milestoneId);
            if (milestone == null) {
                continue;
            }
            String outcomeValue = OUTCOME_VALUES.contains(outcome.outcome) ? outcome.outcome : OUTCOME_FAILED;
            String reason = OUTCOME_VALUES.contains(outcome.outcome)
                ? outcome.reason
                : 'UNKNOWN_OUTCOME ' + (outcome.outcome ?? '').abbreviate(40);

            Emburse_Project_Sync_Item__c item = itemsByMilestone.get(outcome.milestoneId);
            Boolean isNew = item == null;
            // An UNCHANGED result of an ALL run gets no Item (it would only repeat yesterday); the milestone is still checked below.
            if (!(isNew && outcomeValue == OUTCOME_UNCHANGED)) {
                if (isNew) {
                    item = new Emburse_Project_Sync_Item__c(
                        Run__c = run.Id, Milestone__c = milestone.Id, Milestone_Id__c = String.valueOf(milestone.Id),
                        Project__c = milestone.pse__Project__c
                    );
                }
                Boolean itemChanged = applyToItem(item, outcome, outcomeValue, reason, milestone, retryCount);
                if (isNew) {
                    itemsToInsert.add(item);
                } else if (itemChanged) {
                    itemsToUpdate.add(item);
                }
                latestMilestoneIds.add(milestone.Id);
            }
            if (applyToMilestone(milestone, outcomeValue, reason, run.Id, now)) {
                milestonesToUpdate.add(milestone);
            }
        }

        Integer itemFailures = clearPreviousLatest(latestMilestoneIds, run.Id);
        itemFailures += countFailures(Database.update(itemsToUpdate, false));
        itemFailures += countFailures(Database.insert(itemsToInsert, false));
        Integer milestoneFailures = countFailures(Database.update(milestonesToUpdate, false));
        appendWriteFailures(run, itemFailures, milestoneFailures);
    }

    private static Boolean applyToItem(
        Emburse_Project_Sync_Item__c item, Outcome outcome, String outcomeValue, String reason,
        pse__Milestone__c milestone, Integer retryCount
    ) {
        String key = truncate(outcome.key ?? String.valueOf(milestone.Id), 80);
        String reasonText = truncate(reason, TEXT_FIELD_MAX_CHARS);
        String retryClass = classify(outcomeValue, reason);
        Boolean changed = item.Outcome__c != outcomeValue || item.Reason__c != reasonText
            || item.Retry_Class__c != retryClass || item.Is_Latest__c != true || item.Allocation_Key__c != key;
        if (changed) {
            item.Outcome__c = outcomeValue;
            item.Reason__c = reasonText;
            item.Retry_Class__c = retryClass;
            item.Retry_Count__c = retryCount;
            item.Is_Latest__c = true;
            item.Allocation_Key__c = key;
        }
        return changed;
    }

    /**
     * Sets the sync fields of one milestone from one result, in memory.
     * SENT and CLOSED (and UNCHANGED on a milestone that was not marked yet) mean a real write: Synced or Closed in
     * Emburse. WOULD_* never means synced: the status only falls back from Queued, Held, Failed or Skipped to Not
     * Synced and the message says it is ready to send or close. HELD, FAILED and SKIPPED set their status
     * and keep the reason as the message.
     * @param milestone the milestone read with the sync fields
     * @param outcome one of OUTCOME_VALUES
     * @param reason reason code or message, may be null
     * @param runRecordId Id of the run that produced the result
     * @param now time stamp of a real write
     * @return true when a field changed (the milestone then needs a save)
     */
    @TestVisible
    private static Boolean applyToMilestone(pse__Milestone__c milestone, String outcome, String reason, Id runRecordId, Datetime now) {
        String status = milestone.Emburse_Allocation_Sync_Status__c;
        String message = milestone.Emburse_Allocation_Sync_Message__c;
        Datetime lastSynced = milestone.Emburse_Allocation_Last_Synced__c;
        String newStatus = status;
        String newMessage = message;
        Datetime newLastSynced = lastSynced;
        Boolean alreadySynced = status == SYNC_SYNCED || status == SYNC_CLOSED;

        if (outcome == OUTCOME_SENT) {
            newStatus = SYNC_SYNCED;
            newMessage = reason != null && NOTICE_REASONS.contains(reason) ? reason : null;
            newLastSynced = now;
        } else if (outcome == OUTCOME_CLOSED) {
            newStatus = SYNC_CLOSED;
            newMessage = null;
            newLastSynced = now;
        } else if (outcome == OUTCOME_UNCHANGED) {
            if (!alreadySynced) {
                newStatus = SYNC_SYNCED;
                newMessage = null;
                newLastSynced = now;
            }
        } else if (outcome == OUTCOME_WOULD_SEND || outcome == OUTCOME_WOULD_CLOSE) {
            String verb = outcome == OUTCOME_WOULD_SEND ? 'send' : 'close';
            newMessage = 'Ready to ' + verb;
            if (!alreadySynced) {
                newStatus = SYNC_NOT_SYNCED;
            }
        } else if (outcome == OUTCOME_HELD) {
            newStatus = SYNC_HELD;
            newMessage = truncate(reason ?? outcome, TEXT_FIELD_MAX_CHARS);
        } else if (outcome == OUTCOME_FAILED) {
            newStatus = SYNC_FAILED;
            newMessage = truncate(reason ?? outcome, TEXT_FIELD_MAX_CHARS);
        } else if (outcome == OUTCOME_SKIPPED) {
            newStatus = SYNC_SKIPPED;
            newMessage = truncate(reason ?? outcome, TEXT_FIELD_MAX_CHARS);
        }

        Boolean changed = newStatus != status || newMessage != message || newLastSynced != lastSynced;
        if (changed) {
            milestone.Emburse_Allocation_Sync_Status__c = newStatus;
            milestone.Emburse_Allocation_Sync_Message__c = newMessage;
            milestone.Emburse_Allocation_Last_Synced__c = newLastSynced;
            milestone.Emburse_Allocation_Last_Run__c = runRecordId;
        }
        return changed;
    }

    private static Map<Id, Emburse_Project_Sync_Item__c> loadItemsByMilestone(Id runRecordId) {
        Map<Id, Emburse_Project_Sync_Item__c> result = new Map<Id, Emburse_Project_Sync_Item__c>();
        for (Emburse_Project_Sync_Item__c item : [
            SELECT Id, Milestone_Id__c, Milestone__c, Project__c, Allocation_Key__c, Outcome__c, Reason__c, Retry_Class__c, Retry_Count__c, Is_Latest__c
            FROM Emburse_Project_Sync_Item__c
            WHERE Run__c = :runRecordId
            LIMIT 10000
        ]) {
            Id milestoneId = parseMilestoneId(item.Milestone_Id__c);
            if (milestoneId != null) {
                result.put(milestoneId, item);
            }
        }
        return result;
    }

    /**
     * Clears Is_Latest__c on the older Items of the given milestones (all runs except the given one).
     * @return number of Items that could not be saved
     */
    private static Integer clearPreviousLatest(Set<Id> milestoneIds, Id runRecordId) {
        if (milestoneIds.isEmpty()) {
            return 0;
        }
        List<Emburse_Project_Sync_Item__c> previous = [
            SELECT Id FROM Emburse_Project_Sync_Item__c
            WHERE Milestone__c IN :milestoneIds AND Is_Latest__c = true AND Run__c != :runRecordId
        ];
        for (Emburse_Project_Sync_Item__c item : previous) {
            item.Is_Latest__c = false;
        }
        return countFailures(Database.update(previous, false));
    }

    private static void appendWriteFailures(Emburse_Project_Sync_Run__c run, Integer itemFailures, Integer milestoneFailures) {
        if (itemFailures == 0 && milestoneFailures == 0) {
            return;
        }
        String note = 'Not saved: ' + itemFailures + ' result row(s), ' + milestoneFailures + ' milestone status update(s).';
        run.Error_Text__c = truncate(String.isBlank(run.Error_Text__c) ? note : run.Error_Text__c + ' ' + note, ERROR_TEXT_MAX_CHARS);
    }

    private static Integer countFailures(List<Database.SaveResult> results) {
        Integer failures = 0;
        for (Database.SaveResult result : results) {
            if (!result.isSuccess()) {
                failures++;
            }
        }
        return failures;
    }

    /**
     * Gives the pending Items of a run that ended without per record results (FAILED, CONFLICT or UNKNOWN) a final
     * outcome, so they can be retried, and puts milestones that this run marked Queued back: Not Synced for a conflict,
     * Failed otherwise.
     * @param run the final Run
     */
    public static void releaseQueued(Emburse_Project_Sync_Run__c run) {
        List<Emburse_Project_Sync_Item__c> pending = [
            SELECT Id, Milestone_Id__c, Milestone__c
            FROM Emburse_Project_Sync_Item__c
            WHERE Run__c = :run.Id AND Outcome__c = null
            LIMIT 10000
        ];
        if (pending.isEmpty()) {
            return;
        }
        String reason = run.Status__c == STATUS_CONFLICT ? 'RUN_CONFLICT'
            : (run.Status__c == STATUS_UNKNOWN ? 'RUN_UNKNOWN' : 'RUN_FAILED');
        Set<Id> milestoneIds = new Set<Id>();
        Decimal retryCount = run.Retry_Attempt__c ?? 0;
        for (Emburse_Project_Sync_Item__c item : pending) {
            item.Outcome__c = OUTCOME_FAILED;
            item.Reason__c = reason;
            item.Retry_Class__c = RETRY_RETRYABLE;
            item.Retry_Count__c = retryCount;
            item.Is_Latest__c = true;
            Id milestoneId = parseMilestoneId(item.Milestone_Id__c);
            if (milestoneId != null) {
                milestoneIds.add(milestoneId);
            }
        }
        Integer itemFailures = clearPreviousLatest(milestoneIds, run.Id);
        itemFailures += countFailures(Database.update(pending, false));

        List<pse__Milestone__c> toRevert = new List<pse__Milestone__c>();
        for (pse__Milestone__c milestone : loadMilestones(milestoneIds).values()) {
            if (milestone.Emburse_Allocation_Sync_Status__c == SYNC_QUEUED) {
                Boolean conflict = run.Status__c == STATUS_CONFLICT;
                milestone.Emburse_Allocation_Sync_Status__c = conflict ? SYNC_NOT_SYNCED : SYNC_FAILED;
                milestone.Emburse_Allocation_Sync_Message__c = conflict
                    ? 'Another sync was in progress'
                    : 'The sync run did not finish (' + run.Status__c + ')';
                toRevert.add(milestone);
            }
        }
        Integer milestoneFailures = countFailures(Database.update(toRevert, false));
        appendWriteFailures(run, itemFailures, milestoneFailures);
    }

    // ---------------------------------------------------------------- finishing, retry

    /**
     * Closes a run: saves it, releases milestones of a run that produced no results, sends the failure email and
     * starts an automatic retry when one is due. Never throws because of the email or the retry.
     * @param run the Run in its final status
     */
    public static void finalizeRun(Emburse_Project_Sync_Run__c run) {
        if (run.Finished_At__c == null) {
            run.Finished_At__c = System.now();
        }
        if (run.Status__c == STATUS_FAILED || run.Status__c == STATUS_CONFLICT || run.Status__c == STATUS_UNKNOWN) {
            releaseQueued(run);
        }
        saveRun(run);
        notifyIfNeeded(run);
        scheduleAutoRetryIfNeeded(run);
    }

    /**
     * Ids of the milestones whose newest Item in the given run needs a retry (RETRYABLE and still the latest).
     * @param runRecordId the Run
     * @param maxCount largest number of ids
     * @return 18 character ids, oldest Item first
     */
    public static List<Id> retryableMilestoneIdsOfRun(Id runRecordId, Integer maxCount) {
        Integer limitSize = clampMaxMilestones(maxCount);
        List<Id> ids = new List<Id>();
        for (Emburse_Project_Sync_Item__c item : [
            SELECT Milestone_Id__c
            FROM Emburse_Project_Sync_Item__c
            WHERE Run__c = :runRecordId AND Retry_Class__c = :RETRY_RETRYABLE AND Is_Latest__c = true
            ORDER BY CreatedDate ASC, Id ASC
            LIMIT :limitSize
        ]) {
            Id milestoneId = parseMilestoneId(item.Milestone_Id__c);
            if (milestoneId != null) {
                ids.add(milestoneId);
            }
        }
        return ids;
    }

    /**
     * Items that need a retry for the given milestones: RETRYABLE and the newest Item of the milestone.
     * @param milestoneIds milestones the user selected
     * @param maxCount largest number of items
     * @return the Items with Run__c and Milestone_Id__c
     */
    public static List<Emburse_Project_Sync_Item__c> retryableItemsOfMilestones(Set<Id> milestoneIds, Integer maxCount) {
        Integer limitSize = clampMaxMilestones(maxCount);
        return [
            SELECT Id, Run__c, Milestone_Id__c
            FROM Emburse_Project_Sync_Item__c
            WHERE Milestone__c IN :milestoneIds AND Retry_Class__c = :RETRY_RETRYABLE AND Is_Latest__c = true
            ORDER BY CreatedDate ASC, Id ASC
            LIMIT :limitSize
        ];
    }

    /**
     * Starts one automatic retry run for the RETRYABLE results of a scheduled (or automatic retry) run, ten minutes
     * later, while the retry count is below Auto_Retry_Max__c. Data fixes and blocked results are never retried. A real
     * run only: a dry run has nothing to retry. A run that is already active, or the queueable chain depth, ends the
     * attempt quietly: the next scheduled run picks the milestones up again.
     * @param run the final Run
     */
    @TestVisible
    private static void scheduleAutoRetryIfNeeded(Emburse_Project_Sync_Run__c run) {
        if ((run.Trigger__c != TRIGGER_SCHEDULED && run.Trigger__c != TRIGGER_AUTO_RETRY) || run.Dry_Run__c == true) {
            return;
        }
        Settings settings = getSettings();
        Integer attempt = (run.Retry_Attempt__c ?? 0).intValue();
        if (attempt >= (settings.autoRetryMax ?? 0)) {
            return;
        }
        if (System.isQueueable() && (Test.isRunningTest() || System.AsyncInfo.hasMaxStackDepth())) {
            return;
        }
        List<Id> retryIds = retryableMilestoneIdsOfRun(run.Id, settings.maxMilestonesPerRun);
        if (retryIds.isEmpty() || findActiveRunId() != null) {
            return;
        }
        try {
            startByMilestones(retryIds, false, TRIGGER_AUTO_RETRY, run.Id, attempt + 1, AUTO_RETRY_DELAY_MINUTES);
        } catch (EmburseProjectSyncException e) {
            // A milestone was deleted or a run became active in between: the next scheduled run repairs it.
            return;
        }
    }

    // ---------------------------------------------------------------- notification

    /**
     * Builds the failure email: run name, trigger, status and counts only. No exception text, no payload.
     * @param run the final Run (Name must be loaded)
     * @param recipient email address
     * @return the message, not sent
     */
    public static Messaging.SingleEmailMessage buildNotification(Emburse_Project_Sync_Run__c run, String recipient) {
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ recipient });
        mail.setSubject('Emburse project sync ' + run.Name + ': ' + run.Status__c);
        mail.setPlainTextBody(String.join(new List<String>{
            'Certinia to Emburse project sync',
            'Run: ' + run.Name,
            'Trigger: ' + run.Trigger__c,
            'Status: ' + run.Status__c,
            'Received: ' + nz(run.Received__c),
            'Sent: ' + nz(run.Sent_Count__c),
            'Closed: ' + nz(run.Closed_Count__c),
            'Unchanged: ' + nz(run.Unchanged_Count__c),
            'Held: ' + nz(run.Held_Count__c),
            'Skipped: ' + nz(run.Skipped_Count__c),
            'Failed: ' + nz(run.Failed_Count__c),
            '',
            'Open the Project Sync Run record in Salesforce for the details.'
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
    public static Boolean notifyIfNeeded(Emburse_Project_Sync_Run__c run) {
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
