%dw 2.0
output application/java
var cfg = vars.fxProps
// only the companies listed in fx.sync.companies (blank = all)
var rows = (vars.accCurrencies default []) filter ((a) -> isEmpty(cfg.companies) or (cfg.companies contains a[cfg.companyRelationship].Name))
// ISO code -> NetSuite currency id
var codeToNs = { (cfg.nsCurrencies pluck ((code, nsId) -> { (code): nsId as String })) }
fun isHome(a) = (a[cfg.homeField] as String) == "true"
var byCompany = rows groupBy ((r) -> r[cfg.curCompanyField])
---
{
	// what was read, for the response
	seen: rows map ((a) -> { company: a[cfg.companyRelationship].Name, currency: a[cfg.nameField], home: a[cfg.homeField] as String }),
	// One target per non-home accounting currency of a company whose home currency is in the allowed list:
	// the NetSuite pair is (base = the company's home currency, transaction = this currency).
	targets: flatten(byCompany pluck ((accs, companyId) -> do {
		var home = accs filter ((a) -> isHome(a))
		var homeCode = home[0][cfg.nameField]
		---
		if (isEmpty(home) or (codeToNs[homeCode] == null))
			[]
		else
			(accs filter ((a) -> (not isHome(a)) and (codeToNs[a[cfg.nameField]] != null))) map ((a) -> {
				companyId: companyId as String,
				companyName: a[cfg.companyRelationship].Name,
				homeCode: homeCode,
				homeNsId: codeToNs[homeCode],
				currencyCode: a[cfg.nameField],
				nsId: codeToNs[a[cfg.nameField]],
				accountingCurrencyId: a.Id
			})
	})),
	// Allowed currencies a company has no accounting currency for (nothing can be written until Certinia has one)
	missing: flatten(byCompany pluck ((accs, companyId) -> do {
		var present = accs map ((a) -> a[cfg.nameField])
		---
		(cfg.nsCurrencies pluck ((code, nsId) -> code)) filter ((c) -> not (present contains c)) map ((c) -> {
			companyId: companyId as String,
			companyName: accs[0][cfg.companyRelationship].Name,
			currencyCode: c
		})
	}))
}
