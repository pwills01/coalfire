/**
 * Deletes old Resolved data gaps (CRTN-234/245, 2026-12-04): a gap is kept 90 days after it was resolved and then removed, so the register does
 * not grow for ever. Open, In progress and Ignored gaps are never deleted. Deleted records go to the Recycle Bin (15 days).
 * Started once a day by EmburseImportPurgeScheduler, next to the purge of old runs.
 *
 * The delete runs in user mode: it works for the user who scheduled the job (a System Administrator, who has the Emburse_Expense_Console_Admin
 * permission set) and removes nothing for a user who cannot delete gaps. The result is visible in Setup, Apex Jobs.
 */
public with sharing class EmburseDataGapPurgeBatch implements Database.Batchable<SObject>, Database.Stateful {

    private final Integer retentionDays;

    /** Gaps deleted so far (kept across the chunks of one job). */
    public Integer deletedCount = 0;
    /** Gaps that could not be deleted (for example no delete permission). */
    public Integer failedCount = 0;

    /** Uses the standard retention. */
    public EmburseDataGapPurgeBatch() {
        this(EmburseDataGapService.RETENTION_DAYS_RESOLVED);
    }

    /**
     * @param resolvedRetentionDays days a Resolved gap is kept after Resolved On
     */
    public EmburseDataGapPurgeBatch(Integer resolvedRetentionDays) {
        this.retentionDays = resolvedRetentionDays;
    }

    /**
     * @param context batch context (unused)
     * @return the Resolved gaps that are past their retention, oldest first
     */
    public Database.QueryLocator start(Database.BatchableContext context) {
        Date cutoff = Date.today().addDays(-retentionDays);
        return Database.getQueryLocator([
            SELECT Id
            FROM Emburse_Data_Gap__c
            WHERE Status__c = :EmburseDataGapService.STATUS_RESOLVED
              AND Resolved_On__c < :cutoff
            WITH USER_MODE
            ORDER BY Resolved_On__c ASC
        ]);
    }

    /**
     * @param context batch context (unused)
     * @param scope one chunk of gaps to delete
     */
    public void execute(Database.BatchableContext context, List<Emburse_Data_Gap__c> scope) {
        if (scope == null || scope.isEmpty()) {
            return;
        }
        for (Database.DeleteResult result : Database.delete(scope, false, AccessLevel.USER_MODE)) {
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
        // Nothing to clean up: the counts above are the result.
    }
}
