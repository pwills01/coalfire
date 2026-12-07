%dw 2.0
output application/java
---
{
	syncStatus: Mule::p('certinia.field.syncStatus'),
	lastSyncTime: Mule::p('certinia.field.lastSyncTime'),
	lastError: Mule::p('certinia.field.lastError'),
	avalaraTaxTotal: Mule::p('certinia.field.avalaraTaxTotal'),
	lineTaxAmount: Mule::p('certinia.field.lineTaxAmount'),
	practiceClassField: Mule::p('certinia.field.practiceClassId'),
	lineDimensionPracticeRel: Mule::p('certinia.field.lineDimensionPracticeRel'),
	projectNetsuiteIdField: Mule::p('certinia.field.projectNetsuiteId'),
	projectPoField: Mule::p('certinia.field.projectPurchaseOrder'),
	projectOppProductField: Mule::p('certinia.field.projectOpportunityProductId'),
	projectLegacyIdField: Mule::p('certinia.field.projectLegacyId'),
	projectCustomerPoField: Mule::p('certinia.field.projectCustomerPo'),
	accountEmailField: Mule::p('certinia.field.accountEmail'),
	accountStateField: Mule::p('certinia.field.accountState'),
	accountCountryField: Mule::p('certinia.field.accountCountry'),
	lineAddressPrefix: Mule::p('certinia.field.lineAddressPrefix'),
	pjStages: Mule::p('pj.stages'),
	lineTaxValue: Mule::p('certinia.field.lineTaxValue'),
	lineTaxCode: Mule::p('certinia.field.lineTaxCode'),
	lineTaxHoldFlags: Mule::p('certinia.field.lineTaxHoldFlags'),
	taxCodeId: Mule::p('certinia.taxCodeId'),
	invoiceLines: Mule::p('certinia.relationship.invoiceLines'),
	creditNoteLines: Mule::p('certinia.relationship.creditNoteLines'),
	cnNetsuiteId: Mule::p('certinia.creditNote.field.netsuiteId'),
	cnNetsuiteNumber: Mule::p('certinia.creditNote.field.netsuiteNumber'),
	cnNetsuiteTotal: Mule::p('certinia.creditNote.field.netsuiteTotal')
}
