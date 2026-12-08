%dw 2.0
output application/java
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * The feed configuration (vars.feedCfg), read once per run from the allocationSync.* properties. Nothing is hardcoded in the
 * flows or the modules: a later confirmation from Coalfire is a property change. Blank = not configured.
 */
fun flag(key: String) = (p(key) default "false") == "true"
fun csv(key: String) = p(key) default ""
---
{
	granularity: csv("allocationSync.granularity"),
	projectObject: csv("allocationSync.projectObject"),
	milestoneObject: csv("allocationSync.milestoneObject"),
	scopeWhere: csv("allocationSync.scopeWhere"),
	maxRecords: (csv("allocationSync.maxRecords") as Number),
	batchSize: (csv("allocationSync.batchSize") as Number),
	allocationNumberField: csv("allocationSync.allocationNumberField"),
	clientNumberField: csv("allocationSync.clientNumberField"),
	clientNameField: csv("allocationSync.clientNameField"),
	projectNameField: csv("allocationSync.projectNameField"),
	currencyField: csv("allocationSync.currencyField"),
	closeDateField: csv("allocationSync.closeDateField"),
	udf1Field: csv("allocationSync.udf1Field"),
	udf2Field: csv("allocationSync.udf2Field"),
	// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (milestone-level sources, 2026-12-07)
	milestoneCloseDateField: csv("allocationSync.milestoneCloseDateField"),
	milestoneUdf1Field: csv("allocationSync.milestoneUdf1Field"),
	milestoneUdf2Field: csv("allocationSync.milestoneUdf2Field"),
	closedDateTimeSuffix: csv("allocationSync.closedDateTimeSuffix"),
	// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (milestone-level sources, 2026-12-07)
	stageField: csv("allocationSync.stageField"),
	activeField: csv("allocationSync.activeField"),
	closedForExpenseField: csv("allocationSync.closedForExpenseField"),
	sendFlagField: csv("allocationSync.sendFlagField"),
	useSendFlag: flag("allocationSync.useSendFlag"),
	milestoneNameField: csv("allocationSync.milestoneNameField"),
	milestoneStatusField: csv("allocationSync.milestoneStatusField"),
	milestoneClosedForExpenseField: csv("allocationSync.milestoneClosedForExpenseField"),
	closeOnProjectStages: csv("allocationSync.closeOnProjectStages"),
	closeOnMilestoneStatuses: csv("allocationSync.closeOnMilestoneStatuses"),
	closeUnknown: flag("allocationSync.closeUnknown"),
	reopenPolicy: csv("allocationSync.reopenPolicy"),
	internalClientNumber: csv("allocationSync.internalClientNumber"),
	typeInternal: csv("allocationSync.typeInternal"),
	typeCustomer: csv("allocationSync.typeCustomer"),
	closedDateFormat: csv("allocationSync.closedDateFormat"),
	maxNameLength: (csv("allocationSync.maxNameLength") as Number),
	personsEnabled: flag("allocationSync.personsEnabled"),
	personIdField: csv("allocationSync.personIdField"),
	personNameField: csv("allocationSync.personNameField"),
	writeEnabled: flag("allocationSync.writeEnabled"),
	allowedHostPattern: csv("allocationSync.allowedHostPattern")
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed
