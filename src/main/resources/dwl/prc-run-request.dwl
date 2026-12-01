%dw 2.0
output application/java
var b = payload default {}
var ids = b.documentIds default []
var triggers = ["APPROVAL", "FALLBACK", "MANUAL"]
var types = ["INVOICE", "CREDIT_NOTE", "ALL"]
fun invalid() =
	if (not (triggers contains b.trigger)) "trigger must be one of APPROVAL, FALLBACK, MANUAL"
	else if (not (types contains b.documentType)) "documentType must be one of INVOICE, CREDIT_NOTE, ALL"
	else if ((not isEmpty(ids)) and b.documentType == "ALL") "documentType ALL is valid for sweeps only (omit documentIds)"
	else if (sizeOf(ids) > 200) "documentIds is limited to 200"
	else if (b.maxDocuments != null and (b.maxDocuments < 1 or b.maxDocuments > 200)) "maxDocuments must be between 1 and 200"
	else if (isEmpty(ids) and isEmpty(Mule::p('certinia.field.syncStatus'))) "A sweep needs certinia.field.syncStatus configured (the sync status field is an x-gap in the Certinia org). Send documentIds instead."
	else null
---
{
	trigger: b.trigger,
	documentType: b.documentType,
	documentIds: ids,
	maxDocuments: b.maxDocuments default (Mule::p('prc.maxDocumentsDefault') as Number),
	dryRun: b.dryRun default false,
	invalid: invalid()
}
