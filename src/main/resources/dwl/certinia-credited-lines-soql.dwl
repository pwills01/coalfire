%dw 2.0
import modules::CertiniaModel
output application/java
---
CertiniaModel::creditedLinesSoql(vars.route.kind, payload, vars.certiniaProps)
