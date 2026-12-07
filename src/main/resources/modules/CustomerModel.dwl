%dw 2.0
/**
 * Salesforce Account (the Certinia customer) to NetSuite customer. Used when a project needs a NetSuite customer that does not exist
 * yet (netsuite.customer.autoCreate). See docs/project-sync-design.md section 10.
 * props (certinia): accountEmailField, accountStateField, accountCountryField. A blank field name means the field is not read.
 * props (netsuite, from dwl/netsuite-props.dwl): customer.* (form, category, terms, entityStatus, sfaIdField), currency.
 */
import modules::CertiniaModel
import modules::NetSuiteModel

fun fields(props) = CertiniaModel::nonBlank([
	"Id", "Name", "BillingStreet", "BillingCity", "BillingPostalCode", "Phone",
	props.accountStateField, props.accountCountryField, props.accountEmailField
]) distinctBy $

fun field(r, name) = if ((name default "") == "") null else CertiniaModel::str(r[name])

fun toCanonical(r, props) = {
	accountId: r.Id,
	name: CertiniaModel::str(r.Name),
	street: CertiniaModel::str(r.BillingStreet),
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

// c = canonical customer input { externalId, name, subsidiary, currency, street, city, state, zip, country, phone, email, accountId }
fun toNetSuite(c, props) = {
	companyName: c.name,
	isPerson: false,
	isInactive: false,
	subsidiary: NetSuiteModel::idRef(c.subsidiary),
	currency: NetSuiteModel::idRef(props.currency[c.currency default ""]),
	customForm: NetSuiteModel::idRef(props.customer.customForm),
	category: NetSuiteModel::idRef(props.customer.category),
	terms: NetSuiteModel::idRef(props.customer.terms),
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
				city: c.city,
				state: c.state,
				zip: c.zip,
				country: NetSuiteModel::idRef(c.country)
			}
		}]
	}) if hasAddress(c)
}
++ NetSuiteModel::opt(props.customer.sfaIdField, c.accountId)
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
