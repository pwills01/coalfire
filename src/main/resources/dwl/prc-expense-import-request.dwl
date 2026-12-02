%dw 2.0
import modules::ExpenseImport
output application/java
// start - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration (new file)
/**
 * Validates POST /prc-expense-import/api/v1/expense-imports. The body is optional:
 *   { "dryRun": true | false, "lookbackDays": 0..120 }
 * Missing values come from properties (import.dryRun, import.lookbackDays). dryRun defaults to true:
 * nothing is written to Certinia unless the caller sends dryRun=false explicitly.
 * Result (vars.runReq): { dryRun, lookbackDays, invalid } where invalid is null or a message.
 * The rules live in modules/ExpenseImport.dwl (validateRequest) so they are unit tested.
 */
---
ExpenseImport::validateRequest(payload, p('import.dryRun') as Boolean, p('import.lookbackDays') as Number)
// end - CRTN-234/245 - Sudarshan -  Emburse - Certinia Integration
