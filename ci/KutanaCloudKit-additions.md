# Proposed additive CloudKit schema

Container: iCloud.fr.yaroconsulting.kutana, team UK4UQCQ57G. Latest console check showed only the built-in Users type in Development and no application record types in Production.

Do not blindly import this partial schema. Merge the record definitions into the current Development export, preserving every built-in or pre-existing type and role. Preview the diff and verify no removals; validate the indexes and only the intended public grants. Private types get no public database grants; private and shared writes rely on CloudKit named share roles and separate zones. No real messages/documents should be used in administrative verification.

Production is not configured by this repo change. Validate the Development import, inspect proposed additive Production deployment and do not change other containers. This declaration has not yet been validated by cktool or sent to Apple. See [Apple text-based schema reference](https://developer.apple.com/documentation/cloudkit/integrating-a-text-based-schema-into-your-workflow).
