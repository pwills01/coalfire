%dw 2.0
/**
 * Salesforce Account (the Certinia customer) to NetSuite customer. Used when a project needs a NetSuite customer that does not exist
 * yet (netsuite.customer.autoCreate). See docs/project-sync-design.md section 10.
 * props (certinia): accountEmailField, accountStateField, accountCountryField, accountIndustryField, accountTermsField,
 *   accountOpenAirIdField, accountQbIdField. A blank field name means the field is not read.
 * props (netsuite, from dwl/netsuite-props.dwl): customer.* (form, category, terms, termIds, entityStatus, sfaIdField, industryField,
 *   industryMaxLength, qbExternalIdField, openAirIdField, phoneField, openAirExportField), currency.
 * The extra custentity fields are the ones SuiteProjects Pro (SPP) filled on customers it synced; a blank name sends nothing.
 */
import modules::CertiniaModel
import modules::NetSuiteModel

fun fields(props) = CertiniaModel::nonBlank([
	"Id", "Name", "BillingStreet", "BillingCity", "BillingPostalCode", "Phone",
	props.accountStateField, props.accountCountryField, props.accountEmailField,
	props.accountIndustryField, props.accountTermsField, props.accountOpenAirIdField, props.accountQbIdField
]) distinctBy $

fun field(r, name) = if ((name default "") == "") null else CertiniaModel::str(r[name])

// The billing street is one textarea: its first line is address 1, the other lines joined with a space are address 2
fun streetRows(r) = ((CertiniaModel::str(r.BillingStreet) default "") splitBy /\r?\n/) map ((x) -> trim(x)) filter ((x) -> x != "")

fun toCanonical(r, props) = {
	accountId: r.Id,
	name: CertiniaModel::str(r.Name),
	street: streetRows(r)[0],
	street2: if (sizeOf(streetRows(r)) > 1) (streetRows(r)[1 to -1] joinBy " ") else null,
	industry: field(r, props.accountIndustryField),
	terms: field(r, props.accountTermsField),
	openAirId: field(r, props.accountOpenAirIdField),
	qbExternalId: field(r, props.accountQbIdField),
	city: CertiniaModel::str(r.BillingCity),
	state: field(r, props.accountStateField),
	zip: CertiniaModel::str(r.BillingPostalCode),
	country: field(r, props.accountCountryField),
	phone: CertiniaModel::str(r.Phone),
	email: field(r, props.accountEmailField)
}

// Required for a create: the account name and the subsidiary. Returns the list of missing items.
fun missing(c, subsidiary) = [
	(if (isEmpty(c.name default "")) "Account Name" else null),
	(if (isEmpty(subsidiary default "")) "subsidiary (no company mapping and netsuite.customer.defaultSubsidiary is blank)" else null)
] filter ($ != null)

fun hasAddress(c) = not isEmpty([c.street, c.city, c.state, c.zip, c.country] filter (not isEmpty($ default "")))

// NetSuite term id for a Salesforce terms label ("Net 45"), from the property netsuite.customer.termIds ("Net 15=1,Net 30=2,..."). null = no match
fun termId(label, termIds) = do {
	var pairs = ((termIds default "") splitBy ",") map ((x) -> (x splitBy "=") map ((y) -> trim(y))) filter ((x) -> sizeOf(x) == 2)
	var hit = pairs filter ((x) -> lower(x[0]) == lower(trim(label default "")))
	---
	if (isEmpty(label default "")) null else hit[0][1]
}

// SPP stored the industry in a NetSuite text field limited to 25 characters ("Software Products & Servi" on 182 sandbox customers);
// a longer value is rejected over REST, so it is cut the same way. Blank or missing limit = no cut.
fun clip(v, max) = do {
	var n = (max default "") as String
	---
	if (v == null or n == "") v
	else (if (sizeOf(v) <= (n as Number)) v else v[0 to ((n as Number) - 1)])
}

// c = canonical customer input { externalId, name, subsidiary, currency, street, city, state, zip, country, phone, email, accountId }
fun toNetSuite(c, props) = {
	companyName: c.name,
	isPerson: false,
	isInactive: false,
	subsidiary: NetSuiteModel::idRef(c.subsidiary),
	currency: NetSuiteModel::idRef(props.currency[c.currency default ""]),
	customForm: NetSuiteModel::idRef(props.customer.customForm),
	category: NetSuiteModel::idRef(props.customer.category),
	terms: NetSuiteModel::idRef(termId(c.terms, props.customer.termIds) default props.customer.terms),   // the Account's terms, else the default
	entityStatus: NetSuiteModel::idRef(props.customer.entityStatus),
	taxItem: NetSuiteModel::idRef(props.customer.taxItem),
	email: c.email,
	phone: c.phone,
	(addressBook: {
		items: [{
			defaultBilling: true,
			defaultShipping: true,
			label: "Billing",
			addressBookAddress: {
				addr1: c.street,
				addr2: c.street2,
				city: c.city,
				state: c.state,
				zip: c.zip,
				country: NetSuiteModel::idRef(c.country)
			}
		}]
	}) if hasAddress(c)
}
++ NetSuiteModel::opt(props.customer.sfaIdField, c.accountId)
// SPP customer fields: industry (Account Client Industry), QuickBooks external id, OpenAir customer id, phone as a custom field.
// Each is sent only when its NetSuite field name is set and the Salesforce value is present.
++ NetSuiteModel::opt(props.customer.industryField, clip(c.industry, props.customer.industryMaxLength))
++ NetSuiteModel::opt(props.customer.qbExternalIdField, c.qbExternalId)
++ NetSuiteModel::opt(props.customer.openAirIdField, c.openAirId)
++ NetSuiteModel::opt(props.customer.phoneField, c.phone)
// OpenAir is retired: a blank field name sends nothing; otherwise the checkbox is sent as false so NetSuite never pushes the new customer to OpenAir
++ NetSuiteModel::opt(props.customer.openAirExportField, false)

// Same-name check before a create. NetSuite copies the company name into the customer id (autoName), and customers without
// custentity_oa_sfa_id (about a quarter) cannot be found by Account Id, so a customer with the same name is a probable match.
// Exact name, case-insensitive, any subsidiary, inactive ones too. The name is escaped for SuiteQL (single quote doubled).
fun nameQuery(name, sfaIdField) = do {
	var n = (trim(name default "") replace "'" with "''") as String
	var sfa = if (isEmpty(sfaIdField default "")) "id" else sfaIdField
	---
	"SELECT id, companyname, subsidiary, " ++ sfa ++ " AS sfaid FROM customer WHERE LOWER(companyname) = '" ++ lower(n) ++ "' FETCH FIRST 10 ROWS ONLY"
}

fun nameMatches(items) = (items default []) map {
	id: ($.id as String),
	name: $.companyname,
	subsidiary: (($.subsidiary default "") as String),
	accountId: $.sfaid
}

fun nameConflictMessage(accountId, matches) =
	"Not created: " ++ (sizeOf(matches) as String) ++ " NetSuite customer(s) already have the name of Salesforce Account " ++ accountId ++ ": " ++
	((matches map ("NetSuite " ++ $.id ++ (if (isEmpty($.accountId default "")) " (no Account Id)" else (" (carries Account Id " ++ $.accountId ++ ")")))) joinBy ", ") ++
	". Link the customer by setting custentity_oa_sfa_id on it (tools/match-ns-customers.py proposes matches), or rename one of them."
