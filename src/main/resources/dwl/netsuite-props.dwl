%dw 2.0
output application/java
---
{
	customForm: {
		INVOICE: Mule::p('netsuite.defaults.customForm.invoice'),
		CREDIT_NOTE: Mule::p('netsuite.defaults.customForm.creditMemo')
	},
	formBySubsidiary: if (Mule::p('netsuite.formBySubsidiary.enabled') == "true") readUrl("classpath://mappings/subsidiary-form.json", "application/json") else {},
	headerBySubsidiary: if (Mule::p('netsuite.formBySubsidiary.enabled') == "true") readUrl("classpath://mappings/subsidiary-header.json", "application/json") else {},
	location: Mule::p('netsuite.defaults.location'),
	class: Mule::p('netsuite.defaults.class'),
	taxCode: Mule::p('netsuite.defaults.taxCode'),
	lineExternalId: Mule::p('netsuite.field.lineExternalId'),
	serviceOrder: Mule::p('netsuite.field.serviceOrder'),
	linePurchaseOrder: Mule::p('netsuite.field.linePurchaseOrder'),
	poFallbackToHeader: Mule::p('netsuite.po.lineFallbackToHeader') == "true",
	lineProject: Mule::p('netsuite.field.lineProject'),
	headerProject: Mule::p('netsuite.project.header') == "true",
	customer: {
		autoCreate: Mule::p('netsuite.customer.autoCreate') == "true",
		defaultSubsidiary: Mule::p('netsuite.customer.defaultSubsidiary'),
		customForm: Mule::p('netsuite.customer.customForm'),
		category: Mule::p('netsuite.customer.category'),
		terms: Mule::p('netsuite.customer.terms'),
		entityStatus: Mule::p('netsuite.customer.entityStatus'),
		taxItem: Mule::p('netsuite.customer.taxItem'),
		openAirExportField: Mule::p('netsuite.customer.openAirExportField'),
		termIds: Mule::p('netsuite.customer.termIds'),
		industryField: Mule::p('netsuite.customer.field.industry'),
		industryMaxLength: Mule::p('netsuite.customer.field.industryMaxLength'),
		qbExternalIdField: Mule::p('netsuite.customer.field.qbExternalId'),
		openAirIdField: Mule::p('netsuite.customer.field.openAirId'),
		phoneField: Mule::p('netsuite.customer.field.phone'),
		sfaIdField: Mule::p('netsuite.field.customerSalesforceId')
	},
	jobCustomForm: Mule::p('netsuite.job.customForm'),
	jobLegacyIdField: Mule::p('netsuite.job.field.legacyId'),
	jobCustomerPoField: Mule::p('netsuite.job.field.customerPo'),
	jobStatus: {
		completed: Mule::p('netsuite.job.status.completed'),
		inProgress: Mule::p('netsuite.job.status.inProgress'),
		planned: Mule::p('netsuite.job.status.planned')
	},
	headerOpportunity: Mule::p('netsuite.field.headerOpportunity'),
	lineOpportunityProduct: Mule::p('netsuite.field.lineOpportunityProduct'),
	headerOpportunityName: Mule::p('netsuite.field.headerOpportunityName'),
	headerBillingEvent: Mule::p('netsuite.field.headerBillingEvent'),
	lineBillingEventItem: Mule::p('netsuite.field.lineBillingEventItem'),
	lineMilestone: Mule::p('netsuite.field.lineMilestone'),
	lineAvalaraItem: Mule::p('netsuite.field.lineAvalaraItem'),
	lineAvalaraUdf1: Mule::p('netsuite.field.lineAvalaraUdf1'),
	shipToEnabled: Mule::p('netsuite.shipTo.enabled') == "true",
	lineShipAddr1: Mule::p('netsuite.field.lineShipAddr1'),
	lineShipAddr2: Mule::p('netsuite.field.lineShipAddr2'),
	lineShipCity: Mule::p('netsuite.field.lineShipCity'),
	lineShipState: Mule::p('netsuite.field.lineShipState'),
	lineShipZip: Mule::p('netsuite.field.lineShipZip'),
	lineShipCountry: Mule::p('netsuite.field.lineShipCountry'),
	currency: {
		USD: Mule::p('netsuite.currency.USD'),
		GBP: Mule::p('netsuite.currency.GBP'),
		EUR: Mule::p('netsuite.currency.EUR')
	}
}
