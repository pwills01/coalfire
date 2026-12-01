%dw 2.0
/**
 * Certinia project (pse__Proj__c) to NetSuite project (job). See docs/project-sync-design.md.
 * props (built by dwl/certinia-props.dwl): projectNetsuiteIdField, projectLegacyIdField, projectOppProductField,
 * projectCustomerPoField, pjStages (comma separated stage names). A blank field name means the field is not read.
 */
import modules::CertiniaModel

fun fields(props) = CertiniaModel::nonBlank([
	"Id", "Name", "pse__Account__c", "pse__Company__c", "pse__Start_Date__c", "pse__End_Date__c", "pse__Stage__c",
	"pse__Is_Billable__c", "pse__Project_ID__c", "CurrencyIsoCode", "Export_To_NetSuite__c",
	props.projectNetsuiteIdField, props.projectLegacyIdField, props.projectOppProductField, props.projectCustomerPoField
]) distinctBy $

/**
 * SOQL for the project list. sel = { ids: [Id], limit: Number }. With ids: exactly those projects. Without: the projects with no
 * NetSuite id that are billable and in one of the pj.stages, or flagged Export_To_NetSuite__c. Returns { soql } or { invalid }.
 */
fun soql(sel, props) = do {
	var ids = (sel.ids default []) filter ($ != "")
	var bad = ids filter (not CertiniaModel::validId($))
	var nsField = props.projectNetsuiteIdField default ""
	var stages = ((props.pjStages default "") splitBy ",") map trim($) filter ($ != "")
	var stageList = (stages map ("'" ++ ($ replace "'" with "") ++ "'")) joinBy ","
	var lim = sel.limit default 25
	var stageCond = if (isEmpty(stages)) "" else (" AND pse__Stage__c IN (" ++ stageList ++ ")")
	var eligible = "(" ++ nsField ++ " = null AND ((pse__Is_Billable__c = true" ++ stageCond ++ ") OR Export_To_NetSuite__c = true))"
	var cond = if (not isEmpty(ids)) ("Id IN (" ++ ((ids map ("'" ++ $ ++ "'")) joinBy ",") ++ ")") else eligible
	---
	if (nsField == "") { invalid: "certinia.field.projectNetsuiteId is not configured" }
	else if (not isEmpty(bad)) { invalid: "Invalid Salesforce Id(s): " ++ (bad joinBy ",") }
	else if (lim < 1 or lim > 100) { invalid: "limit must be between 1 and 100" }
	else { soql: "SELECT " ++ (fields(props) joinBy ", ") ++ " FROM pse__Proj__c WHERE " ++ cond ++ " ORDER BY CreatedDate LIMIT " ++ lim }
}

fun field(r, name) = if ((name default "") == "") null else CertiniaModel::str(r[name])

fun toCanonical(r, props) = {
	id: r.Id,
	name: r.Name,
	projectNumber: r.pse__Project_ID__c,
	accountId: CertiniaModel::str(r.pse__Account__c),
	companyId: CertiniaModel::str(r.pse__Company__c),
	startDate: CertiniaModel::str(r.pse__Start_Date__c),
	endDate: CertiniaModel::str(r.pse__End_Date__c),
	stage: r.pse__Stage__c,
	billable: CertiniaModel::bool(r.pse__Is_Billable__c),
	exportToNetsuite: CertiniaModel::bool(r.Export_To_NetSuite__c),
	currency: r.CurrencyIsoCode,
	netsuiteProjectId: field(r, props.projectNetsuiteIdField),
	legacyProjectId: field(r, props.projectLegacyIdField),
	opportunityProductId: field(r, props.projectOppProductField),
	customerPo: field(r, props.projectCustomerPoField)
}

// SPP names a job "<project name> -<opportunity product id>"; the id is the project number (PR-000091) when there is none.
fun jobName(p) = p.name ++ " -" ++ ((p.opportunityProductId default p.projectNumber) default "")

// status = { completed, inProgress, planned } NetSuite jobstatus ids (1 Closed, 2 In Progress, 4 Pending, 5 Awarded)
fun statusId(stage, status) =
	if (stage == "Completed") status.completed
	else if ((stage == "In Progress") or (stage == "Active")) status.inProgress
	else if (stage == "Planned") status.planned
	else null

// Required for a create: account, name, start date. Returns the list of missing items.
fun missing(p) = [
	(if (p.accountId == null) "Account (pse__Account__c)" else null),
	(if (p.name == null) "Name" else null),
	(if (p.startDate == null) "Start Date" else null)
] filter ($ != null)
