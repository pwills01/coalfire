%dw 2.0
import modules::NetSuiteModel
output application/java
---
NetSuiteModel::toCanonical(payload, vars.netsuiteProps)
