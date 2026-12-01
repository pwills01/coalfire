%dw 2.0
output application/java
var cfg = vars.fxProps
---
if (vars.fxRun.sinceId != null)
	{ mode: "id", value: vars.fxRun.sinceId as String, source: "request sinceId" }
else if (vars.fxRun.sinceDate != null)
	{ mode: "date", value: vars.fxRun.sinceDate as String, source: "request sinceDate" }
else if (not isEmpty(vars.fxWatermark))
	{ mode: "id", value: vars.fxWatermark as String, source: "watermark" }
else
	{ mode: "date", value: ((now() as Date) - (("P" ++ cfg.lookbackDays ++ "D") as Period)) as String { format: "yyyy-MM-dd" }, source: "initial lookback" }
