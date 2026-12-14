%dw 2.0
output application/java
// start - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons and person entities, new file, 2026-12-11)
/**
 * The person sync configuration (vars.personCfg), read once per run from the personSync.* properties. Blank = not configured.
 */
fun flag(key: String) = (p(key) default "false") == "true"
fun csv(key: String) = p(key) default ""
---
{
	enabled: flag("personSync.enabled"),
	writeEnabled: flag("personSync.writeEnabled"),
	allowedHostPattern: csv("personSync.allowedHostPattern"),
	batchSize: (csv("personSync.batchSize") as Number),
	queryChunk: (csv("personSync.queryChunk") as Number),
	contactObject: csv("personSync.contactObject"),
	personIdField: csv("personSync.personIdField"),
	firstNameField: csv("personSync.firstNameField"),
	lastNameField: csv("personSync.lastNameField"),
	emailField: csv("personSync.emailField"),
	currencyField: csv("personSync.currencyField"),
	titleField: csv("personSync.titleField"),
	activeField: csv("personSync.activeField"),
	inactiveField: csv("personSync.inactiveField"),
	numberFormat: csv("personSync.numberFormat"),
	defaultMosaic: csv("personSync.defaultMosaic"),
	statusActive: csv("personSync.statusActive"),
	statusInactive: csv("personSync.statusInactive"),
	vatLocationCurrency: csv("personSync.vatLocationCurrency"),
	vatLocation: csv("personSync.vatLocation"),
	maxUsernameLength: csv("personSync.maxUsernameLength"),
	maxTitleLength: csv("personSync.maxTitleLength"),
	inactiveWithoutPrior: csv("personSync.inactiveWithoutPrior"),
	entityRoleName: csv("personSync.entityRoleName"),
	entityTypeSubsidiary: csv("personSync.entityTypeSubsidiary"),
	entityTypeCost: csv("personSync.entityTypeCost"),
	entityTypePractice: csv("personSync.entityTypePractice"),
	subsidiaryByCurrency: csv("personSync.subsidiaryByCurrency"),
	practiceCodeField: csv("personSync.practiceCodeField"),
	costCodeField: csv("personSync.costCodeField"),
	matchByEmail: flag("personSync.matchByEmail"),
	reidByPatch: flag("personSync.reidByPatch")
}
// end - CRTN-265/246 - Sudarshan -  Certinia - Emburse Project Feed (persons and person entities, new file, 2026-12-11)
