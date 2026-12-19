<!-- markdownlint-configure-file { "MD012": false } -->
<!--- Provide a general summary of your changes in the Title above -->
# Pull Request

## Description
<!-- Please include a clear description of what your pull request does.
Remember to only include one change (or group of tightly related changes)
per pull request to make review and testing easier. -->



## Type of Change

- [ ] 📖 Documentation
- [ ] 🪲 Fix
- [ ] 🩹 Patch
- [ ] ⚠️ Security Fix
- [ ] 🚀 Feature
- [ ] 💥 Breaking Change

## Issue Resolved
<!-- If this PR resolves an issue, enter the issue number here. -->



## Automated Checks

For `main`, keep the branch up to date, resolve review conversations and clear the code quality error gate. Three checks are required.

- **Build gate** aggregates build jobs. Build-relevant paths such as `src/` or `docs/gaps/` require the build, exact runtime matrix and offline scanner. PSScriptAnalyzer's syntax rule targets PowerShell 7.4.
- **Validate upstream compatibility tooling** aggregates path-dependent tooling and profile checks. Project and lock changes require both.
- **dependency-review** blocks newly introduced known vulnerabilities of moderate severity or higher.

An ordinary docs-only change can pass both aggregate checks with the underlying jobs skipped. **Validate .NET Packages** checks locked restore and TFM alignment on PRs touching `src/DLLPickle.Build/**` or its own workflow. Report actual coverage below.

CODEOWNERS routes reviews. The ruleset requires no code-owner approval. Its default of zero approvals increases by one for unattributed Copilot PRs. Follow [maintainer policy](https://github.com/SamErde/DLLPickle/blob/main/docs/Architecture.md#81-release-sequence) separately, including authenticated sign-off before bundle merges and the 3.0.0 transition's publication controls.

## Checklist

- [ ] I have reviewed my code for errors and tested it.
- [ ] My pull request does not contain multiple types of changes.
- [ ] My code follows the code style of this project.
- [ ] I have updated the documentation as necessary.
- [ ] I have read the **CONTRIBUTING** document.

### Testing

If possible, we kindly ask that Pester tests be added for any new or changed functionality.

- [ ] I have added tests to cover my changes.
- [ ] I listed the checks I ran, their results, and any skipped or outstanding coverage.
