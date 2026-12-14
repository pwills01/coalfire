/**
 * Base class of the Emburse trigger handlers (CRTN-265/246): routes the trigger context to one method per context, honours a
 * static bypass, and does nothing outside a trigger. The org already has a TriggerHandler class (and other frameworks), so this
 * one has its own name and does not depend on them.
 *
 * A trigger holds one line: new <Name>TriggerHandler().run();
 * A subclass overrides only the contexts it needs and returns its name from handlerName().
 *
 * Bypass (data loads, migrations): EmburseTriggerHandler.bypass('EmburseMilestoneTriggerHandler'), or the key
 * EmburseEventSyncService.BYPASS_ALL to stop every Emburse event hook. Clear it with clearBypass or clearAllBypasses.
 */
public virtual inherited sharing class EmburseTriggerHandler {

    private static final Set<String> BYPASSED = new Set<String>();

    // ---------------------------------------------------------------- bypass

    /**
     * @param handlerName name of the handler (or the BYPASS_ALL key) to switch off for the rest of the transaction
     */
    public static void bypass(String handlerName) {
        if (String.isNotBlank(handlerName)) {
            BYPASSED.add(handlerName);
        }
    }

    /**
     * @param handlerName name of the handler (or key) to switch on again
     */
    public static void clearBypass(String handlerName) {
        BYPASSED.remove(handlerName);
    }

    /** Switches every handler on again. */
    public static void clearAllBypasses() {
        BYPASSED.clear();
    }

    /**
     * @param handlerName name of the handler (or key)
     * @return true while the handler is bypassed
     */
    public static Boolean isBypassed(String handlerName) {
        return handlerName != null && BYPASSED.contains(handlerName);
    }

    // ---------------------------------------------------------------- routing

    /**
     * Calls the method of the current trigger context. Returns without doing anything outside a trigger or while bypassed.
     */
    public void run() {
        if (!Trigger.isExecuting || Trigger.operationType == null || isBypassed(handlerName())) {
            return;
        }
        dispatch(Trigger.operationType);
    }

    /**
     * Routes one operation to its method (separate from run() so that every route can be tested without DML).
     * @param operation the trigger operation
     */
    @TestVisible
    private void dispatch(System.TriggerOperation operation) {
        switch on operation {
            when BEFORE_INSERT { beforeInsert(); }
            when BEFORE_UPDATE { beforeUpdate(); }
            when BEFORE_DELETE { beforeDelete(); }
            when AFTER_INSERT { afterInsert(); }
            when AFTER_UPDATE { afterUpdate(); }
            when AFTER_DELETE { afterDelete(); }
            when AFTER_UNDELETE { afterUndelete(); }
        }
    }

    /**
     * @return the name used for the bypass; subclasses return their class name
     */
    protected virtual String handlerName() {
        return 'EmburseTriggerHandler';
    }

    protected virtual void beforeInsert() { }

    protected virtual void beforeUpdate() { }

    protected virtual void beforeDelete() { }

    protected virtual void afterInsert() { }

    protected virtual void afterUpdate() { }

    protected virtual void afterDelete() { }

    protected virtual void afterUndelete() { }
}
