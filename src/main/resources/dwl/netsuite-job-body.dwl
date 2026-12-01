%dw 2.0
import modules::NetSuiteModel
output application/json skipNullOn="everywhere"
---
NetSuiteModel::toJob(vars.jobIn, vars.netsuiteProps)
