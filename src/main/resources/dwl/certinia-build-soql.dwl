%dw 2.0
import modules::CertiniaModel
output application/java
---
CertiniaModel::soql(vars.route.kind, vars.queryParams default attributes.queryParams default {}, if (vars.route.op == "certinia.get") vars.route.id else null, vars.certiniaProps)
