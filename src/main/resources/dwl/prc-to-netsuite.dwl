%dw 2.0
output application/java
var d = vars.doc
// Header project: the document's own Project__c NetSuite id first, else the one NetSuite project id shared by every line
// (a merged invoice can span projects, so the header may be empty while each line carries its own)
var projectIds = (d.lines map $.projectNetsuiteId) distinctBy $
---
{
	documentNumber: d.documentNumber,
	customerExternalId: d.account.id,
	customerNetsuiteId: vars.customer.netsuiteCustomerId,
	subsidiary: vars.subsidiaryId,
	currency: d.currency,
	exchangeRate: d.exchangeRate,
	tranDate: d.documentDate as String,
	dueDate: d.dueDate as String,
	purchaseOrderNumber: d.purchaseOrderNumber,
	serviceOrderNumber: d.serviceOrderNumber,
	memo: d.description,
	disableTaxCalculation: false,
	excludeFromTax: d.projectExcludedFromTax default false,
	projectNetsuiteId: d.project.netsuiteId default (if (sizeOf(projectIds) == 1) projectIds[0] else null),
	opportunityId: d.opportunityId,
	opportunityName: d.opportunityName,
	billingEventNumber: d.billingEventNumber,
	appliesToInvoiceExternalId: d.linkedInvoiceId,
	totalAmount: d.netAmount,
	lines: d.lines map {
		externalLineId: $.id,
		description: $.description,
		productId: $.productId,
		productName: $.productName,
		productComponent: $.productComponent,
		productCode: $.productCode,
		quantity: $.quantity,
		rate: $.unitPrice,
		amount: $.amount,
		class: $.netsuiteClassId,
		projectNetsuiteId: $.projectNetsuiteId,
		purchaseOrder: $.purchaseOrder,
		opportunityProductId: $.opportunityProductId,
		billingEventItemNumber: $.billingEventItemNumber,
		milestoneName: $.milestoneName,
		shipToAddress: $.shipToAddress
	}
}
