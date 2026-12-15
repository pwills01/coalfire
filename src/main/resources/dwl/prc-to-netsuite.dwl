%dw 2.0
output application/java
var d = vars.doc
// Header project (modules/CertiniaModel documentProject): the one project all lines share, none when the lines span several projects
// (a combined invoice: the header stays blank, each line carries its own), the header Project__c when no line has a project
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
	projectNetsuiteId: d.project.netsuiteId,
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
		avalaraCustomMapping: $.avalaraCustomMapping,
		shipToAddress: $.shipToAddress
	}
}
