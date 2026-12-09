/**
 * Server side of the Emburse Import Console tab "Project Sync" and of the milestone quick action "Sync to Emburse"
 * (CRTN-265/246, TDD-INT-002).
 *
 * Every method checks a custom permission first (FeatureManagement.checkPermission): Emburse_Project_Sync_Run or
 * Emburse_Project_Sync_Admin. All reads use WITH USER_MODE (object and field access of the user); the Run and Item
 * objects are written only by EmburseProjectSyncService (see the sharing note there). Errors reach the browser as
 * AuraHandledException with a sanitized message: no payloads, ids of other records or stack traces.
 *
 * The daily job has no operator method: it is scheduled in the backend (EmburseProjectSyncScheduler.schedule) and the
 * console only shows its state.
 */
public with sharing class EmburseProjectSyncController {

    private static final String NO_PERMISSION_MESSAGE =
        'You do not have permission to use the Emburse project sync. Ask your administrator for the permission set Emburse Project Sync Operator.';
    private static final String GENERIC_ERROR_MESSAGE = 'The request could not be completed. Contact your administrator.';
    private static final String RUN_NOT_FOUND_MESSAGE = 'Run not found or not accessible.';
    private static final Integer DEFAULT_HISTORY_SIZE = 20;
    private static final Integer MAX_HISTORY_SIZE = 50;
    private static final Integer DEFAULT_PAGE_SIZE = 25;
    private static final Integer MAX_PAGE_SIZE = 100;
    /** SOQL OFFSET cannot exceed 2000. */
    private static final Integer MAX_OFFSET = 2000;
    private static final Integer MAX_ITEM_ROWS = 1000;
    private static final String FILTER_ALL = 'ALL';
    private static final String FILTER_NOT_SYNCED = 'NOT_SYNCED';
    private static final String FILTER_SYNCED = 'SYNCED';
    private static final String FILTER_FAILED = 'FAILED';
    private static final String FILTER_HELD = 'HELD';
    private static final String FILTER_EXCEPTIONS = 'EXCEPTIONS';
    private static final String FILTER_RETRYABLE = 'RETRYABLE';

    /** One Run for the console. */
    public class RunDto {
        @AuraEnabled public Id recordId;
        @AuraEnabled public String name;
        @AuraEnabled public String runId;
        @AuraEnabled public String triggerType;
        @AuraEnabled public String status;
        @AuraEnabled public Boolean dryRun;
        @AuraEnabled public String mode;
        @AuraEnabled public Boolean writeActive;
        @AuraEnabled public String requestedByName;
        @AuraEnabled public Datetime startedAt;
        @AuraEnabled public Datetime finishedAt;
        @AuraEnabled public Integer durationSeconds;
        @AuraEnabled public Integer received;
        @AuraEnabled public Integer sentCount;
        @AuraEnabled public Integer closedCount;
        @AuraEnabled public Integer wouldSendCount;
        @AuraEnabled public Integer wouldCloseCount;
        @AuraEnabled public Integer unchangedCount;
        @AuraEnabled public Integer heldCount;
        @AuraEnabled public Integer skippedCount;
        @AuraEnabled public Integer failedCount;
        @AuraEnabled public String errorText;
        @AuraEnabled public Integer pollAttempts;
        @AuraEnabled public Id retryOfRunId;
        @AuraEnabled public String retryOfName;
        @AuraEnabled public Integer retryAttempt;
        @AuraEnabled public Integer retryableCount;
        @AuraEnabled public Boolean isTerminal;
    }

    /** One result row (milestone) of a Run. */
    public class ItemDto {
        @AuraEnabled public Id itemId;
        @AuraEnabled public Id runRecordId;
        @AuraEnabled public Id milestoneId;
        @AuraEnabled public String milestoneName;
        @AuraEnabled public String projectName;
        @AuraEnabled public String allocationKey;
        @AuraEnabled public String outcome;
        @AuraEnabled public String reason;
        @AuraEnabled public String retryClass;
        @AuraEnabled public Integer retryCount;
        @AuraEnabled public Boolean isLatest;
    }

    /** One milestone row of the "Select and sync" list. */
    public class MilestoneRowDto {
        @AuraEnabled public Id milestoneId;
        @AuraEnabled public String name;
        @AuraEnabled public Id projectId;
        @AuraEnabled public String projectName;
        @AuraEnabled public String milestoneStatus;
        @AuraEnabled public Boolean closedForExpense;
        @AuraEnabled public String allocationKey;
        @AuraEnabled public String clientNumber;
        @AuraEnabled public String syncStatus;
        @AuraEnabled public Datetime lastSyncedAt;
        @AuraEnabled public String syncMessage;
        @AuraEnabled public Id lastRunRecordId;
        @AuraEnabled public Boolean canSync;
        @AuraEnabled public String blockReason;
    }

    /** One page of milestones. */
    public class MilestonePageDto {
        @AuraEnabled public List<MilestoneRowDto> rows = new List<MilestoneRowDto>();
        @AuraEnabled public Integer total;
        @AuraEnabled public Integer pageNumber;
        @AuraEnabled public Integer pageSize;
    }

    /** Settings and state of the daily job for the console. */
    public class SettingsDto {
        @AuraEnabled public Boolean enabled;
        @AuraEnabled public Boolean defaultDryRun;
        @AuraEnabled public Integer maxMilestones;
        @AuraEnabled public Boolean isAdmin;
        @AuraEnabled public Boolean isSandbox;
        @AuraEnabled public Boolean jobScheduled;
        @AuraEnabled public Datetime nextFireTime;
        @AuraEnabled public String scheduleText;
        @AuraEnabled public Id activeRunRecordId;
        @AuraEnabled public String notifyEmail;
    }

    // ---------------------------------------------------------------- reads

    /**
     * Returns the settings, the environment data and the state of the daily job. The notification address is only
     * returned to administrators.
     * @return settings for the console
     * @throws AuraHandledException without permission
     */
    @AuraEnabled
    public static SettingsDto getSettings() {
        requireOperator();
        return buildSettingsDto();
    }

    /**
     * One page of milestones with their sync status, for the selection list. Not cacheable by the browser logic of the
     * console: after a sync the console refreshes the wire with refreshApex.
     * @param searchTerm text matched in the milestone name, the project name and the allocation key; may be blank
     * @param statusFilter value of pse__Status__c to keep, or blank for all
     * @param syncFilter ALL, NOT_SYNCED, SYNCED, FAILED or HELD; blank means ALL
     * @param pageSize rows per page, 1 to 100 (default 25)
     * @param pageNumber page number starting at 1; limited by the SOQL OFFSET maximum of 2000 rows
     * @return the page, the total number of matches, and for each row whether it can be synced and why not
     * @throws AuraHandledException without permission or on an unexpected error
     */
    @AuraEnabled(cacheable=true)
    public static MilestonePageDto getMilestones(
        String searchTerm, String statusFilter, String syncFilter, Integer pageSize, Integer pageNumber
    ) {
        requireOperator();
        try {
            Integer size = Math.min(Math.max(pageSize ?? DEFAULT_PAGE_SIZE, 1), MAX_PAGE_SIZE);
            Integer maxPage = (MAX_OFFSET / size) + 1;
            Integer page = Math.min(Math.max(pageNumber ?? 1, 1), maxPage);

            Map<String, Object> binds = new Map<String, Object>();
            List<String> conditions = new List<String>();
            if (String.isNotBlank(searchTerm)) {
                binds.put('searchTerm', '%' + searchTerm.trim() + '%');
                conditions.add('(Name LIKE :searchTerm OR pse__Project__r.Name LIKE :searchTerm OR External_Allocation_ID__c LIKE :searchTerm)');
            }
            if (String.isNotBlank(statusFilter)) {
                binds.put('milestoneStatus', statusFilter.trim());
                conditions.add('pse__Status__c = :milestoneStatus');
            }
            String syncCondition = syncCondition(syncFilter);
            if (syncCondition != null) {
                conditions.add(syncCondition);
            }
            String whereClause = conditions.isEmpty() ? '' : ' WHERE ' + String.join(conditions, ' AND ');

            MilestonePageDto result = new MilestonePageDto();
            result.pageNumber = page;
            result.pageSize = size;
            result.total = Database.countQueryWithBinds(
                'SELECT COUNT() FROM pse__Milestone__c' + whereClause, binds, AccessLevel.USER_MODE
            );
            Map<String, Object> pageBinds = binds.clone();
            pageBinds.put('pageLimit', size);
            pageBinds.put('pageOffset', (page - 1) * size);
            List<pse__Milestone__c> milestones = Database.queryWithBinds(
                'SELECT Id, Name, pse__Project__c, pse__Project__r.Name, pse__Project__r.External_Client_Number__c, '
                + 'pse__Status__c, pse__Closed_for_Expense_Entry__c, External_Allocation_ID__c, '
                + 'Emburse_Allocation_Sync_Status__c, Emburse_Allocation_Last_Synced__c, '
                + 'Emburse_Allocation_Sync_Message__c, Emburse_Allocation_Last_Run__c '
                + 'FROM pse__Milestone__c' + whereClause
                + ' ORDER BY pse__Project__r.Name ASC, Name ASC, Id ASC LIMIT :pageLimit OFFSET :pageOffset',
                pageBinds, AccessLevel.USER_MODE
            );
            for (pse__Milestone__c milestone : milestones) {
                result.rows.add(toRow(milestone));
            }
            return result;
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    /**
     * Reads one Run for the status panel (not cacheable: the console polls it).
     * @param recordId Id of the Run; blank returns the newest Run
     * @return the Run, or null when there is no Run
     * @throws AuraHandledException without permission, for an invalid or inaccessible Id
     */
    @AuraEnabled
    public static RunDto getRun(String recordId) {
        requireOperator();
        List<Emburse_Project_Sync_Run__c> runs;
        if (String.isBlank(recordId)) {
            runs = [
                SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Mode__c, Write_Active__c, Started_At__c,
                       Finished_At__c, Received__c, Sent_Count__c, Closed_Count__c, Would_Send_Count__c,
                       Would_Close_Count__c, Unchanged_Count__c, Held_Count__c, Skipped_Count__c, Failed_Count__c,
                       Error_Text__c, Poll_Attempts__c, Retry_Of__c, Retry_Of__r.Name, Retry_Attempt__c, Requested_By__r.Name
                FROM Emburse_Project_Sync_Run__c
                WITH USER_MODE
                ORDER BY CreatedDate DESC
                LIMIT 1
            ];
        } else {
            runs = queryRunById(parseRunId(recordId));
            if (runs.isEmpty()) {
                throw auraError(RUN_NOT_FOUND_MESSAGE);
            }
        }
        if (runs.isEmpty()) {
            return null;
        }
        return toDto(runs[0], countRetryable(new Set<Id>{ runs[0].Id }));
    }

    /**
     * Reads the latest Runs for the history tab.
     * @param limitSize number of rows; default 20, between 1 and 50
     * @return Runs, newest first, with the number of results that can be retried
     * @throws AuraHandledException without permission
     */
    @AuraEnabled
    public static List<RunDto> getHistory(Integer limitSize) {
        requireOperator();
        Integer rowLimit = Math.min(Math.max(limitSize ?? DEFAULT_HISTORY_SIZE, 1), MAX_HISTORY_SIZE);
        List<Emburse_Project_Sync_Run__c> runs = [
            SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Mode__c, Write_Active__c, Started_At__c,
                   Finished_At__c, Received__c, Sent_Count__c, Closed_Count__c, Would_Send_Count__c,
                   Would_Close_Count__c, Unchanged_Count__c, Held_Count__c, Skipped_Count__c, Failed_Count__c,
                   Error_Text__c, Poll_Attempts__c, Retry_Of__c, Retry_Of__r.Name, Retry_Attempt__c, Requested_By__r.Name
            FROM Emburse_Project_Sync_Run__c
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT :rowLimit
        ];
        Set<Id> runIds = new Map<Id, Emburse_Project_Sync_Run__c>(runs).keySet();
        Map<Id, Integer> retryable = countRetryable(runIds);
        List<RunDto> result = new List<RunDto>();
        for (Emburse_Project_Sync_Run__c run : runs) {
            result.add(toDto(run, retryable));
        }
        return result;
    }

    /**
     * Reads the result rows (milestones) of one Run.
     * @param runRecordId Id of the Run
     * @param outcomeFilter blank or ALL for every row; EXCEPTIONS (held and failed); RETRYABLE; or one outcome value
     * @return up to 1000 rows, exceptions first
     * @throws AuraHandledException without permission or for an invalid Id
     */
    @AuraEnabled
    public static List<ItemDto> getRunItems(String runRecordId, String outcomeFilter) {
        requireOperator();
        Id runId = parseRunId(runRecordId);
        try {
            Map<String, Object> binds = new Map<String, Object>{ 'runId' => runId };
            String condition = '';
            if (String.isNotBlank(outcomeFilter) && outcomeFilter != FILTER_ALL) {
                if (outcomeFilter == FILTER_EXCEPTIONS) {
                    condition = ' AND Outcome__c IN (\'HELD\', \'FAILED\')';
                } else if (outcomeFilter == FILTER_RETRYABLE) {
                    condition = ' AND Retry_Class__c = \'RETRYABLE\' AND Is_Latest__c = true';
                } else if (EmburseProjectSyncService.OUTCOME_VALUES.contains(outcomeFilter)) {
                    binds.put('outcomeValue', outcomeFilter);
                    condition = ' AND Outcome__c = :outcomeValue';
                } else {
                    throw auraError('Unknown result filter.');
                }
            }
            binds.put('rowLimit', MAX_ITEM_ROWS);
            List<Emburse_Project_Sync_Item__c> items = Database.queryWithBinds(
                'SELECT Id, Run__c, Milestone__c, Milestone__r.Name, Milestone_Id__c, Project__r.Name, Allocation_Key__c, '
                + 'Outcome__c, Reason__c, Retry_Class__c, Retry_Count__c, Is_Latest__c '
                + 'FROM Emburse_Project_Sync_Item__c WHERE Run__c = :runId' + condition
                + ' ORDER BY Outcome__c ASC, CreatedDate ASC, Id ASC LIMIT :rowLimit',
                binds, AccessLevel.USER_MODE
            );
            List<ItemDto> result = new List<ItemDto>();
            for (Emburse_Project_Sync_Item__c item : items) {
                result.add(toItemDto(item));
            }
            return result;
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    // ---------------------------------------------------------------- operator actions

    /**
     * Starts a sync of the chosen milestones.
     * @param milestoneIds Salesforce ids of pse__Milestone__c records, 1 to the setting maximum (at most 200)
     * @param dryRun true for a dry run; null uses the Default_Dry_Run__c setting. While that setting is true, only an
     *        administrator may start a real sync (nothing is written to Emburse before the first write is approved)
     * @return the queued Run
     * @throws AuraHandledException without permission, for invalid or invisible milestones, while a run is active, or
     *         on an unexpected error
     */
    @AuraEnabled
    public static RunDto startSyncForMilestones(List<String> milestoneIds, Boolean dryRun) {
        requireOperator();
        try {
            EmburseProjectSyncService.Settings settings = EmburseProjectSyncService.getSettings();
            Boolean dry = resolveDryRun(dryRun, settings, isAdmin());
            List<Id> ids = EmburseProjectSyncService.parseMilestoneIds(milestoneIds, settings.maxMilestonesPerRun);
            requireVisible(ids);
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.startByMilestones(
                ids, dry, EmburseProjectSyncService.TRIGGER_MANUAL, null, null, null
            );
            return toDto(run, 0);
        } catch (EmburseProjectSyncException e) {
            throw auraError(e.getMessage());
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    /**
     * Starts a sync of one milestone (record page quick action). Uses the Default_Dry_Run__c setting.
     * @param milestoneId Salesforce id of the pse__Milestone__c the action was started on
     * @return the queued Run
     * @throws AuraHandledException without permission, for an invalid or invisible milestone, while a run is active
     */
    @AuraEnabled
    public static RunDto startSyncForMilestone(String milestoneId) {
        return startSyncForMilestones(new List<String>{ milestoneId }, null);
    }

    /**
     * Retries the results of one Run that can be retried (RETRYABLE and still the newest result of their milestone)
     * as a new RETRY run, with the same dry-run setting as the original.
     * @param runRecordId Id of the Run to retry
     * @return the queued retry Run
     * @throws AuraHandledException without permission, when nothing can be retried, or while a run is active
     */
    @AuraEnabled
    public static RunDto retryRun(String runRecordId) {
        requireOperator();
        try {
            List<Emburse_Project_Sync_Run__c> originals = queryRunById(parseRunId(runRecordId));
            if (originals.isEmpty()) {
                throw auraError(RUN_NOT_FOUND_MESSAGE);
            }
            Emburse_Project_Sync_Run__c original = originals[0];
            List<Id> ids = EmburseProjectSyncService.retryableMilestoneIdsOfRun(
                original.Id, EmburseProjectSyncService.getSettings().maxMilestonesPerRun
            );
            if (ids.isEmpty()) {
                throw new EmburseProjectSyncException('Nothing in this run can be retried.');
            }
            requireVisible(ids);
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.startByMilestones(
                ids, original.Dry_Run__c == true, EmburseProjectSyncService.TRIGGER_RETRY,
                original.Id, ((original.Retry_Attempt__c ?? 0).intValue()) + 1, null
            );
            return toDto(run, 0);
        } catch (EmburseProjectSyncException e) {
            throw auraError(e.getMessage());
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    /**
     * Retries the chosen milestones whose newest result can be retried, as a new RETRY run (real run).
     * @param milestoneIds Salesforce ids of pse__Milestone__c records
     * @return the queued retry Run
     * @throws AuraHandledException without permission, when none of them can be retried, or while a run is active
     */
    @AuraEnabled
    public static RunDto retryMilestones(List<String> milestoneIds) {
        requireOperator();
        try {
            Integer maxCount = EmburseProjectSyncService.getSettings().maxMilestonesPerRun;
            List<Id> requested = EmburseProjectSyncService.parseMilestoneIds(milestoneIds, maxCount);
            requireVisible(requested);
            List<Emburse_Project_Sync_Item__c> items = EmburseProjectSyncService.retryableItemsOfMilestones(new Set<Id>(requested), maxCount);
            if (items.isEmpty()) {
                throw new EmburseProjectSyncException('None of the selected milestones has a result that can be retried.');
            }
            List<Id> ids = new List<Id>();
            for (Emburse_Project_Sync_Item__c item : items) {
                Id milestoneId = EmburseProjectSyncService.parseMilestoneId(item.Milestone_Id__c);
                if (milestoneId != null) {
                    ids.add(milestoneId);
                }
            }
            Emburse_Project_Sync_Run__c run = EmburseProjectSyncService.startByMilestones(
                ids, false, EmburseProjectSyncService.TRIGGER_RETRY, items[0].Run__c, 1, null
            );
            return toDto(run, 0);
        } catch (EmburseProjectSyncException e) {
            throw auraError(e.getMessage());
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw auraError(GENERIC_ERROR_MESSAGE + ' (' + e.getTypeName() + ')', e);
        }
    }

    // ---------------------------------------------------------------- helpers

    private static String syncCondition(String syncFilter) {
        if (syncFilter == FILTER_NOT_SYNCED) {
            return '(Emburse_Allocation_Sync_Status__c = \'Not Synced\' OR Emburse_Allocation_Sync_Status__c = null)';
        }
        if (syncFilter == FILTER_SYNCED) {
            return 'Emburse_Allocation_Sync_Status__c IN (\'Synced\', \'Closed in Emburse\')';
        }
        if (syncFilter == FILTER_FAILED) {
            return 'Emburse_Allocation_Sync_Status__c = \'Failed\'';
        }
        if (syncFilter == FILTER_HELD) {
            return 'Emburse_Allocation_Sync_Status__c = \'Held\'';
        }
        return null;
    }

    private static MilestoneRowDto toRow(pse__Milestone__c milestone) {
        MilestoneRowDto row = new MilestoneRowDto();
        row.milestoneId = milestone.Id;
        row.name = milestone.Name;
        row.projectId = milestone.pse__Project__c;
        row.projectName = milestone.pse__Project__r?.Name;
        row.milestoneStatus = milestone.pse__Status__c;
        row.closedForExpense = milestone.pse__Closed_for_Expense_Entry__c;
        row.allocationKey = milestone.External_Allocation_ID__c;
        row.clientNumber = milestone.pse__Project__r?.External_Client_Number__c;
        row.syncStatus = milestone.Emburse_Allocation_Sync_Status__c ?? EmburseProjectSyncService.SYNC_NOT_SYNCED;
        row.lastSyncedAt = milestone.Emburse_Allocation_Last_Synced__c;
        row.syncMessage = milestone.Emburse_Allocation_Sync_Message__c;
        row.lastRunRecordId = milestone.Emburse_Allocation_Last_Run__c;
        row.canSync = true;
        if (String.isBlank(row.allocationKey)) {
            row.canSync = false;
            row.blockReason = 'Allocation key is missing on the milestone.';
        } else if (String.isBlank(row.clientNumber)) {
            row.canSync = false;
            row.blockReason = 'Client number is missing on the project.';
        }
        return row;
    }

    private static List<Emburse_Project_Sync_Run__c> queryRunById(Id runId) {
        return [
            SELECT Id, Name, Run_Id__c, Trigger__c, Status__c, Dry_Run__c, Mode__c, Write_Active__c, Started_At__c,
                   Finished_At__c, Received__c, Sent_Count__c, Closed_Count__c, Would_Send_Count__c,
                   Would_Close_Count__c, Unchanged_Count__c, Held_Count__c, Skipped_Count__c, Failed_Count__c,
                   Error_Text__c, Poll_Attempts__c, Retry_Of__c, Retry_Of__r.Name, Retry_Attempt__c, Requested_By__r.Name
            FROM Emburse_Project_Sync_Run__c
            WHERE Id = :runId
            WITH USER_MODE
            LIMIT 1
        ];
    }

    private static Map<Id, Integer> countRetryable(Set<Id> runIds) {
        Map<Id, Integer> result = new Map<Id, Integer>();
        for (AggregateResult aggregate : [
            SELECT Run__c runId, COUNT(Id) total
            FROM Emburse_Project_Sync_Item__c
            WHERE Run__c IN :runIds AND Retry_Class__c = 'RETRYABLE' AND Is_Latest__c = true
            WITH USER_MODE
            GROUP BY Run__c
        ]) {
            result.put((Id) aggregate.get('runId'), (Integer) aggregate.get('total'));
        }
        return result;
    }

    /**
     * A dry run is the default. While the setting Default_Dry_Run__c is true, a real sync is refused for everyone but
     * an administrator.
     * @param requested value sent by the console, may be null
     * @param settings the settings record
     * @param admin true for a user with the admin permission
     * @return true for a dry run
     * @throws EmburseProjectSyncException when a real sync is requested but not allowed yet
     */
    private static Boolean resolveDryRun(Boolean requested, EmburseProjectSyncService.Settings settings, Boolean admin) {
        Boolean dry = requested ?? (settings.defaultDryRun == true);
        if (!dry && settings.defaultDryRun == true && !admin) {
            throw new EmburseProjectSyncException('Real syncs are not enabled yet. Run a dry run, or ask an administrator.');
        }
        return dry;
    }

    /**
     * Checks that the user can see every milestone (user mode count against the chosen ids).
     * @param ids validated milestone ids
     * @throws EmburseProjectSyncException when a milestone does not exist or is not visible
     */
    private static void requireVisible(List<Id> ids) {
        Integer visible = [SELECT COUNT() FROM pse__Milestone__c WHERE Id IN :ids WITH USER_MODE];
        if (visible != new Set<Id>(ids).size()) {
            throw new EmburseProjectSyncException('One or more milestones were not found or you cannot see them.');
        }
    }

    private static SettingsDto buildSettingsDto() {
        EmburseProjectSyncService.Settings settings = EmburseProjectSyncService.getSettings();
        Boolean admin = isAdmin();
        List<CronTrigger> jobs = EmburseProjectSyncScheduler.findJobsOrEmpty();
        SettingsDto dto = new SettingsDto();
        dto.enabled = settings.enabled;
        dto.defaultDryRun = settings.defaultDryRun;
        dto.maxMilestones = settings.maxMilestonesPerRun;
        dto.isAdmin = admin;
        // Sandbox hosts contain '.sandbox.' (Organization is not readable by every user).
        dto.isSandbox = URL.getOrgDomainUrl().getHost().contains('.sandbox.');
        dto.jobScheduled = !jobs.isEmpty();
        dto.nextFireTime = jobs.isEmpty() ? null : jobs[0].NextFireTime;
        dto.scheduleText = scheduleText(jobs);
        dto.activeRunRecordId = EmburseProjectSyncService.findActiveRunId();
        dto.notifyEmail = admin ? settings.notifyEmail : null;
        return dto;
    }

    private static String scheduleText(List<CronTrigger> jobs) {
        if (jobs.isEmpty()) {
            return 'The daily sync is not scheduled.';
        }
        EmburseImportScheduler.CronParts parts = EmburseImportScheduler.parseCron(jobs[0].CronExpression);
        if (parts == null) {
            return 'The daily sync is scheduled.';
        }
        String minute = parts.minute < 10 ? '0' + parts.minute : String.valueOf(parts.minute);
        String hour = parts.hour < 10 ? '0' + parts.hour : String.valueOf(parts.hour);
        return 'Daily at ' + hour + ':' + minute + ' (' + jobs[0].TimeZoneSidKey + '), days ' + parts.days + '.';
    }

    private static RunDto toDto(Emburse_Project_Sync_Run__c run, Integer retryableCount) {
        RunDto dto = new RunDto();
        dto.recordId = run.Id;
        dto.name = run.Name;
        dto.runId = run.Run_Id__c;
        dto.triggerType = run.Trigger__c;
        dto.status = run.Status__c;
        dto.dryRun = run.Dry_Run__c;
        dto.mode = run.Mode__c;
        dto.writeActive = run.Write_Active__c;
        dto.requestedByName = run.Requested_By__r?.Name;
        dto.startedAt = run.Started_At__c;
        dto.finishedAt = run.Finished_At__c;
        dto.durationSeconds = secondsBetween(run.Started_At__c, run.Finished_At__c);
        dto.received = toInteger(run.Received__c);
        dto.sentCount = toInteger(run.Sent_Count__c);
        dto.closedCount = toInteger(run.Closed_Count__c);
        dto.wouldSendCount = toInteger(run.Would_Send_Count__c);
        dto.wouldCloseCount = toInteger(run.Would_Close_Count__c);
        dto.unchangedCount = toInteger(run.Unchanged_Count__c);
        dto.heldCount = toInteger(run.Held_Count__c);
        dto.skippedCount = toInteger(run.Skipped_Count__c);
        dto.failedCount = toInteger(run.Failed_Count__c);
        dto.errorText = run.Error_Text__c;
        dto.pollAttempts = toInteger(run.Poll_Attempts__c);
        dto.retryOfRunId = run.Retry_Of__c;
        dto.retryOfName = run.Retry_Of__r?.Name;
        dto.retryAttempt = toInteger(run.Retry_Attempt__c);
        dto.retryableCount = retryableCount;
        dto.isTerminal = EmburseProjectSyncService.isTerminal(run.Status__c);
        return dto;
    }

    private static RunDto toDto(Emburse_Project_Sync_Run__c run, Map<Id, Integer> retryableByRun) {
        return toDto(run, retryableByRun.get(run.Id) ?? 0);
    }

    private static ItemDto toItemDto(Emburse_Project_Sync_Item__c item) {
        ItemDto dto = new ItemDto();
        dto.itemId = item.Id;
        dto.runRecordId = item.Run__c;
        dto.milestoneId = item.Milestone__c ?? EmburseProjectSyncService.parseMilestoneId(item.Milestone_Id__c);
        dto.milestoneName = item.Milestone__r?.Name;
        dto.projectName = item.Project__r?.Name;
        dto.allocationKey = item.Allocation_Key__c;
        dto.outcome = item.Outcome__c;
        dto.reason = item.Reason__c;
        dto.retryClass = item.Retry_Class__c;
        dto.retryCount = toInteger(item.Retry_Count__c);
        dto.isLatest = item.Is_Latest__c;
        return dto;
    }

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
        if (String.isBlank(recordId)) {
            throw auraError(RUN_NOT_FOUND_MESSAGE);
        }
        try {
            Id parsed = Id.valueOf(recordId);
            if (parsed.getSObjectType() != Emburse_Project_Sync_Run__c.SObjectType) {
                throw auraError(RUN_NOT_FOUND_MESSAGE);
            }
            return parsed;
        } catch (System.StringException e) {
            throw auraError(RUN_NOT_FOUND_MESSAGE);
        }
    }

    private static Boolean isAdmin() {
        return FeatureManagement.checkPermission(EmburseProjectSyncService.PERMISSION_ADMIN);
    }

    private static void requireOperator() {
        if (!FeatureManagement.checkPermission(EmburseProjectSyncService.PERMISSION_RUN) && !isAdmin()) {
            throw auraError(NO_PERMISSION_MESSAGE);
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
