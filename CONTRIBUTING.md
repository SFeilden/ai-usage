# Contributing

Run `swift test`, `./scripts/build.sh --unsigned` and `./scripts/privacy.sh` before submitting changes. The unsigned build checks compilation only. Run `swift run usage-preview` from the repository root to render the fictional preview.

For another weekly provider, add a Provider case and setup text in UsageCore, a corresponding widget Choice and display name, and a read-only branch in Readers.read. Use the vendor’s supported usage interface. Validate window duration, percentage, account scope and source time. Keep optional fields absent when the vendor omits them. Other billing periods need an explicit model and pacing design.

Include synthetic tests for success, malformed results, expired windows and sign-out. Check both widget sizes, the menu label and the next unattended refresh with a compatible test account. Describe which checks ran. Never include personal data, raw session output, real screenshots, local signing settings or vendor binaries in a contribution or issue.
