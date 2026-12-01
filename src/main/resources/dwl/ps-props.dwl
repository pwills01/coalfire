%dw 2.0
output application/java
var fp = 'ps.certinia.invoice.field.'
var names = {
	nsId: Mule::p(fp ++ 'nsId'),
	status: Mule::p(fp ++ 'status'),
	outstanding: Mule::p(fp ++ 'outstanding'),
	cash: Mule::p(fp ++ 'cash'),
	credits: Mule::p(fp ++ 'credits'),
	lastDate: Mule::p(fp ++ 'lastDate'),
	lastNumber: Mule::p(fp ++ 'lastNumber')
}
---
{
	object: Mule::p('ps.certinia.invoice.object'),
	f: names,
	// fields read from Certinia: the NetSuite id and the six fields this flow writes
	fieldList: [names.nsId, names.status, names.outstanding, names.cash, names.credits, names.lastDate, names.lastNumber],
	recheckDays: Mule::p('ps.sync.recheckDays'),
	chunkSize: Mule::p('ps.sync.chunkSize') as Number,
	maxInvoices: Mule::p('ps.sync.maxInvoices') as Number,
	// NetSuite status code -> label stored in Certinia, from "A=Open,B=Paid In Full"
	statusLabels: Mule::p('ps.netsuite.statusLabels'),
	paidLabel: Mule::p('ps.netsuite.paidLabel'),
	cashTypes: Mule::p('ps.netsuite.cashTypes') splitBy ",",
	creditTypes: Mule::p('ps.netsuite.creditTypes') splitBy ","
}
