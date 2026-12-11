/**
 * Deletes old Emburse project sync run records (CRTN-265/246). A run is a system-written log: it is kept long enough to
 * debug a problem and then removed, so the object does not grow for ever (one run a day plus manual and retry runs).
 * The result rows (Emburse_Project_Sync_Item__c) are children of the run in a master-detail relationship and go with it;
 * the current state of every milestone stays on the milestone sync fields, so nothing the console needs is lost.
 *
 * Retention (from the run's CreatedDate):
 *  - clean runs (Needs_Attention__c false): the number of days of the setting Retention_Days__c (default 90);
 *  - runs that need attention (failed, completed with errors, conflict, unknown, or with held or failed milestones):
 *    four times as long.
 * A run that is still QUEUED or RUNNING is never deleted. Deleted records go to the Recycle Bin (15 days).
 *
 * The delete runs in user mode: it works for the user who scheduled the job (a System Administrator), and removes
 * nothing for a user who cannot delete runs. The result of a run of this job is visible in Setup, Apex Jobs.
 */
public with sharing class EmburseProjectSyncPurgeBatch implements Database.Batchable<SObject>, Database.Stateful {

    /** Days a clean run is kept when the setting is blank. */
    @TestVisible public static final Integer DEFAULT_RETENTION_DAYS = 90;
    /** Runs that need attention are kept this many times longer. */
    @TestVisible public static final Integer ATTENTION_FACTOR = 4;

    private final Integer cleanDays;
    private final Integer attentionDays;

    /** Runs deleted so far (kept across the chunks of one job). */
    public Integer deletedCount = 0;
    /** Runs that could not be deleted (for example no delete permission). */
    public Integer failedCount = 0;

    /** Uses the default retention. */
    public EmburseProjectSyncPurgeBatch() {
        this(DEFAULT_RETENTION_DAYS);
    }

    /**
     * @param retentionDays days a clean run is kept; blank or lower than 1 uses the default
     */
    public EmburseProjectSyncPurgeBatch(Integer retentionDays) {
        this.cleanDays = (retentionDays == null || retentionDays < 1) ? DEFAULT_RETENTION_DAYS : retentionDays;
        this.attentionDays = this.cleanDays * ATTENTION_FACTOR;
    }

    /**
     * @param context batch context (unused)
     * @return the runs that are past their retention, oldest first
     */
    public Database.QueryLocator start(Database.BatchableContext context) {
        Datetime cleanCutoff = System.now().addDays(-cleanDays);
        Datetime attentionCutoff = System.now().addDays(-attentionDays);
        return Database.getQueryLocator([
            SELECT Id
            FROM Emburse_Project_Sync_Run__c
            WHERE Status__c NOT IN :EmburseProjectSyncService.ACTIVE_STATUSES
              AND ((Needs_Attention__c = false AND CreatedDate < :cleanCutoff)
                   OR (Needs_Attention__c = true AND CreatedDate < :attentionCutoff))
            WITH USER_MODE
            ORDER BY CreatedDate ASC
        ]);
    }

    /**
     * @param context batch context (unused)
     * @param scope one chunk of runs to delete
     */
    public void execute(Database.BatchableContext context, List<Emburse_Project_Sync_Run__c> scope) {
        if (scope == null || scope.isEmpty()) {
            return;
        }
        List<Database.DeleteResult> results = Database.delete(scope, false, AccessLevel.USER_MODE);
        for (Database.DeleteResult result : results) {
            if (result.isSuccess()) {
                deletedCount++;
            } else {
                failedCount++;
            }
        }
    }

    /**
     * @param context batch context (unused)
     */
    public void finish(Database.BatchableContext context) {
        // Nothing to clean up: the counts above are the result; a failed delete shows as failedCount.
    }
}
