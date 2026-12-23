%dw 2.0
output application/java
var rateObject = Mule::p('fx.certinia.rate.object')
var ratePrefix = 'fx.certinia.rate.field.'
var curObject = Mule::p('fx.certinia.currency.object')
var curPrefix = 'fx.certinia.currency.field.'
var companyRel = Mule::p('fx.certinia.currency.companyRelationship')
var nameField = Mule::p(curPrefix ++ 'name')
var curCompanyField = Mule::p(curPrefix ++ 'company')
var homeField = Mule::p(curPrefix ++ 'home')
var rateField = Mule::p(ratePrefix ++ 'rate')
var dateField = Mule::p(ratePrefix ++ 'startDate')
var extField = Mule::p(ratePrefix ++ 'externalId')
// companies to sync, "|"-separated because company names contain commas; blank = every company that has accounting currencies
var companiesCfg = Mule::p('fx.sync.companies')
---
{
	companies: if (isEmpty(trim(companiesCfg))) [] else ((companiesCfg splitBy "|") map ((c) -> trim(c)) filter ((c) -> not isEmpty(c))),
	// true: write one company at a time, making it the current Certinia company first (Apex endpoint). false: one upsert for all rows.
	switchCompany: Mule::p('fx.certinia.companySwitch.enabled') == "true",
	switchPath: Mule::p('fx.certinia.companySwitch.path'),
	// NetSuite currency internal id -> ISO code, from "1=USD,2=GBP,4=EUR"
	nsCurrencies: { ((Mule::p('fx.netsuite.currencies') splitBy ",") map ((pair) -> { ((pair splitBy "=")[0]): (pair splitBy "=")[1] })) },
	invert: Mule::p('fx.rate.invert') == "true",
	scale: Mule::p('fx.rate.scale') as Number,
	prefix: Mule::p('fx.externalIdPrefix'),
	lookbackDays: Mule::p('fx.sync.initialLookbackDays') as Number,
	maxRows: Mule::p('fx.sync.maxRows'),
	rateObject: rateObject,
	currencyObject: curObject,
	companyRelationship: companyRel,
	nameField: nameField,
	curCompanyField: curCompanyField,
	homeField: homeField,
	rateField: rateField,
	dateField: dateField,
	externalIdField: extField,
	parentField: Mule::p(ratePrefix ++ 'accountingCurrency'),
	rateCompanyField: Mule::p(ratePrefix ++ 'company'),
	currencyQuery: 'SELECT Id, ' ++ nameField ++ ', ' ++ curCompanyField ++ ', ' ++ companyRel ++ '.Name, ' ++ homeField ++ ' FROM ' ++ curObject
}
