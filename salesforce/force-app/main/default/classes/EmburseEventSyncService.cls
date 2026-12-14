/**
 * Change-driven allocation sync (CRTN-265/246): decides, from the records of a trigger, whether a saved change can alter an
 * allocation in Emburse and, if so, queues ONE background job (EmburseEventSyncQueueable) that syncs the affected revenue
 * milestones with run trigger EVENT.
 *
 * Safety rules (these hooks run on saves made by other integrations, so they must never break the host save):
 *  - the kill switch (Emburse_Project_Sync_Setting__mdt.Default.Event_Sync_Enabled__c, default false) is the first check and costs no SOQL;
 *  - the trigger only compares fields in memory and collects ids; every query runs in the background job;
 *  - at most one job is queued per transaction and only when the queueable limit allows it;
 *  - every entry method catches all exceptions and returns false: a failure here never rolls back the host save.
 *
 * Events that are dropped (job limit, an active run, more than the per-run maximum of milestones) are picked up by the daily
 * run, which is a full run (mode ALL).
 *
 * Sharing: inherited, because it only compares in-memory records. The queries are in EmburseEventSyncSelector (without sharing).
 */
public inherited sharing class EmburseEventSyncService {

    /** Bypass key that switches off every Emburse event hook (see EmburseTriggerHandler.bypass). */
    public static final String BYPASS_ALL = 'EmburseEventSync';

    /** Milestone fields that change what is sent to Emburse. The Emburse_Allocation_* tracking fields are left out on purpose: the sync writes them. */
    public static final Set<String> MILESTONE_FIELDS = new Set<String>{
        'Name', 'pse__Status__c', 'pse__Closed_for_Expense_Entry__c', 'pse__Actual_Date__c', 'NetSuite_Practice_ID__c',
        'NetSuite_Cost_Center_ID__c', 'Expense_reports_approver__c', 'pse__Project__c'
    };
    /** Project fields that change what is sent to Emburse. */
    public static final Set<String> PROJECT_FIELDS = new Set<String>{
        'Name', 'pse__Account__c', 'CurrencyIsoCode', 'pse__Project_Type__c', 'pse__Stage__c', 'pse__Is_Active__c',
        'pse__Closed_for_Expense_Entry__c', 'pse__Send_to_Third_Party_Expenses_Application__c', 'pse__End_Date__c', 'NS_Cost_Center_ID__c'
    };
    /** Assignment fields that change which people belong to a milestone. */
    public static final Set<String> ASSIGNMENT_FIELDS = new Set<String>{ 'pse__Status__c', 'pse__Resource__c', 'pse__Milestone__c' };
    /** Resource (Contact) fields that change the person sent to Emburse. */
    public static final Set<String> CONTACT_FIELDS = new Set<String>{
        'FirstName', 'LastName', 'Email', 'CurrencyIsoCode', 'pse__Resource_Role__c', 'pse__Is_Resource_Active__c', 'Inactive__c',
        'pse__Salesforce_User__c', 'pse__Practice__c'
    };
    /** User fields that change the person sent to Emburse (the Paylocity employee id). */
    public static final Set<String> USER_FIELDS = new Set<String>{ 'EE_ID__c' };

    /** True once a job was queued in this transaction (one per transaction). */
    private static Boolean jobQueued = false;

    /** The ids a job has to resolve to milestones. A plain data holder that the queueable carries. */
    public class EventSet {
        public Set<Id> milestoneIds = new Set<Id>();
        public Set<Id> projectIds = new Set<Id>();
        public Set<Id> contactIds = new Set<Id>();
        public Set<Id> userIds = new Set<Id>();

        /** @return true when nothing was collected */
        public Boolean isEmpty() {
            return milestoneIds.isEmpty() && projectIds.isEmpty() && contactIds.isEmpty() && userIds.isEmpty();
        }
    }

    // ---------------------------------------------------------------- entry points (called by the trigger handlers)

    /**
     * @param newList Trigger.new of an after insert or after update
     * @param oldMap Trigger.oldMap, null on insert
     * @return true when a job was queued
     */
    public static Boolean onMilestonesSaved(List<pse__Milestone__c> newList, Map<Id, pse__Milestone__c> oldMap) {
        if (!isActive()) {
            return false;
        }
        try {
            return enqueue(milestoneEvents(newList, oldMap));
        } catch (Exception e) {
            return swallow(e);
        }
    }

    /**
     * @param newList Trigger.new of an after update
     * @param oldMap Trigger.oldMap
     * @return true when a job was queued
     */
    public static Boolean onProjectsUpdated(List<pse__Proj__c> newList, Map<Id, pse__Proj__c> oldMap) {
        if (!isActive()) {
            return false;
        }
        try {
            return enqueue(projectEvents(newList, oldMap));
        } catch (Exception e) {
            return swallow(e);
        }
    }

    /**
     * An assignment moves a person between milestones: both the new and the old milestone are affected.
     * @param newList Trigger.new of an after insert or after update
     * @param oldMap Trigger.oldMap, null on insert
     * @return true when a job was queued
     */
    public static Boolean onAssignmentsSaved(List<pse__Assignment__c> newList, Map<Id, pse__Assignment__c> oldMap) {
        if (!isActive()) {
            return false;
        }
        try {
            return enqueue(assignmentEvents(newList, oldMap));
        } catch (Exception e) {
            return swallow(e);
        }
    }

    /**
     * @param oldList Trigger.old of an after delete
     * @return true when a job was queued
     */
    public static Boolean onAssignmentsDeleted(List<pse__Assignment__c> oldList) {
        if (!isActive()) {
            return false;
        }
        try {
            return enqueue(assignmentDeleteEvents(oldList));
        } catch (Exception e) {
            return swallow(e);
        }
    }

    /**
     * Only resources (pse__Is_Resource__c) take part in the sync.
     * @param newList Trigger.new of an after update
     * @param oldMap Trigger.oldMap
     * @return true when a job was queued
     */
    public static Boolean onContactsUpdated(List<Contact> newList, Map<Id, Contact> oldMap) {
        if (!isActive()) {
            return false;
        }
        try {
            return enqueue(contactEvents(newList, oldMap));
        } catch (Exception e) {
            return swallow(e);
        }
    }

    /**
     * @param newList Trigger.new of an after update
     * @param oldMap Trigger.oldMap
     * @return true when a job was queued
     */
    public static Boolean onUsersUpdated(List<User> newList, Map<Id, User> oldMap) {
        if (!isActive()) {
            return false;
        }
        try {
            return enqueue(userEvents(newList, oldMap));
        } catch (Exception e) {
            return swallow(e);
        }
    }

    // ---------------------------------------------------------------- what to collect (pure, no SOQL or DML)

    /**
     * @param newList milestones after the save
     * @param oldMap milestones before the save, null on insert
     * @return the milestones that are new or whose watched fields changed
     */
    public static EventSet milestoneEvents(List<pse__Milestone__c> newList, Map<Id, pse__Milestone__c> oldMap) {
        EventSet events = new EventSet();
        events.milestoneIds = changedIds(newList, oldMap, MILESTONE_FIELDS);
        return events;
    }

    /**
     * @param newList projects after the save
     * @param oldMap projects before the save
     * @return the projects whose watched fields changed
     */
    public static EventSet projectEvents(List<pse__Proj__c> newList, Map<Id, pse__Proj__c> oldMap) {
        EventSet events = new EventSet();
        events.projectIds = changedIds(newList, oldMap, PROJECT_FIELDS);
        return events;
    }

    /**
     * @param newList assignments after the save
     * @param oldMap assignments before the save, null on insert
     * @return the new milestone of every new or changed assignment, plus the old milestone when it changed
     */
    public static EventSet assignmentEvents(List<pse__Assignment__c> newList, Map<Id, pse__Assignment__c> oldMap) {
        EventSet events = new EventSet();
        List<SObject> records = new List<SObject>();
        if (newList != null) {
            records.addAll(newList);
        }
        for (SObject record : records) {
            SObject before = oldMap == null ? null : oldMap.get(record.Id);
            if (before != null && !hasChanged(record, before, ASSIGNMENT_FIELDS)) {
                continue;
            }
            addIfSet(events.milestoneIds, record.get('pse__Milestone__c'));
            if (before != null) {
                addIfSet(events.milestoneIds, before.get('pse__Milestone__c'));
            }
        }
        return events;
    }

    /**
     * @param oldList deleted assignments
     * @return the milestones they belonged to
     */
    public static EventSet assignmentDeleteEvents(List<pse__Assignment__c> oldList) {
        EventSet events = new EventSet();
        List<SObject> records = new List<SObject>();
        if (oldList != null) {
            records.addAll(oldList);
        }
        for (SObject record : records) {
            addIfSet(events.milestoneIds, record.get('pse__Milestone__c'));
        }
        return events;
    }

    /**
     * @param newList contacts after the save
     * @param oldMap contacts before the save
     * @return the changed contacts that are, or were, resources
     */
    public static EventSet contactEvents(List<Contact> newList, Map<Id, Contact> oldMap) {
        EventSet events = new EventSet();
        Map<Id, Contact> currentById = newList == null ? new Map<Id, Contact>() : new Map<Id, Contact>(newList);
        for (Id contactId : changedIds(newList, oldMap, CONTACT_FIELDS)) {
            Contact current = currentById.get(contactId);
            Contact before = oldMap?.get(contactId);
            if (current?.pse__Is_Resource__c == true || before?.pse__Is_Resource__c == true) {
                events.contactIds.add(contactId);
            }
        }
        return events;
    }

    /**
     * @param newList users after the save
     * @param oldMap users before the save
     * @return the users whose Paylocity employee id changed
     */
    public static EventSet userEvents(List<User> newList, Map<Id, User> oldMap) {
        EventSet events = new EventSet();
        events.userIds = changedIds(newList, oldMap, USER_FIELDS);
        return events;
    }

    // ---------------------------------------------------------------- change detection (pure)

    /**
     * @param newList records after the save
     * @param oldMap records before the save; null on insert, where every record counts as changed
     * @param fields API names of the fields that matter
     * @return ids of the records that are new or whose watched fields differ from the old values
     */
    public static Set<Id> changedIds(List<SObject> newList, Map<Id, SObject> oldMap, Set<String> fields) {
        Set<Id> result = new Set<Id>();
        for (SObject record : newList ?? new List<SObject>()) {
            SObject before = oldMap == null ? null : oldMap.get(record.Id);
            if (before == null || hasChanged(record, before, fields)) {
                result.add(record.Id);
            }
        }
        return result;
    }

    /**
     * @param current record after the save
     * @param before record before the save
     * @param fields API names of the fields to compare
     * @return true when any of the fields has another value
     */
    public static Boolean hasChanged(SObject current, SObject before, Set<String> fields) {
        for (String field : fields) {
            if (current.get(field) != before.get(field)) {
                return true;
            }
        }
        return false;
    }

    // ---------------------------------------------------------------- resolving (background job)

    /**
     * Turns the collected ids into the revenue milestones to sync: the milestones themselves, those of the projects,
     * those where a contact is an assignee or the approver, and those of the contacts linked to the users.
     * @param events the collected ids
     * @param suffix revenue milestone name suffix; blank = every name
     * @param maxRows maximum rows read per query
     * @return ids of the revenue milestones
     */
    public static Set<Id> resolveMilestoneIds(EventSet events, String suffix, Integer maxRows) {
        Set<Id> result = new Set<Id>();
        if (events == null || events.isEmpty()) {
            return result;
        }
        Set<Id> contactIds = new Set<Id>(events.contactIds);
        if (!events.userIds.isEmpty()) {
            contactIds.addAll(EmburseEventSyncSelector.contactIdsByUsers(events.userIds, maxRows));
        }
        result.addAll(EmburseEventSyncSelector.revenueMilestonesByIds(events.milestoneIds, suffix, maxRows));
        result.addAll(EmburseEventSyncSelector.revenueMilestonesByProjects(events.projectIds, suffix, maxRows));
        result.addAll(EmburseEventSyncSelector.revenueMilestonesByContacts(contactIds, suffix, maxRows));
        return result;
    }

    /**
     * @param ids milestone ids
     * @param maxCount largest number of milestones one run takes
     * @return the ids in a stable order, cut to maxCount (the rest is left for the daily full run)
     */
    public static List<Id> limitIds(Set<Id> ids, Integer maxCount) {
        List<Id> sorted = new List<Id>(ids ?? new Set<Id>());
        sorted.sort();
        Integer cap = EmburseProjectSyncService.clampMaxMilestones(maxCount);
        List<Id> limited = new List<Id>();
        for (Integer i = 0; i < sorted.size() && i < cap; i++) {
            limited.add(sorted[i]);
        }
        return limited;
    }

    // ---------------------------------------------------------------- internals

    /**
     * @return true when the kill switch is on and no bypass is set; reads no SOQL
     */
    @TestVisible
    private static Boolean isActive() {
        return !EmburseTriggerHandler.isBypassed(BYPASS_ALL) && EmburseProjectSyncService.getSettings().eventSyncEnabled == true;
    }

    /**
     * Queues the job once per transaction, only when the queueable limit allows it.
     * @param events the collected ids
     * @return true when a job was queued
     */
    private static Boolean enqueue(EventSet events) {
        if (events.isEmpty() || jobQueued || Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            return false;
        }
        System.enqueueJob(new EmburseEventSyncQueueable(events));
        jobQueued = true;
        return true;
    }

    /** Resets the once-per-transaction guard. Tests only: a real transaction never needs it. */
    @TestVisible
    private static void resetJobGuard() {
        jobQueued = false;
    }

    private static void addIfSet(Set<Id> target, Object value) {
        if (value != null) {
            target.add((Id) value);
        }
    }

    /** A failure of this hook is recorded at WARN level (exception type only, no data) and never reaches the host save. */
    private static Boolean swallow(Exception e) {
        System.debug(LoggingLevel.WARN, 'Emburse event sync hook failed: ' + e.getTypeName());
        return false;
    }
}
