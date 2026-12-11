/**
 * Tests of EmburseTriggerHandler (CRTN-265/246): bypass keys and the no-op outside a trigger.
 */
@IsTest
private with sharing class EmburseTriggerHandlerTest {

    @IsTest
    static void shouldReportBypassed_WhenBypassIsSet() {
        EmburseTriggerHandler.bypass('SomeHandler');

        Assert.isTrue(EmburseTriggerHandler.isBypassed('SomeHandler'), 'The handler is bypassed');
        Assert.isFalse(EmburseTriggerHandler.isBypassed('OtherHandler'), 'Another handler is not');
    }

    @IsTest
    static void shouldClearOneBypass_WhenClearBypassIsCalled() {
        EmburseTriggerHandler.bypass('A');
        EmburseTriggerHandler.bypass('B');

        EmburseTriggerHandler.clearBypass('A');

        Assert.isFalse(EmburseTriggerHandler.isBypassed('A'), 'A is cleared');
        Assert.isTrue(EmburseTriggerHandler.isBypassed('B'), 'B stays');
    }

    @IsTest
    static void shouldClearEveryBypass_WhenClearAllIsCalled() {
        EmburseTriggerHandler.bypass('A');
        EmburseTriggerHandler.bypass('B');

        EmburseTriggerHandler.clearAllBypasses();

        Assert.isFalse(EmburseTriggerHandler.isBypassed('A') || EmburseTriggerHandler.isBypassed('B'), 'Nothing is bypassed');
    }

    @IsTest
    static void shouldIgnoreBlankName_WhenBypassIsCalled() {
        EmburseTriggerHandler.bypass(null);
        EmburseTriggerHandler.bypass('');

        Assert.isFalse(EmburseTriggerHandler.isBypassed(null), 'A null name is never bypassed');
        Assert.isFalse(EmburseTriggerHandler.isBypassed(''), 'A blank name is not stored');
    }

    @IsTest
    static void shouldDoNothing_WhenRunOutsideATrigger() {
        // Not a trigger context: run() must return without an error.
        new EmburseMilestoneTriggerHandler().run();

        Assert.areEqual(0, Limits.getQueueableJobs(), 'No job is queued outside a trigger');
    }

    /** Records which context method was called. */
    private class RecordingHandler extends EmburseTriggerHandler {
        public List<String> calls = new List<String>();
        protected override void beforeInsert() { calls.add('beforeInsert'); }
        protected override void beforeUpdate() { calls.add('beforeUpdate'); }
        protected override void beforeDelete() { calls.add('beforeDelete'); }
        protected override void afterInsert() { calls.add('afterInsert'); }
        protected override void afterUpdate() { calls.add('afterUpdate'); }
        protected override void afterDelete() { calls.add('afterDelete'); }
        protected override void afterUndelete() { calls.add('afterUndelete'); }
    }

    @IsTest
    static void shouldCallTheMatchingMethod_WhenEachOperationIsDispatched() {
        RecordingHandler handler = new RecordingHandler();

        handler.dispatch(System.TriggerOperation.BEFORE_INSERT);
        handler.dispatch(System.TriggerOperation.BEFORE_UPDATE);
        handler.dispatch(System.TriggerOperation.BEFORE_DELETE);
        handler.dispatch(System.TriggerOperation.AFTER_INSERT);
        handler.dispatch(System.TriggerOperation.AFTER_UPDATE);
        handler.dispatch(System.TriggerOperation.AFTER_DELETE);
        handler.dispatch(System.TriggerOperation.AFTER_UNDELETE);

        Assert.areEqual(
            new List<String>{ 'beforeInsert', 'beforeUpdate', 'beforeDelete', 'afterInsert', 'afterUpdate', 'afterDelete', 'afterUndelete' },
            handler.calls, 'Each operation reaches its own method, once'
        );
    }

    @IsTest
    static void shouldDoNothing_WhenDefaultMethodsAreUsed() {
        EmburseTriggerHandler handler = new EmburseTriggerHandler();

        handler.dispatch(System.TriggerOperation.AFTER_UPDATE);
        handler.dispatch(System.TriggerOperation.BEFORE_INSERT);

        Assert.areEqual(0, Limits.getQueueableJobs(), 'The base handler does nothing');
    }
}
