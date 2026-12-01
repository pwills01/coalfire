%dw 2.0
import modules::WorkdaySkills
output application/java
---
WorkdaySkills::plan(vars.wdRows, vars.resources, vars.catalog, vars.existing, vars.wdProps)
