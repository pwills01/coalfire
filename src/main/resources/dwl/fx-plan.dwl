%dw 2.0
output application/java
var cfg = vars.fxProps
var targets = vars.fxTargets.targets
var nsItems = vars.nsItems default []
var existing = vars.existing default []
var tIndex = targets groupBy ((t) -> t.homeNsId ++ ">" ++ t.nsId)
var existingIdx = { (existing map ((e) -> { (e[cfg.externalIdField]): e })) }
// one candidate per NetSuite row and target (companies sharing a currency pair each get a row)
var candidates = flatten(nsItems map ((r) -> (tIndex[r.basecurrency ++ ">" ++ r.transactioncurrency] default []) map ((t) -> do {
	var rate0 = r.exchangerate as Number
	var raw = if (rate0 > 0 and cfg.invert) (1 / rate0) else rate0
	---
	{
		externalId: cfg.prefix ++ "-" ++ t.accountingCurrencyId ++ "-" ++ (r.effdate replace "-" with ""),
		nsRateId: r.id as Number,
		nsRate: rate0,
		rate: round(raw * cfg.scale) / cfg.scale,
		effectiveDate: r.effdate,
		companyId: t.companyId,
		companyName: t.companyName,
		homeCode: t.homeCode,
		currencyCode: t.currencyCode,
		accountingCurrencyId: t.accountingCurrencyId
	}
})))
var valid = candidates filter ((c) -> c.nsRate > 0 and c.rate > 0)
var rejected = candidates filter ((c) -> not (c.nsRate > 0 and c.rate > 0))
// the same (base, transaction, date) can appear twice in NetSuite: the highest NetSuite id wins
var deduped = (valid groupBy ((c) -> c.externalId)) pluck ((group) -> (group orderBy ((c) -> c.nsRateId))[-1])
var classified = deduped map ((c) -> do {
	var ex = existingIdx[c.externalId]
	var same = (ex != null) and (round((ex[cfg.rateField] as Number) * cfg.scale) == round(c.rate * cfg.scale))
	---
	c ++ {
		action: if (ex == null) "create" else if (same) "unchanged" else "update",
		certiniaRateId: ex.Id,
		certiniaRate: ex[cfg.rateField]
	}
})
var changes = classified filter ((c) -> c.action != "unchanged")
---
{
	summary: {
		watermarkFrom: if (vars.fxFrom == null) "not read (no targets)" else (vars.fxFrom.source ++ " " ++ vars.fxFrom.value),
		accountingCurrenciesRead: sizeOf(vars.accCurrencies default []),
		targets: sizeOf(targets),
		netsuiteRowsRead: sizeOf(nsItems),
		rowsForTargets: sizeOf(candidates),
		duplicatesCollapsed: sizeOf(valid) - sizeOf(deduped),
		rejected: sizeOf(rejected),
		toCreate: sizeOf(changes filter ((c) -> c.action == "create")),
		toUpdate: sizeOf(changes filter ((c) -> c.action == "update")),
		unchanged: sizeOf(classified) - sizeOf(changes),
		maxNetsuiteRateId: if (isEmpty(nsItems)) null else (nsItems map ((r) -> r.id as Number)) maxBy ((x) -> x)
	},
	changes: changes orderBy ((c) -> c.effectiveDate ++ c.companyName ++ c.currencyCode),
	records: changes map ((c) -> {
		(cfg.externalIdField): c.externalId,
		(cfg.parentField): c.accountingCurrencyId,
		(cfg.rateCompanyField): c.companyId,
		(cfg.dateField): c.effectiveDate as Date {format: "yyyy-MM-dd"},
		(cfg.rateField): c.rate
	}),
	rejected: rejected map ((c) -> { externalId: c.externalId, nsRateId: c.nsRateId, reason: "NetSuite rate is zero or negative" })
}
