%dw 2.0
import modules::CertiniaModel
output application/java
var items = (payload default []) map CertiniaModel::toCanonical($, vars.route.kind, vars.certiniaProps, vars.creditedLines default [])
---
if (vars.route.op == "certinia.get") items[0] else { total: sizeOf(items), items: items }
