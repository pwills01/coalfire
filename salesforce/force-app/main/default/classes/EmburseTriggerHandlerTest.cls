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
}
