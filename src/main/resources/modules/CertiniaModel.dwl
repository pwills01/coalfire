%dw 2.0
/**
 * Certinia (Salesforce) model for Sales Invoices (c2g__codaInvoice__c) and
 * Sales Credit Notes (c2g__codaCreditNote__c). Field names follow the x-certinia-field
 * annotations in sys-certinia-api.oas.yaml. Anything configurable is passed in as `props`
 * (built by the calling script from Mule properties), because modules cannot call Mule::p.
 *
 * props: { syncStatus, lastSyncTime, lastError, avalaraTaxTotal, lineTaxAmount,
 *          invoiceLines, creditNoteLines, cnNetsuiteId, cnNetsuiteNumber, cnNetsuiteTotal,
 *          practiceClassField, projectNetsuiteIdField, projectPoField, projectOppProductField, lineDimensionPracticeRel }
 * lineDimensionPracticeRel = relationship from the line to the Practice behind its Dimension 2 (staging: c2g__Dimension2__r.ffpsai__Practice__r);
 * blank = the line dimension is not read and the class comes from the project Practice only.
 * The last four are API names on pse__Practice__c / pse__Proj__c; blank = not queried (the Certinia team creates them).
 */
fun isInvoice(kind) = kind == "INVOICE"
fun object(kind) = if (isInvoice(kind)) "c2g__codaInvoice__c" else "c2g__codaCreditNote__c"
fun lineObject(kind) = if (isInvoice(kind)) "c2g__codaInvoiceLineItem__c" else "c2g__codaCreditNoteLineItem__c"
fun lineRel(kind, props) = if (isInvoice(kind)) props.invoiceLines else props.creditNoteLines

fun nsId(kind, props) = if (isInvoice(kind)) "NetSuite_Sales_Invoice_ID__c" else props.cnNetsuiteId
fun nsNumber(kind, props) = if (isInvoice(kind)) "NetSuite_Sales_Invoice_Number__c" else props.cnNetsuiteNumber
fun nsTotal(kind, props) = if (isInvoice(kind)) "NetSuite_Invoice_Total__c" else props.cnNetsuiteTotal

fun nonBlank(a) = a filter ($ != null and $ != "")

fun headerFields(kind, props) = nonBlank(
	if (isInvoice(kind))
		["Id", "Name", "Certinia_Sales_Invoice_Approved__c", "c2g__InvoiceStatus__c", "c2g__InvoiceType__c",
		 "c2g__OwnerCompany__c", "c2g__Account__c", "c2g__AccountName__c", "CurrencyIsoCode", "c2g__InvoiceRate__c",
		 "c2g__InvoiceDate__c", "c2g__DueDate__c", "Purchase_Order_Number__c", "Service_Order_Number__c",
		 "c2g__CustomerReference__c", "c2g__ConsolidatedInvoice__c", "ffpsai__BillingEvent__c", "c2g__InvoiceDescription__c",
		 "c2g__NetTotal__c", "c2g__TaxTotal__c", "c2g__InvoiceTotal__c", "c2g__OutstandingValue__c",
		 "c2g__SalesTaxStatus__c", "c2g__SalesTaxDocumentCode__c",
		 "Project__c", "Project__r.Name", "c2g__Opportunity__c", "c2g__Opportunity__r.Name", "ffpsai__BillingEvent__r.Name",
		 "NetSuite_Sales_Invoice_ID__c", "NetSuite_Sales_Invoice_Number__c", "NetSuite_Invoice_Total__c",
		 "Certinia_vs_NetSuite_Sales_Invoice_Total__c"]
	else
		["Id", "Name", "c2g__CreditNoteStatus__c", "c2g__OwnerCompany__c", "c2g__Account__c", "c2g__AccountName__c",
		 "CurrencyIsoCode", "c2g__CreditNoteRate__c", "c2g__CreditNoteDate__c", "c2g__DueDate__c",
		 "c2g__CustomerReference__c", "c2g__Invoice__c", "ffpsai__BillingEvent__c", "c2g__CreditNoteDescription__c",
		 "c2g__NetTotal__c", "c2g__TaxTotal__c", "c2g__CreditNoteTotal__c", "c2g__OutstandingValue__c",
		 "c2g__SalesTaxStatus__c", "c2g__SalesTaxDocumentCode__c",
		 "Project__c", "Project__r.Name", "c2g__Opportunity__c", "c2g__Opportunity__r.Name", "ffpsai__BillingEvent__r.Name",
		 props.cnNetsuiteId, props.cnNetsuiteNumber, props.cnNetsuiteTotal]
) ++ nonBlank([props.syncStatus, props.lastSyncTime, props.lastError,
	if ((props.projectNetsuiteIdField default "") != "") "Project__r." ++ props.projectNetsuiteIdField else null])

// A line reaches its Project through the billing event item (credit note lines fall back to the invoice line they credit).
// Invoice line: ffpsai__BillingEventItem__r.pse__Project__r. Credit note line: the same, else
// ffpsai__SalesInvoiceLineItem__r.ffpsai__BillingEventItem__r.pse__Project__r. Practice is pse__Project__r.pse__Practice__r.
fun projectBases(kind) = if (isInvoice(kind)) ["ffpsai__BillingEventItem__r."]
	else ["ffpsai__BillingEventItem__r.", "ffpsai__SalesInvoiceLineItem__r.ffpsai__BillingEventItem__r."]

fun projectPaths(base, props) = nonBlank([
	base ++ "pse__Project__c",
	base ++ "pse__Project__r.Name",
	base ++ "pse__Project__r.pse__Practice__c",
	if ((props.projectNetsuiteIdField default "") != "") base ++ "pse__Project__r." ++ props.projectNetsuiteIdField else null,
	if ((props.projectPoField default "") != "") base ++ "pse__Project__r." ++ props.projectPoField else null,
	if ((props.projectOppProductField default "") != "") base ++ "pse__Project__r." ++ props.projectOppProductField else null,
	if ((props.practiceClassField default "") != "") base ++ "pse__Project__r.pse__Practice__r." ++ props.practiceClassField else null
])

// Ship-to address parts on the line (docs/ship-to-address-design.md). Invoice lines carry them; a credit note line reads the
// invoice line it credits. Blank certinia.field.lineAddressPrefix = not queried and not sent.
fun addressParts() = ["Street__s", "City__s", "StateCode__s", "PostalCode__s", "CountryCode__s"]
fun addressPaths(kind, props) = if ((props.lineAddressPrefix default "") == "") []
	else addressParts() map ((if (isInvoice(kind)) "" else "ffpsai__SalesInvoiceLineItem__r.") ++ props.lineAddressPrefix ++ $)

// Billing event item number, the milestone name, and the milestone's opportunity product (the 00k id), read from the same
// billing event item the project comes through (credit note lines fall back to the invoice line they credit).
fun billingPaths(base) = [base ++ "Name", base ++ "pse__Milestone__r.Name", base ++ "pse__Milestone__r.pse__Opportunity_Product__c"]

// The Practice behind the line's own Dimension 2 (Certinia PSA sets Dimension 2 = Practice). Credit note lines fall back to the
// credited invoice line's dimension. Blank certinia.field.lineDimensionPracticeRel = not read.
fun dimensionBases(kind) = if (isInvoice(kind)) [""] else ["", "ffpsai__SalesInvoiceLineItem__r."]
fun dimensionPaths(kind, props) =
	if (((props.lineDimensionPracticeRel default "") == "") or ((props.practiceClassField default "") == "")) []
	else dimensionBases(kind) map ((b) -> b ++ props.lineDimensionPracticeRel ++ "." ++ props.practiceClassField)

// The line's Avalara Custom Mapping (picklist, for example "Washington Tax Exclusion"), sent to the NetSuite line column
// custcol_ava_udf1. Only the invoice line has the field; a credit note line reads the invoice line it credits.
// Blank certinia.field.lineAvalaraCustomMapping = not read, so the project's exclude-from-tax flag is the only value sent.
fun avalaraPaths(kind, props) = if ((props.lineAvalaraMappingField default "") == "") []
	else [(if (isInvoice(kind)) "" else "ffpsai__SalesInvoiceLineItem__r.") ++ props.lineAvalaraMappingField]
fun avalaraMappingOf(l, kind, props) = do {
	var f = props.lineAvalaraMappingField default ""
	var src = if (isInvoice(kind)) l else l.ffpsai__SalesInvoiceLineItem__r
	---
	if (f == "") null else str(src[f])
}

fun lineFields(kind, props) = nonBlank(
	["Id", "c2g__ExternalId__c", "c2g__LineNumber__c", "c2g__LineDescription__c", "c2g__Product__c",
	 "c2g__ProductReference__c", "c2g__ProductCode__c", "c2g__Quantity__c", "c2g__UnitPrice__c",
	 "c2g__NetValue__c", "c2g__TaxValueTotal__c", "c2g__TaxRateTotal__c", "c2g__Product__r.Offering_Component__c",
	 "ffpsai__BillingEventItem__c"]
	++ (if (isInvoice(kind)) ["c2g__OpportunityProduct__c"] else [])
	++ flatten(projectBases(kind) map projectPaths($, props))
	++ flatten(projectBases(kind) map billingPaths($))
	++ dimensionPaths(kind, props)
	++ addressPaths(kind, props)
	++ avalaraPaths(kind, props)
	++ [props.lineTaxAmount]
)

fun validId(s) = s matches /^[a-zA-Z0-9]{15,18}$/

/**
 * Builds the SOQL for list/get. Returns { soql } or { invalid } (caller raises 400).
 * q = query params: approved, syncStatus, ids, limit
 */
fun soql(kind, q, id, props) = do {
	var ids = if (id != null) [id] else ((q.ids default "") splitBy ",") map trim($) filter ($ != "")
	var badIds = ids filter (not validId($))
	var limit = (q.limit as Number default 50)
	var syncField = props.syncStatus default ""
	var conds = nonBlank([
		if (not isEmpty(ids)) "Id IN (" ++ (ids map ("'" ++ $ ++ "'") joinBy ",") ++ ")" else null,
		if (isInvoice(kind) and q.approved != null) "Certinia_Sales_Invoice_Approved__c = " ++ (if (lower(q.approved) == "true") "true" else "false") else null,
		if (syncField != "" and q.syncStatus == "NOT_ACKNOWLEDGED") "(" ++ syncField ++ " != 'ACKNOWLEDGED' OR " ++ syncField ++ " = null)" else null,
		if (syncField != "" and (q.syncStatus default "") != "" and q.syncStatus != "NOT_ACKNOWLEDGED") syncField ++ " = '" ++ (q.syncStatus replace /[^A-Z_]/ with "") ++ "'" else null
	])
	---
	if (not isEmpty(badIds)) { invalid: "Invalid Salesforce Id(s): " ++ (badIds joinBy ",") }
	else if (limit < 1 or limit > 200) { invalid: "limit must be between 1 and 200" }
	else {
		soql: "SELECT " ++ (headerFields(kind, props) joinBy ", ")
			++ ", (SELECT " ++ (lineFields(kind, props) joinBy ", ") ++ " FROM " ++ lineRel(kind, props) ++ " ORDER BY c2g__LineNumber__c)"
			++ " FROM " ++ object(kind)
			++ (if (not isEmpty(conds)) " WHERE " ++ (conds joinBy " AND ") else "")
			++ " ORDER BY CreatedDate"
			++ " LIMIT " ++ limit
	}
}

// The Salesforce connector returns field values as text ("2800.0", "true"); the contract wants numbers and booleans.
fun num(v) = if (v == null or v == "") null else (v as Number)
fun bool(v) = if (v == null or v == "") null else (v as Boolean)

fun childRecords(r, rel) = do {
	var c = r[rel]
	---
	if (c == null) [] else if (c is Array) c else (c.records default [])
}

// Nested relationship values, null when any hop is missing
fun hop(o, keys) = keys reduce ((k, acc = o) -> acc[k])

// The Project for a line: { id, rec } from the first base path that resolves to one, else null
fun projectOf(l, kind) = do {
	var hits = projectBases(kind) map (b) -> do {
		var keys = (b splitBy ".") filter ($ != "")
		---
		{ id: hop(l, keys ++ ["pse__Project__c"]), rec: hop(l, keys ++ ["pse__Project__r"]) }
	}
	---
	(hits filter ($.id != null))[0]
}

// NetSuite class id from the line's own Dimension 2 Practice, else null (the caller falls back to the project Practice)
fun dimensionClassOf(l, kind, props) = do {
	var rel = props.lineDimensionPracticeRel default ""
	var field = props.practiceClassField default ""
	---
	if ((rel == "") or (field == "")) null
	else ((dimensionBases(kind) map ((b) -> str(hop(l, ((b ++ rel ++ "." ++ field) splitBy ".") filter ($ != ""))))) filter ($ != null))[0]
}

// Billing event item number, milestone name and milestone opportunity product for a line: first base path that has a value
fun milestoneOf(l, kind) = do {
	var hits = projectBases(kind) map ((b) -> do {
		var keys = (b splitBy ".") filter ($ != "")
		---
		{
			beiNumber: str(hop(l, keys ++ ["Name"])),
			name: str(hop(l, keys ++ ["pse__Milestone__r", "Name"])),
			oppProduct: str(hop(l, keys ++ ["pse__Milestone__r", "pse__Opportunity_Product__c"]))
		}
	})
	---
	{
		beiNumber: ((hits map ((h) -> h.beiNumber)) filter ($ != null))[0],
		name: ((hits map ((h) -> h.name)) filter ($ != null))[0],
		oppProduct: ((hits map ((h) -> h.oppProduct)) filter ($ != null))[0]
	}
}

fun str(v) = do {
	var t = if (v == null) "" else trim(v as String)
	---
	if (t == "") null else t
}

// US state and territory codes: a missing country is taken as US only for these
var usStates = "AL,AK,AZ,AR,CA,CO,CT,DE,DC,FL,GA,HI,ID,IL,IN,IA,KS,KY,LA,ME,MD,MA,MI,MN,MS,MO,MT,NE,NV,NH,NJ,NM,NY,NC,ND,OH,OK,OR,PA,RI,SC,SD,TN,TX,UT,VT,VA,WA,WV,WI,WY,PR,GU,VI,AS,MP" splitBy ","

/**
 * The line's ship-to: { line1, line2, city, state, postalCode, country }. null = not read (property blank). An object with every
 * part null = the line has no address. The Street textarea's first line is line1, the other lines joined with a space are line2.
 */
fun shipTo(l, kind, props) = do {
	var p = props.lineAddressPrefix default ""
	var src = if (isInvoice(kind)) l else l.ffpsai__SalesInvoiceLineItem__r
	var rows = ((str(src[p ++ "Street__s"]) default "") splitBy /\r?\n/) map trim($) filter ($ != "")
	var state = str(src[p ++ "StateCode__s"])
	var country = str(src[p ++ "CountryCode__s"]) default (if (state != null and (usStates contains upper(state))) "US" else null)
	---
	if (p == "") null
	else {
		line1: rows[0],
		line2: if (sizeOf(rows) > 1) (rows[1 to -1] joinBy " ") else null,
		city: str(src[p ++ "City__s"]),
		state: state,
		postalCode: str(src[p ++ "PostalCode__s"]),
		country: country
	}
}

// Complete = street, city, state, postal code and country all present (NetSuite fills any missing part from the customer
// default, so a partial address is never sent).
fun shipToComplete(a) = a != null and a.line1 != null and a.city != null and a.state != null and a.postalCode != null and a.country != null
fun shipToEmpty(a) = a != null and a.line1 == null and a.city == null and a.state == null and a.postalCode == null

/**
 * Credit note lines are often not linked to the invoice line they credit (ffpsai__SalesInvoiceLineItem__c is empty), so no
 * ship-to address can be read through that link. These two functions find the credited line another way: a second query reads the
 * lines of the credited invoice (creditedLinesSoql) and creditedLineOf matches a credit line to one of them by product and
 * amount (the line number breaks a tie). No unique match = no link (the line then gets the SHIP_TO_MISSING warning).
 * Returns null when no query is needed (invoices, address and Avalara mapping reading off, or every credit line is already linked).
 */
fun unlinkedInvoiceIds(docs, rel) = ((docs default []) filter ((r) -> str(r.c2g__Invoice__c) != null)
	filter ((r) -> not isEmpty(childRecords(r, rel) filter ((l) -> l.ffpsai__SalesInvoiceLineItem__c == null))))
	map str($.c2g__Invoice__c)

fun creditedLinesSoql(kind, docs, props) = do {
	var p = props.lineAddressPrefix default ""
	var av = props.lineAvalaraMappingField default ""
	var ids = unlinkedInvoiceIds(docs, lineRel(kind, props)) filter (validId($)) distinctBy ((i) -> i)
	var cols = nonBlank((if (p == "") [] else (addressParts() map (p ++ $))) ++ [av])   // ship-to parts and the Avalara Custom Mapping, each only when its property is set
	---
	if (isInvoice(kind) or isEmpty(cols) or isEmpty(ids)) null
	else "SELECT Id, c2g__Invoice__c, c2g__LineNumber__c, c2g__Product__c, c2g__NetValue__c, "
		++ (cols joinBy ", ")
		++ " FROM c2g__codaInvoiceLineItem__c WHERE c2g__Invoice__c IN (" ++ (ids map ("'" ++ $ ++ "'") joinBy ",") ++ ")"
}

fun creditedLineOf(l, r, creditedLines) = do {
	var sameInvoice = (creditedLines default []) filter ((c) -> str(c.c2g__Invoice__c) == str(r.c2g__Invoice__c))
	var amount = (c) -> abs(num(c.c2g__NetValue__c) default 0)
	var byProduct = sameInvoice filter ((c) -> str(c.c2g__Product__c) == str(l.c2g__Product__c) and amount(c) == amount(l))
	var byLine = byProduct filter ((c) -> num(c.c2g__LineNumber__c) == num(l.c2g__LineNumber__c))
	---
	if (sizeOf(byProduct) == 1) byProduct[0]
	else if (sizeOf(byLine) == 1) byLine[0]
	else null
}

// The credit line with its missing invoice-line link filled from the matched credited line
fun withCreditedLine(l, r, kind, creditedLines) =
	if (isInvoice(kind) or l.ffpsai__SalesInvoiceLineItem__c != null or str(r.c2g__Invoice__c) == null) l
	else do {
		var hit = creditedLineOf(l, r, creditedLines)
		---
		if (hit == null) l else (l - "ffpsai__SalesInvoiceLineItem__r") ++ { ffpsai__SalesInvoiceLineItem__r: hit }   // the query returns the key with a null value: drop it first or the selector finds the null
	}

fun toLine(l, props, kind) = do {
	var hit = projectOf(l, kind)
	var proj = hit.rec
	var practice = proj.pse__Practice__r
	var ms = milestoneOf(l, kind)
	var dimClass = dimensionClassOf(l, kind, props)
	var projClass = if ((props.practiceClassField default "") == "") null else str(practice[props.practiceClassField])
	---
	{
	id: l.Id,
	externalId: l.c2g__ExternalId__c,
	lineNumber: if (l.c2g__LineNumber__c == null) null else floor(num(l.c2g__LineNumber__c)),
	description: l.c2g__LineDescription__c,
	productId: l.c2g__Product__c,
	productName: l.c2g__ProductReference__c,
	productComponent: l.c2g__Product__r.Offering_Component__c default l."c2g__Product__r.Offering_Component__c",
	productCode: l.c2g__ProductCode__c,
	quantity: num(l.c2g__Quantity__c),
	unitPrice: num(l.c2g__UnitPrice__c),
	amount: num(l.c2g__NetValue__c),
	taxAmount: num(l.c2g__TaxValueTotal__c),
	taxRate: num(l.c2g__TaxRateTotal__c),
	billingEventItemId: l.ffpsai__BillingEventItem__c,
	billingEventItemNumber: ms.beiNumber,
	milestoneName: ms.name,
	projectId: hit.id,
	projectName: proj.Name,
	projectNetsuiteId: if ((props.projectNetsuiteIdField default "") == "") null else str(proj[props.projectNetsuiteIdField]),
	practiceId: proj.pse__Practice__c,
	// class: the line's own Dimension 2 Practice first, else the project's Practice (classSource says which)
	netsuiteClassId: dimClass default projClass,
	classSource: if (dimClass != null) "DIMENSION" else if (projClass != null) "PROJECT_PRACTICE" else null,
	purchaseOrder: if ((props.projectPoField default "") == "") null else str(proj[props.projectPoField]),
	// the line's own opportunity product (invoice lines only), else the one held on its project
	opportunityProductId: str(l.c2g__OpportunityProduct__c) default ms.oppProduct default (if ((props.projectOppProductField default "") == "") null else str(proj[props.projectOppProductField])),
	avalaraCustomMapping: avalaraMappingOf(l, kind, props),
	shipToAddress: shipTo(l, kind, props)
	}
}

// The header Project (invoice and credit note both have Project__c): { id, name, netsuiteId }, null when the header has none
fun headerProject(r, props) =
	if (str(r.Project__c) == null) null
	else {
		id: r.Project__c,
		name: r.Project__r.Name,
		netsuiteId: if ((props.projectNetsuiteIdField default "") == "") null else str(r.Project__r[props.projectNetsuiteIdField])
	}

/**
 * The project that goes on the NetSuite header (story 5, review call 7 Dec 2026): when every line with a project belongs to the same
 * Certinia project, that project; when the lines span several projects (a combined invoice) none, so the header job stays blank and each
 * line keeps its own project; when no line has a project, the header's own Project__c as before.
 * Returns { scope: SINGLE | MULTIPLE | HEADER | NONE, project: { id, name, netsuiteId } or null }.
 */
fun documentProject(r, lines, props) = do {
	var withProject = (lines default []) filter ((l) -> l.projectId != null)
	var ids = (withProject map ((l) -> l.projectId as String)) distinctBy ((i) -> i)
	---
	if (sizeOf(ids) > 1) { scope: "MULTIPLE", project: null }
	else if (sizeOf(ids) == 1) { scope: "SINGLE", project: { id: withProject[0].projectId, name: withProject[0].projectName, netsuiteId: withProject[0].projectNetsuiteId } }
	else do {
		var h = headerProject(r, props)
		---
		{ scope: if (h != null) "HEADER" else "NONE", project: h }
	}
}

fun toCanonical(r, kind, props, creditedLines = []) = do {
	var docLines = childRecords(r, lineRel(kind, props)) map toLine(withCreditedLine($, r, kind, creditedLines), props, kind)
	var docProject = documentProject(r, docLines, props)
	---
	{
	id: r.Id,
	documentType: kind,
	documentNumber: r.Name,
	approved: if (isInvoice(kind)) bool(r.Certinia_Sales_Invoice_Approved__c) else null,
	status: if (isInvoice(kind)) r.c2g__InvoiceStatus__c else r.c2g__CreditNoteStatus__c,
	invoiceType: if (isInvoice(kind)) r.c2g__InvoiceType__c else null,
	syncStatus: if ((props.syncStatus default "") != "") r[props.syncStatus] else null,
	lastSyncTime: if ((props.lastSyncTime default "") != "") r[props.lastSyncTime] else null,
	lastError: if ((props.lastError default "") != "") r[props.lastError] else null,
	netsuiteId: if (nsId(kind, props) != "") r[nsId(kind, props)] else null,
	netsuiteNumber: if (nsNumber(kind, props) != "") r[nsNumber(kind, props)] else null,
	netsuiteTotal: if (nsTotal(kind, props) != "") num(r[nsTotal(kind, props)]) else null,
	totalsMatch: if (isInvoice(kind)) bool(r.Certinia_vs_NetSuite_Sales_Invoice_Total__c) else null,
	company: r.c2g__OwnerCompany__c,
	account: { id: r.c2g__Account__c, name: r.c2g__AccountName__c },
	currency: r.CurrencyIsoCode,
	exchangeRate: num(if (isInvoice(kind)) r.c2g__InvoiceRate__c else r.c2g__CreditNoteRate__c),
	documentDate: if (isInvoice(kind)) r.c2g__InvoiceDate__c else r.c2g__CreditNoteDate__c,
	dueDate: r.c2g__DueDate__c,
	purchaseOrderNumber: r.Purchase_Order_Number__c,
	serviceOrderNumber: r.Service_Order_Number__c,   // invoice only: the credit note has no such field (its Service_Order__c is a read-only formula)
	opportunityId: str(r.c2g__Opportunity__c),
	opportunityName: str(r.c2g__Opportunity__r.Name),
	project: docProject.project,
	projectScope: docProject.scope,
	customerReference: r.c2g__CustomerReference__c,
	description: str(if (isInvoice(kind)) r.c2g__InvoiceDescription__c else r.c2g__CreditNoteDescription__c),   // header description (Text Area 255); sent to NetSuite as the memo
	linkedInvoiceId: if (isInvoice(kind)) null else r.c2g__Invoice__c,
	consolidatedInvoiceId: if (isInvoice(kind)) r.c2g__ConsolidatedInvoice__c else null,
	billingEventId: r.ffpsai__BillingEvent__c,
	billingEventNumber: str(r.ffpsai__BillingEvent__r.Name),
	netAmount: num(r.c2g__NetTotal__c),
	taxAmount: num(r.c2g__TaxTotal__c),
	totalAmount: num(if (isInvoice(kind)) r.c2g__InvoiceTotal__c else r.c2g__CreditNoteTotal__c),
	outstandingAmount: num(r.c2g__OutstandingValue__c),
	taxStatus: r.c2g__SalesTaxStatus__c,
	taxDocumentCode: r.c2g__SalesTaxDocumentCode__c,
	lines: docLines
	}
}
