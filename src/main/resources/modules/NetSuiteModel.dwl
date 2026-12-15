%dw 2.0
import modules::CertiniaModel
/**
 * Canonical <-> NetSuite SuiteTalk REST mapping (sys-netsuite-api.oas.yaml, x-netsuite-field).
 * props: { customForm: { INVOICE, CREDIT_NOTE }, formBySubsidiary, headerBySubsidiary, location, class, taxCode, lineExternalId,
 *          shipToEnabled, lineShipAddr1, lineShipAddr2, lineShipCity, lineShipState, lineShipZip, lineShipCountry,
 *          linePurchaseOrder, poFallbackToHeader, lineProject, headerProject, headerOpportunity, headerOpportunityName, headerBillingEvent,
 *          lineOpportunityProduct, lineBillingEventItem, lineMilestone, lineAvalaraItem, lineAvalaraUdf1, currency: { USD, GBP, EUR } }
 * The line* names are NetSuite custom column ids; a blank name means the column is not sent (it may not exist in an account).
 */
fun recordType(kind) = if (kind == "INVOICE") "invoice" else "creditMemo"
fun idRef(v) = if (v != null and v != "") { id: v } else null
fun extRef(v) = if (v != null) { externalId: v } else null
// { (name): value } unless the configured field name is blank
fun opt(name, v) = if (isEmpty(name)) {} else { (name): v }
// Invoice form: the subsidiary map first ("INVOICE:GBP" before "INVOICE"), else the environment default
fun formFor(d, kind, props) = do {
	var sub = props.formBySubsidiary[(d.subsidiary default "") as String] default {}
	---
	sub[kind ++ ":" ++ (d.currency default "")] default sub[kind] default props.customForm[kind]
}

// Header reference fields some invoice forms require (Controls form 132: End User, Order Type). "@customer" = the invoice customer.
fun headerExtras(d, kind, props) = if (kind != "INVOICE") {} else do {
	var m = props.headerBySubsidiary[(d.subsidiary default "") as String] default {}
	---
	m mapObject ((v, k) -> { (k): idRef(if (v == "@customer") d.customerNetsuiteId else v) })
}

// Line ship-to columns (docs/ship-to-address-design.md): the whole address or nothing, because NetSuite fills any missing part
// from the customer's default shipping address. Line 2 is sent only when there is one (an empty value does not clear the default's).
fun shipToCols(a, props) = if (props.shipToEnabled == true and CertiniaModel::shipToComplete(a))
	opt(props.lineShipAddr1, a.line1)
	++ (if (a.line2 != null) opt(props.lineShipAddr2, a.line2) else {})
	++ opt(props.lineShipCity, a.city)
	++ opt(props.lineShipState, a.state)
	++ opt(props.lineShipZip, a.postalCode)
	++ opt(props.lineShipCountry, a.country)
else {}

fun toLine(l, d, props) = {
	item: if (l.netsuiteItemId != null and l.netsuiteItemId != "") idRef(l.netsuiteItemId) else extRef(l.productId),   // netsuiteItemId is resolved in sys-netsuite-upsert (modules/ItemResolver.dwl)
	description: l.description,
	quantity: l.quantity,
	rate: l.rate,
	amount: l.amount,
	price: { id: "-1" },                              // Custom price level, so our rate is kept (as on invoice 4478044)
	class: idRef(l.class default props.class),
	location: idRef(l.location default props.location),
	department: idRef(l.department),
	taxCode: idRef(l.taxCode default props.taxCode)
}
++ opt(props.lineAvalaraItem, l.avalaraItemName default l.productName)
++ opt(props.lineAvalaraUdf1, l.avalaraCustomMapping default d.excludeFromTax)   // line-level Avalara UDF1: the line's Avalara Custom Mapping, else the project's exclude-from-tax flag
++ opt(props.linePurchaseOrder, l.purchaseOrder default (if (props.poFallbackToHeader == true) d.purchaseOrderNumber else null))
++ opt(props.lineProject, l.projectNetsuiteId)
++ opt(props.lineOpportunityProduct, l.opportunityProductId)
++ opt(props.lineBillingEventItem, l.billingEventItemNumber)   // Certinia billing event item number as text; blank = not sent
++ opt(props.lineMilestone, l.milestoneName)                   // Certinia milestone name as text; blank = not sent
++ opt(props.lineExternalId, l.externalLineId)
++ shipToCols(l.shipToAddress, props)

fun toNetSuite(d, kind, props) = {
	customForm: idRef(d.customForm default formFor(d, kind, props)),
	tranId: d.documentNumber,
	entity: idRef(d.customerNetsuiteId),                // resolved from custentity_oa_sfa_id (Salesforce Account Id); NetSuite customer external ids are not Salesforce ids
	subsidiary: idRef(d.subsidiary),
	currency: idRef(props.currency[d.currency]),
	exchangeRate: d.exchangeRate,
	tranDate: d.tranDate,
	dueDate: d.dueDate,
	otherRefNum: d.purchaseOrderNumber,
	startDate: d.billingPeriodStart,
	endDate: d.billingPeriodEnd,
	custbody_ava_disable_tax_calculation: d.disableTaxCalculation,
	custbody_cfs_customer_contract_nbr: d.customerContractNumber,
	custbody_cfs_cust_invoice_recipient: d.customerInvoiceRecipients,
	memo: d.memo,
	terms: if (d.terms != null) { refName: d.terms } else null,
	job: if (props.headerProject == true and d.projectNetsuiteId != null) idRef(d.projectNetsuiteId) else extRef(d.projectExternalId),
	createdFrom: if (kind == "CREDIT_NOTE") extRef(d.appliesToInvoiceExternalId) else null,
	item: { items: d.lines map toLine($, d, props) }
}
++ headerExtras(d, kind, props)
++ opt(props.serviceOrder, d.serviceOrderNumber)     // body field differs by account; blank = not sent
++ opt(props.headerOpportunity, d.opportunityId)     // Salesforce Opportunity Id as text; blank = not sent
++ opt(props.headerOpportunityName, d.opportunityName)   // Opportunity name as text; blank = not sent
++ opt(props.headerBillingEvent, d.billingEventNumber)   // Certinia billing event number as text; blank = not sent

/**
 * NetSuite project (job) body from the canonical job input (dwl/pj-job-input.dwl). The customer is the job's `parent`.
 * props adds: jobCustomForm, jobLegacyIdField (OpenAir id, custentity_cfs_oaid), jobCustomerPoField, currency. Blank field name = not sent.
 * Time and expense entry stay open to everyone (limitTimeToAssignees false, as on the SPP jobs; the form default is true).
 * custentity_oa_export_to_openair is left at its default (false), so a created job is not pushed to SuiteProjects Pro.
 */
fun toJob(j, props) = {
	companyName: j.name,
	parent: idRef(j.customerNetsuiteId),
	subsidiary: idRef(j.subsidiary),
	currency: idRef(props.currency[j.currency default ""]),
	customForm: idRef(props.jobCustomForm),
	startDate: j.startDate,
	projectedEndDate: j.endDate,
	entityStatus: idRef(j.statusId),
	limitTimeToAssignees: false
}
++ opt(props.jobLegacyIdField, j.legacyId)
++ opt(props.jobCustomerPoField, j.customerPo)

fun num(v) = if (v == null) null else (v as Number)

fun toCanonical(r, props) = {
	netsuiteId: r.id,
	tranId: r.tranId,
	externalId: r.externalId,
	status: r.status.id default r.status,
	tranDate: r.tranDate,
	postingPeriod: r.postingPeriod.refName default r.postingPeriod,
	netTotal: num(r.subtotal),
	taxTotal: num(r.taxTotal),
	total: num(r.total),
	amountPaid: num(r.amountPaid),
	amountRemaining: num(r.amountRemaining),
	tax: {
		avalaraStatus: r.custbody_avalara_status.refName default r.custbody_avalara_status,
		lines: (r.item.items default []) map {
			externalLineId: if (isEmpty(props.lineExternalId)) null else $[props.lineExternalId],
			taxAmount: num($.custcol_ava_taxamount default $.tax1Amt)
		}
	}
}
