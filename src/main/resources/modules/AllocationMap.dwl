%dw 2.0
import every from dw::core::Arrays
import toHex from dw::core::Binaries
import dw::Crypto
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (new file)
/**
 * Certinia project (or milestone) -> Emburse allocation. Every source field, constant and switch comes from the
 * allocationSync.* properties through `cfg` (dwl/prc-project-feed-config.dwl), so a later confirmation changes a property,
 * not this module. Pure functions only: unit tested in src/test/munit/project-feed-modules-test-suite.xml.
 *
 * cfg = { granularity: PROJECT | MILESTONE, projectObject, milestoneObject, allocationNumberField, clientNumberField,
 *         clientNameField, projectNameField, currencyField, closeDateField, udf1Field, udf2Field, stageField,
 *         activeField, closedForExpenseField, sendFlagField, milestoneNameField, milestoneStatusField,
 *         milestoneClosedForExpenseField, milestoneCloseDateField, milestoneUdf1Field, milestoneUdf2Field,
 *         closedDateTimeSuffix, personsEnabled, personIdField, personNameField, internalClientNumber,
 *         typeInternal, typeCustomer, closedDateFormat, maxNameLength, scopeWhere, maxRecords, ... }
 * MILESTONE granularity: close date and UDF1/UDF2 are read from the Milestone first (milestone*Field), then from the
 * project field of the same name (closeDateField, udf1Field, udf2Field) when the Milestone value is blank.
 * A blank field name means "not configured": the value is left out of the allocation (never invented).
 */

// ---- request ---------------------------------------------------------------------------------------------------
fun isSfId(v) = (v default "") matches /^[A-Za-z0-9]{15,18}$/
fun idList(v) = if (v == null) [] else if (v is Array) v else [v]

// Result: { dryRun, mode, projectIds, milestoneIds, trigger, requestedBy, invalid }
fun validateRequest(body, defaultDryRun: Boolean) = do {
	var b = if (body is Object) body else {}
	var mode = (b.mode default "ALL") as String
	var projectIds = idList(b.projectIds)
	var milestoneIds = idList(b.milestoneIds)
	var trigger = (b.trigger default (if (mode == "BY_ID") "EVENT" else "MANUAL")) as String
	var requestedBy = (b.requestedBy default "") as String
	var bad =
		if ((body != null) and not (body is Object)) "The body must be a JSON object"
		else if ((b.dryRun != null) and not (b.dryRun is Boolean)) "dryRun must be true or false"
		else if (not (["ALL", "BY_ID"] contains mode)) "mode must be ALL or BY_ID"
		else if ((mode == "BY_ID") and isEmpty(projectIds) and isEmpty(milestoneIds)) "mode BY_ID needs projectIds or milestoneIds"
		else if ((mode == "ALL") and not (isEmpty(projectIds) and isEmpty(milestoneIds))) "mode ALL does not take projectIds or milestoneIds"
		else if ((sizeOf(projectIds) > 200) or (sizeOf(milestoneIds) > 200)) "At most 200 ids per list"
		else if (not ((projectIds ++ milestoneIds) every isSfId($))) "Ids must be 15 or 18 character Salesforce ids"
		else if (not (["SCHEDULED", "EVENT", "MANUAL"] contains trigger)) "trigger must be SCHEDULED, EVENT or MANUAL"
		else if (not (requestedBy matches /^[A-Za-z0-9]{0,18}$/)) "requestedBy must be a Salesforce id"
		else null
	---
	{
		dryRun: if (b.dryRun != null) b.dryRun else defaultDryRun,
		mode: mode,
		projectIds: projectIds,
		milestoneIds: milestoneIds,
		trigger: trigger,
		requestedBy: requestedBy,
		invalid: bad
	}
}

// ---- field access ----------------------------------------------------------------------------------------------
fun blank(v) = isEmpty(v default "")

// Salesforce API names, optionally through up to three parent hops (Parent__r.Field). Anything else is refused.
fun isFieldPath(name) = (name default "") matches /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*){0,3}$/
fun isIdentifier(name) = (name default "") matches /^[A-Za-z][A-Za-z0-9_]*$/

// Value at a dotted path of a query record (null when any hop is missing)
fun pathGet(rec, path) =
	if (blank(path)) null
	else ((path splitBy ".") reduce ((seg, acc = rec) -> if (acc == null) null else acc[seg]))

fun onMilestone(cfg) = cfg.granularity == "MILESTONE"
// In MILESTONE granularity the project fields are read through the milestone's project lookup
fun projectPrefix(cfg) = if (onMilestone(cfg)) "pse__Project__r." else ""
fun pf(rec, cfg, field) = pathGet(rec, if (blank(field)) null else (projectPrefix(cfg) ++ field))
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (milestone-level sources, 2026-12-07)
fun hasValue(v) = (v != null) and not ((v is String) and isEmpty(v))
// MILESTONE granularity: the Milestone's own field wins, the project field is the fallback. PROJECT granularity: project field only.
fun mf(rec, cfg, milestoneField, projectField) = do {
	var m = if (onMilestone(cfg) and not blank(milestoneField)) pathGet(rec, milestoneField) else null
	---
	if (hasValue(m)) m else pf(rec, cfg, projectField)
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (milestone-level sources, 2026-12-07)
// The allocation key field belongs to the record the allocation is built from (project or milestone)
fun keyOf(rec, cfg) = do {
	var v = pathGet(rec, cfg.allocationNumberField)
	---
	if (v == null) null else trim(v as String)
}

// ---- SOQL (own code only, ids are validated, never concatenated raw) ----------------------------------------------
fun uniq(list) = list distinctBy $

fun projectFieldNames(cfg) = uniq((([
	cfg.stageField, cfg.activeField, cfg.closedForExpenseField, cfg.sendFlagField, cfg.clientNumberField,
	cfg.clientNameField, cfg.projectNameField, cfg.currencyField, cfg.closeDateField, cfg.udf1Field, cfg.udf2Field,
	cfg.personIdField, cfg.personNameField,
	cfg.typeField // CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)
] ++ (if (onMilestone(cfg)) [] else [cfg.allocationNumberField])) filter (not blank($))) map ((f) -> projectPrefix(cfg) ++ f))

fun milestoneFieldNames(cfg) =
	if (onMilestone(cfg))
		uniq(([cfg.allocationNumberField, cfg.milestoneNameField, cfg.milestoneStatusField, cfg.milestoneClosedForExpenseField, cfg.milestoneCloseDateField, cfg.milestoneUdf1Field, cfg.milestoneUdf2Field, cfg.approverIdField, cfg.approverNameField] filter (not blank($))) ++ ["pse__Project__c"])
	else []

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)
fun allFieldNames(cfg) = uniq(["Id"] ++ projectFieldNames(cfg) ++ milestoneFieldNames(cfg))

fun isStatusValue(v) = (v default "") matches /^[A-Za-z][A-Za-z ]{0,39}$/
fun assignmentStatusList(cfg) = if (blank(cfg.assignmentStatuses)) [] else (((cfg.assignmentStatuses as String) splitBy ",") map trim($))
fun assignmentsWanted(cfg) = onMilestone(cfg) and ((cfg.filterTerms1Enabled default false) == true) and not blank(cfg.assignmentRelationship) and not blank(cfg.assignmentPersonIdField)
// Child query on the Milestone's assignments: only the resource's Paylocity id, only the configured statuses (own config, validated)
fun assignmentSubquery(cfg) =
	"(SELECT " ++ cfg.assignmentPersonIdField ++ " FROM " ++ cfg.assignmentRelationship ++
	(if (isEmpty(assignmentStatusList(cfg)) or blank(cfg.assignmentStatusField)) "" else (" WHERE " ++ cfg.assignmentStatusField ++ " IN " ++ inList(assignmentStatusList(cfg)))) ++ ")"
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)

fun quote(v) = "'" ++ (v as String) ++ "'"
fun inList(ids) = "(" ++ ((ids map quote($)) joinBy ",") ++ ")"

// Result: { invalid: String | null, soql: String | null }
fun soql(cfg, req) = do {
	var fields = allFieldNames(cfg)
	var suffix = (cfg.revenueMilestoneNameSuffix default "") as String // CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)
	var obj = if (onMilestone(cfg)) cfg.milestoneObject else cfg.projectObject
	var byId = req.mode == "BY_ID"
	var idCond =
		if (not byId) null
		else if (onMilestone(cfg))
			("(" ++ (((if (isEmpty(req.milestoneIds)) [] else ["Id IN " ++ inList(req.milestoneIds)]) ++ (if (isEmpty(req.projectIds)) [] else ["pse__Project__c IN " ++ inList(req.projectIds)])) joinBy " OR ") ++ ")")
		else
			("(" ++ (((if (isEmpty(req.projectIds)) [] else ["Id IN " ++ inList(req.projectIds)]) ++ (if (isEmpty(req.milestoneIds)) [] else ["Id IN (SELECT pse__Project__c FROM " ++ cfg.milestoneObject ++ " WHERE Id IN " ++ inList(req.milestoneIds) ++ ")"])) joinBy " OR ") ++ ")")
	var revenueCond = if (onMilestone(cfg) and not isEmpty(suffix)) ((cfg.milestoneNameField default "Name") ++ " LIKE '%" ++ suffix ++ "'") else null
	var conds = (if (revenueCond == null) [] else [revenueCond]) ++ (if (idCond == null) [] else [idCond]) ++ (if (byId or blank(cfg.scopeWhere)) [] else ["(" ++ cfg.scopeWhere ++ ")"])
	var bad =
		if (not (["PROJECT", "MILESTONE"] contains cfg.granularity)) "allocationSync.granularity must be PROJECT or MILESTONE"
		else if (not (isIdentifier(cfg.projectObject) and isIdentifier(cfg.milestoneObject))) "object names are not valid API names"
		else if (blank(cfg.allocationNumberField)) "allocationSync.allocationNumberField is required"
		else if (not (fields every isFieldPath($))) "a feed field name is not a valid API name"
		else if (not (isEmpty(suffix) or (suffix matches /^[A-Za-z0-9 -]{1,60}$/))) "allocationSync.revenueMilestoneNameSuffix has characters that are not allowed"
		else if (assignmentsWanted(cfg) and not (isIdentifier(cfg.assignmentRelationship) and isFieldPath(cfg.assignmentPersonIdField) and (blank(cfg.assignmentStatusField) or isIdentifier(cfg.assignmentStatusField)) and (assignmentStatusList(cfg) every isStatusValue($)))) "an assignment setting is not valid"
		else null
	---
	{
		invalid: bad,
		soql: if (bad != null) null
			else "SELECT " ++ ((fields ++ (if (assignmentsWanted(cfg)) [assignmentSubquery(cfg)] else [])) joinBy ", ") ++ " FROM " ++ obj ++
				(if (isEmpty(conds)) "" else " WHERE " ++ (conds joinBy " AND ")) ++
				" ORDER BY Id LIMIT " ++ (cfg.maxRecords as Number)
	}
}

// ---- allocation view -------------------------------------------------------------------------------------------
fun clientNumberOf(rec, cfg) = do {
	var v = pf(rec, cfg, cfg.clientNumberField)
	---
	if (v == null) null else trim(v as String)
}

fun isInternal(rec, cfg) = (clientNumberOf(rec, cfg) != null) and (clientNumberOf(rec, cfg) == cfg.internalClientNumber)

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)
// C / NC. With allocationSync.typeField (the project type through the Milestone's project) the value decides; an unknown value gives null (the record is held TYPE_UNKNOWN).
// Without typeField the old rule applies (client number equals allocationSync.internalClientNumber).
fun typeCodeOf(rec, cfg) =
	if (blank(cfg.typeField)) (if (isInternal(rec, cfg)) cfg.typeInternal else cfg.typeCustomer)
	else do {
		var t = pf(rec, cfg, cfg.typeField)
		---
		if (t == null) null
		else if ((t as String) == cfg.typeInternalValue) cfg.typeInternal
		else if ((t as String) == cfg.typeCustomerValue) cfg.typeCustomer
		else null
	}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)

fun nameOf(rec, cfg) = do {
	var project = pf(rec, cfg, cfg.projectNameField)
	var milestone = if (onMilestone(cfg)) pathGet(rec, cfg.milestoneNameField) else null
	var full = if (milestone != null) ((project default "") ++ " - " ++ milestone) else project
	var max = cfg.maxNameLength as Number
	---
	if (full == null) null
	else if ((max > 0) and (sizeOf(full as String) > max)) ((full as String)[0 to max - 1])
	else full as String
}

// Date value from a query record (Date, DateTime or "yyyy-MM-dd..." text) to the configured text; blank = run time
fun closedDateText(v, cfg, runNow) = do {
	var dateText = if (blank(v)) null
		else if (v is Date) (v as String {format: "yyyy-MM-dd"})
		else ((v as String)[0 to 9])
	// time of day and UTC offset appended to a date-only value: allocationSync.closedDateTimeSuffix (default midnight UTC)
	var suffix = if (blank(cfg.closedDateTimeSuffix)) "T00:00:00Z" else (cfg.closedDateTimeSuffix as String)
	var dt = if (blank(v)) runNow
		else if (v is DateTime) v
		else ((dateText ++ suffix) as DateTime)
	---
	dt as String {format: cfg.closedDateFormat}
}

fun udaList(rec, cfg) = [
	{ name: "UDF1", value: mf(rec, cfg, cfg.milestoneUdf1Field, cfg.udf1Field) },
	{ name: "UDF2", value: mf(rec, cfg, cfg.milestoneUdf2Field, cfg.udf2Field) }
] filter (not blank($.value)) map ((u) -> { name: u.name, value: u.value as String })

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)
// The Paylocity id of the Milestone's expense approver (null when not configured or empty)
fun approverId(rec, cfg) = do {
	var v = if (blank(cfg.approverIdField)) null else pathGet(rec, cfg.approverIdField)
	---
	if (hasValue(v)) trim(v as String) else null
}

// Resources assigned to the Milestone (child query result, or a plain list): their Paylocity ids as text, distinct, sorted so the hash is stable
fun assignmentRecords(rec, cfg) = do {
	var v = if (blank(cfg.assignmentRelationship)) null else rec[cfg.assignmentRelationship]
	---
	if (v is Object) (v.records default []) else if (v is Array) v else []
}
fun filterTermIds(rec, cfg) =
	if ((cfg.filterTerms1Enabled default false) != true) []
	else (((((assignmentRecords(rec, cfg) map ((a) -> pathGet(a, cfg.assignmentPersonIdField))) filter hasValue($)) map trim($ as String)) filter (not isEmpty($))) distinctBy $) orderBy $

// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (gap fixes, 2026-12-14)
// Assignments of the Milestone (in the configured statuses) whose resource has no id: they cannot be in filterTerms1. Counted so the allocation says so (RESOURCE_ID_MISSING), never silent.
fun resourcesWithoutId(rec, cfg) =
	if ((cfg.filterTerms1Enabled default false) != true) 0
	else sizeOf(assignmentRecords(rec, cfg) filter ((a) -> do {
		var v = pathGet(a, cfg.assignmentPersonIdField)
		---
		(not hasValue(v)) or isEmpty(trim(v as String))
	}))

// The date a close carries: Milestone Actual Date, else the project End Date. Blank = the run time is used, and then the hash is taken without closedDate (see AllocationLifecycle::decide).
fun closedDateSource(rec, cfg) = mf(rec, cfg, cfg.milestoneCloseDateField, cfg.closeDateField)
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (gap fixes, 2026-12-14)

// udaPersons: the approver (confirmed 2026-12-11). Without approverIdField the older project-level person fields are used.
fun personList(rec, cfg) =
	if (not ((cfg.personsEnabled default false) == true)) []
	else if (not blank(cfg.approverIdField)) do {
		var id = approverId(rec, cfg)
		var name = if (blank(cfg.approverNameField)) null else pathGet(rec, cfg.approverNameField)
		---
		if (id == null) [] else [{ name: (name default id) as String, personUniqueId: id }]
	}
	else if (not blank(cfg.personIdField) and not blank(pf(rec, cfg, cfg.personIdField)))
		[{ name: (pf(rec, cfg, cfg.personNameField) default pf(rec, cfg, cfg.personIdField)) as String, personUniqueId: pf(rec, cfg, cfg.personIdField) as String }]
	else []

// Every person this record needs in Emburse: approver and assigned resources (synced before the allocation)
fun personsNeeded(rec, cfg) = ((personList(rec, cfg) map ((p) -> p.personUniqueId)) ++ filterTermIds(rec, cfg)) distinctBy $
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)

// The body sent to POST /v3/allocations (one element). Fixed key order, so the hash is stable.
fun toAllocation(rec, cfg, closed: Boolean, runNow) = do {
	var number = keyOf(rec, cfg)
	var client = clientNumberOf(rec, cfg)
	var clientName = pf(rec, cfg, cfg.clientNameField)
	var currency = pf(rec, cfg, cfg.currencyField)
	var udas = udaList(rec, cfg)
	var persons = personList(rec, cfg)
	var terms = filterTermIds(rec, cfg) // CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons, revenue milestones, type, 2026-12-11)
	var obj = {
		allocationNumber: number,
		allocationName: nameOf(rec, cfg),
		clientNumber: client,
		clientName: clientName,
		parentClientNumber: "",
		"type": typeCodeOf(rec, cfg),
		routeIndependent: true,
		locale: "en",
		currency: currency,
		(closedDate: closedDateText(mf(rec, cfg, cfg.milestoneCloseDateField, cfg.closeDateField), cfg, runNow)) if closed,
		(filterTerms1: terms) if (not isEmpty(terms)),
		(udaPersons: persons) if (not isEmpty(persons)),
		(udas: udas) if (not isEmpty(udas))
	}
	---
	obj filterObject ((v, k) -> (v != null) and (not ((v is String) and (isEmpty(v)) and ((k as String) != "parentClientNumber"))))
}

// The id Emburse returns for this allocation in the bulk response: <allocationNumber>_<clientNumber>
fun allocationId(alloc) = (alloc.allocationNumber default "") ++ "_" ++ (alloc.clientNumber default "")

fun hashOf(alloc) = toHex(Crypto::hashWith(write(alloc, "application/json", { indent: false }) as Binary, "SHA-256"))
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed
