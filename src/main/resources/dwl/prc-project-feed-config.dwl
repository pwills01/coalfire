%dw 2.0
output application/java
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * The feed configuration (vars.feedCfg), read once per run from the feed.* properties. Nothing is hardcoded in the
 * flows or the modules: a later confirmation from Coalfire is a property change. Blank = not configured.
 */
fun flag(key: String) = (p(key) default "false") == "true"
fun csv(key: String) = p(key) default ""
---
{
	granularity: csv("feed.granularity"),
	projectObject: csv("feed.projectObject"),
	milestoneObject: csv("feed.milestoneObject"),
	scopeWhere: csv("feed.scopeWhere"),
	maxRecords: (csv("feed.maxRecords") as Number),
	batchSize: (csv("feed.batchSize") as Number),
	allocationNumberField: csv("feed.allocationNumberField"),
	clientNumberField: csv("feed.clientNumberField"),
	clientNameField: csv("feed.clientNameField"),
	projectNameField: csv("feed.projectNameField"),
	currencyField: csv("feed.currencyField"),
	closeDateField: csv("feed.closeDateField"),
	udf1Field: csv("feed.udf1Field"),
	udf2Field: csv("feed.udf2Field"),
	stageField: csv("feed.stageField"),
	activeField: csv("feed.activeField"),
	closedForExpenseField: csv("feed.closedForExpenseField"),
	sendFlagField: csv("feed.sendFlagField"),
	useSendFlag: flag("feed.useSendFlag"),
	milestoneNameField: csv("feed.milestoneNameField"),
	milestoneStatusField: csv("feed.milestoneStatusField"),
	milestoneClosedForExpenseField: csv("feed.milestoneClosedForExpenseField"),
	closeOnProjectStages: csv("feed.closeOnProjectStages"),
	closeOnMilestoneStatuses: csv("feed.closeOnMilestoneStatuses"),
	closeUnknown: flag("feed.closeUnknown"),
	reopenPolicy: csv("feed.reopenPolicy"),
	internalClientNumber: csv("feed.internalClientNumber"),
	typeInternal: csv("feed.typeInternal"),
	typeCustomer: csv("feed.typeCustomer"),
	closedDateFormat: csv("feed.closedDateFormat"),
	maxNameLength: (csv("feed.maxNameLength") as Number),
	personsEnabled: flag("feed.personsEnabled"),
	personIdField: csv("feed.personIdField"),
	personNameField: csv("feed.personNameField"),
	writeEnabled: flag("feed.writeEnabled"),
	allowedHostPattern: csv("feed.allowedHostPattern")
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed
