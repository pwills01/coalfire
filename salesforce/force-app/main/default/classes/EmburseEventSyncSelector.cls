/**
 * Queries of the change-driven sync (CRTN-265/246). Every method returns ids only.
 *
 * without sharing, on purpose: the job decides which milestones are affected by a change, and that must not depend on the
 * sharing of the user whose save started it. It reads ids and writes nothing. The caller is EmburseEventSyncQueueable, a
 * system process with no user action behind it, so there is no Custom Permission to check here; the kill switch
 * Event_Sync_Enabled__c is the gate.
 */
public without sharing class EmburseEventSyncSelector {

    /**
     * @param milestoneIds milestone ids
     * @param suffix revenue name suffix, blank = every name
     * @param maxRows row limit
     * @return the ids that are revenue milestones and exist
     */
    public static Set<Id> revenueMilestonesByIds(Set<Id> milestoneIds, String suffix, Integer maxRows) {
        if (milestoneIds == null || milestoneIds.isEmpty()) {
            return new Set<Id>();
        }
        String pattern = namePattern(suffix);
        Integer rows = rowLimit(maxRows);
        return new Map<Id, pse__Milestone__c>([
            SELECT Id FROM pse__Milestone__c
            WHERE Id IN :milestoneIds AND Name LIKE :pattern
            LIMIT :rows
        ]).keySet();
    }

    /**
     * @param projectIds project ids
     * @param suffix revenue name suffix, blank = every name
     * @param maxRows row limit
     * @return ids of the revenue milestones of the projects
     */
    public static Set<Id> revenueMilestonesByProjects(Set<Id> projectIds, String suffix, Integer maxRows) {
        if (projectIds == null || projectIds.isEmpty()) {
            return new Set<Id>();
        }
        String pattern = namePattern(suffix);
        Integer rows = rowLimit(maxRows);
        return new Map<Id, pse__Milestone__c>([
            SELECT Id FROM pse__Milestone__c
            WHERE pse__Project__c IN :projectIds AND Name LIKE :pattern
            ORDER BY Id
            LIMIT :rows
        ]).keySet();
    }

    /**
     * Milestones where a contact is an assignee or the expense approver.
     * @param contactIds contact ids
     * @param suffix revenue name suffix, blank = every name
     * @param maxRows row limit of each of the two queries
     * @return ids of the revenue milestones
     */
    public static Set<Id> revenueMilestonesByContacts(Set<Id> contactIds, String suffix, Integer maxRows) {
        Set<Id> result = new Set<Id>();
        if (contactIds == null || contactIds.isEmpty()) {
            return result;
        }
        String pattern = namePattern(suffix);
        Integer rows = rowLimit(maxRows);
        result.addAll(new Map<Id, pse__Milestone__c>([
            SELECT Id FROM pse__Milestone__c
            WHERE Id IN (SELECT pse__Milestone__c FROM pse__Assignment__c WHERE pse__Resource__c IN :contactIds)
              AND Name LIKE :pattern
            ORDER BY Id
            LIMIT :rows
        ]).keySet());
        result.addAll(new Map<Id, pse__Milestone__c>([
            SELECT Id FROM pse__Milestone__c
            WHERE Expense_reports_approver__c IN :contactIds AND Name LIKE :pattern
            ORDER BY Id
            LIMIT :rows
        ]).keySet());
        return result;
    }

    /**
     * @param userIds user ids
     * @param maxRows row limit
     * @return ids of the resources (contacts) linked to the users
     */
    public static Set<Id> contactIdsByUsers(Set<Id> userIds, Integer maxRows) {
        if (userIds == null || userIds.isEmpty()) {
            return new Set<Id>();
        }
        Integer rows = rowLimit(maxRows);
        return new Map<Id, Contact>([
            SELECT Id FROM Contact
            WHERE pse__Salesforce_User__c IN :userIds AND pse__Is_Resource__c = true
            ORDER BY Id
            LIMIT :rows
        ]).keySet();
    }

    /**
     * @param suffix revenue name suffix, may be blank
     * @return the LIKE pattern: % plus the escaped suffix, or % alone when no suffix is set
     */
    @TestVisible
    private static String namePattern(String suffix) {
        if (String.isBlank(suffix)) {
            return '%';
        }
        return '%' + suffix.replace('\\', '\\\\').replace('%', '\\%').replace('_', '\\_');
    }

    private static Integer rowLimit(Integer maxRows) {
        return Math.max(1, maxRows ?? EmburseProjectSyncService.MAX_MILESTONES_HARD + 1);
    }
}
