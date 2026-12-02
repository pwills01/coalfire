/**
 * Deletes old Emburse import run records (CRTN-234/245, 2026-11-30). A run is a system-written log: it is kept long enough to
 * debug a problem and then removed, so the object does not grow for ever (about one run a day plus manual runs).
 *
 * Retention (from the run's CreatedDate):
 *  - clean runs (Needs_Attention__c false): 90 days;
 *  - runs that need attention (failed, completed with errors, conflict, unknown, or with rejected or failed lines): 365 days.
 * A run that is still QUEUED or RUNNING is never deleted. Deleted records go to the Recycle Bin (15 days).
 *
 * The delete runs in user mode: it works for the user who scheduled the job (a System Administrator), and removes
 * nothing for a user who cannot delete runs. The result of a run of this job is visible in Setup, Apex Jobs.
 */
public with sharing class EmburseImportPurgeBatch implements Database.Batchable<SObject>, Database.Stateful {

    /** Days a clean run is kept. */
    @TestVisible public static final Integer RETENTION_DAYS_CLEAN = 90;
    /** Days a run that needs attention is kept. */
    @TestVisible public static final Integer RETENTION_DAYS_ATTENTION = 365;

    private final Integer cleanDays;
    private final Integer attentionDays;

    /** Runs deleted so far (kept across the chunks of one job). */
    public Integer deletedCount = 0;
    /** Runs that could not be deleted (for example no delete permission). */
    public Integer failedCount = 0;

    /** Uses the standard retention. */
    public EmburseImportPurgeBatch() {
        this(RETENTION_DAYS_CLEAN, RETENTION_DAYS_ATTENTION);
    }

    /**
     * @param cleanRetentionDays days a clean run is kept
     * @param attentionRetentionDays days a run that needs attention is kept
     */
    public EmburseImportPurgeBatch(Integer cleanRetentionDays, Integer attentionRetentionDays) {
        this.cleanDays = cleanRetentionDays;
        this.attentionDays = attentionRetentionDays;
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
            FROM Emburse_Import_Run__c
            WHERE Status__c NOT IN :EmburseImportService.ACTIVE_STATUSES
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
    public void execute(Database.BatchableContext context, List<Emburse_Import_Run__c> scope) {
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
