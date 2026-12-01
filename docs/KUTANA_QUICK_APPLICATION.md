# Candidature rapide KUTANA

Two native actions on the offer. The applicant's locally saved account first
and last names are reviewed read-only; a telephone number is mandatory
(the native keypad may offer personal AutoFill), and never enters a public
profile or the public CloudKit record. There is no PDF. The visible Send
action is the only submission. Nothing is sent on opening the sheet.

The authenticated KUTANA session and fresh CloudKit creator lookup bind one
rapid application to an account and an offer. The recruiter reads the first
name, surname and phone from Mes publications → offer → Candidatures
rapides. No other user can read them. Retrying after uncertainty cannot
create another submission. No test should contact an actual recruiter.

Release prerequisites: resolve and validate native iCloud session handoff
on a real TestFlight device, run private data and account switching QA,
review retention/deletion, apply the additive migration and deploy only the
compatible release of the gateway. Do not lose the engagement or iCloud
hotfix changes when combining branches. Enable
`KutanaQuickApplicationEnabled` (Boolean Info.plist) only for the signed
build that has passed those gates. This candidate does not change any beta
or the live gateway.
