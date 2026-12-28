BeforeAll {
    $ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $UpstreamWorkflow = Get-Content -LiteralPath (Join-Path $ProjectRoot '.github\workflows\Upstream-Compatibility.yml') -Raw
    $DependabotWorkflow = Get-Content -LiteralPath (Join-Path $ProjectRoot '.github\workflows\Dependabot-Auto-Approve.yml') -Raw
    $DependabotConfig = Get-Content -LiteralPath (Join-Path $ProjectRoot '.github\dependabot.yml') -Raw
    $ReleaseWorkflow = Get-Content -LiteralPath (Join-Path $ProjectRoot '.github\workflows\Release-and-Publish.yml') -Raw
    $ManualAuthValidator = Get-Content -LiteralPath (Join-Path $ProjectRoot 'tools\Test-DLLPickleManualAuthenticatedEvidence.ps1') -Raw
    $LifecycleWorkflowPath = Join-Path $ProjectRoot '.github\workflows\PowerShell-Support-Lifecycle.yml'
    $BuildWorkflow = Get-Content -LiteralPath (Join-Path $ProjectRoot '.github\workflows\Build Module.yml') -Raw
}

Describe 'Upstream compatibility workflow guardrails' -Tag 'Unit' {
    It 'runs the scheduled drift detector daily' {
        $UpstreamWorkflow | Should -Match 'cron:\s*["'']34 8 \* \* \*["'']'
    }

    It 'exposes an always-reported aggregate required check' {
        $UpstreamWorkflow | Should -Match '(?ms)^  pr-gate:\s+name: Validate upstream compatibility tooling\s+needs: \[pr-changes, pr-smoke-validation, profile-evidence-gate\]\s+if: \$\{\{ always\(\) \}\}'
    }

    It 'routes policy and fingerprint-generator changes through live validation' {
        $UpstreamWorkflow | Should -Match 'live_validation'
        $UpstreamWorkflow | Should -Match ([regex]::Escape('build/dependency-policy.json'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^build/DLLPickle\.Build\.ps1$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^build/DLLPickle\.Settings\.ps1$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^build/DLLPickle\.Tooling\.ps1$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^build/build-tool-versions\.json$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^global\.json$'"))
        ([regex]::Matches($UpstreamWorkflow, [regex]::Escape("'^global\.json$'"))).Count | Should -Be 2
        ([regex]::Matches($UpstreamWorkflow, [regex]::Escape("'^\.github/ci-scripts/Actions_Bootstrap\.ps1$'"))).Count | Should -Be 2
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/Get-DLLPickleUpstreamInventory.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^tools/Get-DLLPickleLoadedTrackedAssembly\.ps1$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^tools/DLLPickle\.ProfileEvidence\.ps1$'"))
        foreach ($Tool in 'DLLPickle\.ConsumerEvidence', 'Invoke-DLLPickleConsumerProbe', 'Invoke-DLLPickleConsumerSuite') {
            $UpstreamWorkflow | Should -Match ([regex]::Escape("'^tools/$Tool\.ps1$'"))
        }
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^tools/Invoke-DLLPickleBuild\.ps1$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleConflictMatrix.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^tools/New-DLLPicklePowerShellTestMatrix\.ps1$'"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleUpstreamScenarioEvidence.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape("'^src/DLLPickle/'"))
    }

    It 'blocks candidate work on cancellation or a failed evidence job even if every comparison was uploaded' {
        $CandidateJob = [regex]::Match($UpstreamWorkflow, '(?ms)^  scheduled-upstream-compatibility:.*?(?=^  \S|\z)').Value
        $CandidateJob | Should -Match '(?m)^    needs: \[profile-evidence-gate, scheduled-profile-evidence-report\]\s*$'
        [regex]::Match($CandidateJob, '(?m)^    if: (.+)$').Groups[1].Value.Trim() |
            Should -BeExactly '${{ !cancelled() && github.event_name != ''pull_request'' && needs.profile-evidence-gate.result == ''success'' && needs.scheduled-profile-evidence-report.result == ''success'' }}'
    }

    It 'fails closed instead of publishing partial dependency pin candidates that require review' {
        $UpstreamWorkflow | Should -Match ([regex]::Escape('$UpdateReport = ./tools/Update-DLLPickleDependencyPins.ps1 @UpdateParameters'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('if ($UpdateReport.ReviewRequired)'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('No candidate changes will be published.'))
    }

    It 'uploads compact JSON evidence and writes a job summary' {
        $UpstreamWorkflow | Should -Match ([regex]::Escape('upstream-inventory.json'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('conflict-matrix.json'))
        $UpstreamWorkflow | Should -Match 'retention-days:'
        $UpstreamWorkflow | Should -Match 'GITHUB_STEP_SUMMARY'
        $UpstreamWorkflow | Should -Not -Match '(?m)^\s+path: \.\/artifacts\/upstreamCompatibility\s*$'
    }

    It 'runs the explicit TFM-alignment check (Step 0b) in the candidate flow and uploads its report' {
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleTfmAlignment.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tfm-alignment.json'))
    }

    It 'publishes profile-aware findings once per stable fingerprint' {
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleProfileEvidenceSummary.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleFindingFingerprintReported.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('$Summary.FindingMarker'))
        $UpstreamWorkflow | Should -Match 'issues: write'
        $UpstreamWorkflow | Should -Match ([regex]::Escape('suppressing a duplicate comment'))
    }

    It 'uses exact-profile baselines and fingerprint-derived candidate branches for scheduled writes' {
        $UpstreamWorkflow | Should -Match ([regex]::Escape('$ProfilePolicy[0].baselines.windows'))
        $UpstreamWorkflow | Should -Not -Match ([regex]::Escape('$policy.baseline.conflictSurfaceFingerprint'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('automation/upstream-compatibility-$($Fingerprint.Substring(0, 16))'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('publication_fingerprint='))
        $UpstreamWorkflow | Should -Not -Match ([regex]::Escape('automation/upstream-compatibility-${{ github.run_id }}'))
    }
}

Describe 'Dependabot auto-merge guardrails' -Tag 'Unit' {
    It 'requires every changed file to be in the NuGet allow-list' {
        $DependabotWorkflow | Should -Match 'UNEXPECTED_FILES'
        $DependabotWorkflow | Should -Match 'is_exact_nuget_update'
    }

    It 'documents every required merge check by its exact context name' {
        $DependabotWorkflow | Should -Match ([regex]::Escape('Build gate'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('Validate upstream compatibility tooling'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('dependency-review'))
    }

    It 'routes a newly introduced conditional TFM pin to maintainer review' {
        $DependabotWorkflow | Should -Match ([regex]::Escape('CONDITIONAL_TFM_ADDITION'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('\$\(TargetFramework\)'))
    }

    It 'compares trusted base and candidate projects with a strict version-only validator' {
        $DependabotWorkflow | Should -Match ([regex]::Escape('github.event.pull_request.base.sha'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('github.event.pull_request.head.sha'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPicklePackageReferenceUpdate.ps1'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('PROJECT_PATCH_VALID'))
    }

    It 'refuses auto-approval when the Files API omits the project patch' {
        $DependabotWorkflow | Should -Match ([regex]::Escape('__DLLPICKLE_PATCH_UNAVAILABLE__'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('PATCH_UNAVAILABLE'))
    }

    It 'keeps runtime NuGet updates separate from CI toolchain updates' {
        $DependabotConfig | Should -Match 'runtime-bundle-minor-patch'
        $DependabotConfig | Should -Match 'ci-tooling-actions'
        $DependabotConfig | Should -Match 'multi-pwsh.*CI provisioning policy'
    }
}

Describe 'Dependabot major-version draft-PR flow' -Tag 'Unit' {
    It 'converts a major-version PR to a draft for mandatory review' {
        $DependabotWorkflow | Should -Match ([regex]::Escape('gh pr ready --undo'))
    }

    It 'gates the draft conversion on the major update type' {
        $DependabotWorkflow | Should -Match ([regex]::Escape("update-type == 'version-update:semver-major'"))
    }

    It 'posts a per-TFM evidence index covering graph, assets, assembly and conflict deltas, size, scenarios, and maintainer review' {
        $DependabotWorkflow | Should -Match 'Version change'
        $DependabotWorkflow | Should -Match 'Resolved graph \+ selected assets'
        $DependabotWorkflow | Should -Match 'Added/removed/changed assemblies'
        $DependabotWorkflow | Should -Match 'Conflict-surface delta'
        $DependabotWorkflow | Should -Match 'Scenario outcomes'
        $DependabotWorkflow | Should -Match ([regex]::Escape('artifact-size-baseline.json'))
        $DependabotWorkflow | Should -Match ([regex]::Escape('Compatibility-Evidence.md'))
        $DependabotWorkflow | Should -Match 'Maintainer checklist'
    }

    It 'keeps major updates excluded from auto-merge' {
        # Auto-merge is invoked exactly once -- in the patch/minor step, never on the major path.
        ([regex]::Matches($DependabotWorkflow, [regex]::Escape('gh pr merge --auto'))).Count | Should -Be 1
        $DependabotWorkflow | Should -Match ([regex]::Escape("update-type != 'version-update:semver-major'"))
    }
}

Describe 'Temporary all-version release hold' -Tag 'Unit' {
    BeforeAll {
        # Check the known job layout without adding a YAML dependency to the offline scanner.
        $Jobs = [ordered]@{}
        $JobText = ($ReleaseWorkflow -replace '\r', '') -split '(?m)^jobs:\n'
        foreach ($Block in ($JobText[1] -split '(?m)(?=^  [^#\s])')) {
            if ($Block.Trim()) {
                $Id, $Body = $Block -split ":\n", 2
                $Jobs.Add($Id.Trim(), $Body.TrimEnd())
            }
        }
    }

    It 'terminates unconditionally before checkout for either eligible event' {
        $JobText.Count | Should -Be 2
        $Gate = $Jobs['authenticated-release-gate']
        $Gate | Should -Match '(?m)^    permissions:\n      actions: read\n      contents: read\n\n'
        $Gate | Should -Not -Match '(?m)^    (continue-on-error|needs|uses):'
        $Steps = $Gate -split '(?m)^    steps:\n'
        $Steps.Count | Should -Be 2
        # Every later gate step must use the implicit success condition. Reject flow-style
        # steps, quoted keys and alternate spacing instead of overlooking an always() step.
        $Steps[1] | Should -Not -Match '(?m)^      (?!  |#|$|- name: )'
        $Steps[1] | Should -Not -Match '(?m)^        (?![ #]|$|(?:shell|run|uses|id|with|env):(?: |$))'
        $First = ($Steps[1] -split '\n      - ', 2)[0]
        $First.TrimEnd() | Should -BeExactly @'
      - name: Hold all releases during the 3.0.0 transition
        shell: pwsh
        run: throw 'HOLD - All DLLPickle releases are blocked before checkout during the 3.0.0 transition.'
'@.Replace([string][char]13, '')
    }

    It 'keeps every release job behind the gate and rollback limited to downstream failures' {
        $Expected = [ordered]@{
            'authenticated-release-gate' = ''
            analyze = 'authenticated-release-gate'
            'update-version' = 'analyze'
            'build-and-test' = '[analyze, update-version]'
            'sync-module-manifest' = '[analyze, update-version, build-and-test]'
            'create-release' = '[analyze, update-version, build-and-test, sync-module-manifest]'
            publish = '[analyze, build-and-test, create-release, sync-module-manifest]'
            'rollback-on-failure' = '[analyze, update-version, build-and-test, create-release, publish, sync-module-manifest]'
            summary = '[authenticated-release-gate, analyze, update-version, build-and-test, create-release, publish, rollback-on-failure, sync-module-manifest]'
        }
        $Eligible = "github.repository_owner == 'SamErde' && ( github.event_name == 'workflow_dispatch' || (github.event_name == 'pull_request' && github.event.pull_request.merged == true) )"
        $Conditions = @{
            'authenticated-release-gate' = $Eligible
            analyze = $Eligible
            'update-version' = "needs.analyze.outputs.should_release == 'true'"
            'rollback-on-failure' = "failure() && ( needs.create-release.result == 'failure' || needs.publish.result == 'failure' || needs.sync-module-manifest.result == 'failure' )"
            summary = 'always()'
        }

        $Jobs.Keys | Should -BeExactly $Expected.Keys
        foreach ($Id in $Jobs.Keys) {
            # A missing condition is safe only when all job keys use the recognized block layout.
            $Jobs[$Id] | Should -Not -Match '(?m)^    (?![ #]|$|(?:name|runs-on|timeout-minutes|uses|needs|if): \S|(?:permissions|outputs|steps|with|environment):$)'
            $Needs = [regex]::Match($Jobs[$Id], '(?m)^    needs: (.+)$').Groups[1].Value
            $Needs | Should -BeExactly $Expected[$Id] -Because "$Id must keep its release dependencies"
            $Condition = [regex]::Match($Jobs[$Id], '(?m)^    if: (.+(?:\n(?: {5,}.*| *$))*)').Groups[1].Value.TrimEnd()
            ($Condition -replace '^\|\s*' -replace '\s+', ' ') | Should -BeExactly ([string]$Conditions[$Id]) -Because "$Id must keep its failure and skip behavior"
        }
    }

    It 'limits the always-running summary to reporting the hold and actual gate result' {
        $Summary = $Jobs['summary']
        $Summary | Should -Match '(?m)^    permissions:\n      contents: read\n\n    steps:'
        ($Summary -split '(?m)^    steps:\n')[1] | Should -BeExactly @'
      - name: Report the release hold
        shell: pwsh
        run: |
          "## DLLPickle publication is on hold for all versions" >> $env:GITHUB_STEP_SUMMARY
          "Release gate result - ${{ needs.authenticated-release-gate.result }}. A skipped gate did not evaluate a candidate." >> $env:GITHUB_STEP_SUMMARY
          "Do not dispatch or rerun this workflow. See [release guidance](https://github.com/SamErde/DLLPickle/blob/main/docs/Architecture.md#81-release-sequence)." >> $env:GITHUB_STEP_SUMMARY
'@.Replace([string][char]13, '')
    }
}

Describe 'Release publish gating guardrails' -Tag 'Unit' {
    It 'requires protected exact-commit or narrowly bounded manual evidence before publication' {
        $ReleaseWorkflow | Should -Match '(?ms)^  authenticated-release-gate:\s+name: Require Authenticated Compatibility'
        $ReleaseWorkflow | Should -Match '(?ms)^  authenticated-release-gate:.*?permissions:\s+actions: read\s+contents: read'
        $ReleaseWorkflow | Should -Match '(?m)^    needs: authenticated-release-gate\r?$'
        $ReleaseWorkflow | Should -Match ([regex]::Escape('Authenticated-Compatibility.yml'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('authenticated-compatibility-evidence'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape("'--commit', `$EvidenceSha"))
        $ReleaseWorkflow | Should -Match ([regex]::Escape("Test-Path -LiteralPath `$ProtectedWorkflowPath -PathType Leaf"))
        $ReleaseWorkflow | Should -Match ([regex]::Escape("if (`$LASTEXITCODE -ne 0)"))
        $ReleaseWorkflow | Should -Match ([regex]::Escape("none has exactly one unexpired"))
        $ReleaseWorkflow | Should -Match ([regex]::Escape("/repos/`$(`$env:GITHUB_REPOSITORY)/actions/runs/"))
        $ReleaseWorkflow | Should -Not -Match ([regex]::Escape("'/repos/`$\{\{ github.repository \}\}"))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('steps.release-candidate.outputs.release_sha'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('needs.authenticated-release-gate.outputs.release_sha'))
        $ReleaseWorkflow | Should -Not -Match ([regex]::Escape('github.event.pull_request.head.sha'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('requiredBeforeRelease'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('writesAllowed -ne $false'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleManualAuthenticatedEvidence.ps1'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('initial-multitarget-major.json'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('elseif (-not $ProtectedWorkflowConfigured -and (Test-Path -LiteralPath $env:MANUAL_AUTHENTICATED_EVIDENCE_PATH -PathType Leaf))'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('protected authenticated workflow'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('is configured but has no successful exact-commit evidence'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('$EvidenceMode = ''manual-interactive-transition'''))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('[string]$NewVersion -ne $env:AUTHENTICATED_ALLOWED_RELEASE_VERSION'))
        $ManualAuthValidator | Should -Match ([regex]::Escape("allowedReleaseVersion -ne '3.0.0'"))
        $ReleaseWorkflow | Should -Not -Match 'skipAuthentication|bypassAuthentication|allowUnauthenticated'
    }

    It 'fails closed on the runtime lifecycle policy before version analysis' {
        $ReleaseWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleRuntimeProfilePolicy.ps1'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('-Mode Release'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('tools/Get-DLLPicklePowerShellSupportUpdate.ps1'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('-RequireCurrent'))
        $ReleaseWorkflow | Should -Match '(?ms)Refresh official PowerShell servicing state.*?GH_TOKEN: \$\{\{ github\.token \}\}'
        $ReleaseWorkflow | Should -Match ([regex]::Escape('-LifecycleEvidencePath ./artifacts/lifecycle/powershell-support-update.json'))
        $ReleaseWorkflow | Should -Match '(?ms)Refresh official PowerShell servicing state.*Validate supported PowerShell lifecycle policy'
    }

    It 'runs profile-aware evidence and fail-closed baselines across the exact runtime matrix' {
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPicklePowerShellTestMatrix.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/Install-DLLPickleTestPowerShell.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleProfileConflictBaseline.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleNormalizedProfileEvidence.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleUpstreamScenarioEvidence.ps1'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('ScenarioEvidencePath'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('NormalizedEvidencePath'))
        $UpstreamWorkflow | Should -Match 'executed-two-orders-with-and-without-dllpickle'
        $UpstreamWorkflow | Should -Match ([regex]::Escape('-PowerShellExecutable'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('fromJson(needs.profile-matrix.outputs.matrix)'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('not-run-no-approved-credentials'))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('writesPerformed = $false'))
    }

    It 'revalidates composition and size after stamping the release artifact' {
        $ReleaseWorkflow | Should -Match ([regex]::Escape('Test-DLLPicklePackageArtifact.ps1'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('New-DLLPickleArtifactSizeReport.ps1'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('SkipBuildOutputComparison'))
        $ReleaseWorkflow | Should -Match ([regex]::Escape('stamped-release-policy-reports'))
    }

    It 'auto-triggers only on closed pull requests to main' {
        $ReleaseWorkflow | Should -Match '(?ms)on:\s+pull_request:\s+types:\s*\[closed\]'
        $ReleaseWorkflow | Should -Match '(?ms)branches:\s+- main'
    }

    It 'path-gates auto-publish to EXACTLY the three bundle-affecting inputs' {
        # Parse the pull_request paths: allow-list and assert it is EXACTLY the three bundle inputs.
        # A presence-only check would still pass if an accidental auto-publish path (e.g. "docs/**",
        # "*.md", ".github/**") were added later -- the precise CI/docs release-trigger regression
        # GAP-006 is closed to prevent. The list must therefore have no entries beyond the allow-list.
        $pathsMatch = [regex]::Match(
            $ReleaseWorkflow,
            '(?m)^  pull_request:[\s\S]*?^    paths:\r?\n(?<list>(?:[^\S\r\n]+-[^\S\r\n][^\r\n]*\r?\n?)+)')
        $pathsMatch.Success | Should -BeTrue -Because 'the pull_request trigger must declare a paths allow-list'

        # Extract every YAML sequence item under paths: regardless of quote style (double-quoted,
        # single-quoted, or unquoted) so an extra entry like - docs/** or - 'docs/**' is still
        # captured and trips the EXACTLY-three assertion instead of being silently ignored.
        $declaredPaths = @(
            $pathsMatch.Groups['list'].Value -split '\r?\n' |
                ForEach-Object {
                    $item = [regex]::Match($_, '^[^\S\r\n]*-[^\S\r\n]+(?<path>\S.*?)[^\S\r\n]*$')
                    if ($item.Success) {
                        # Strip one matching pair of surrounding double or single quotes, if present.
                        $item.Groups['path'].Value -replace '^"(.*)"$', '$1' -replace "^'(.*)'`$", '$1'
                    }
                } |
                Where-Object { $_ }
        )
        $allowedPaths = @(
            'src/DLLPickle/**'
            'src/DLLPickle.Build/DLLPickle.csproj'
            'src/DLLPickle.Build/packages.lock.json'
        )
        $declaredPaths | Should -Be $allowedPaths
    }

    It 'does not path-gate on non-bundle inputs that must never auto-publish' {
        # docs/test/tooling/policy/CI-only changes leave the shipped bundle byte-identical.
        $ReleaseWorkflow | Should -Not -Match '(?m)^\s+- "docs/\*\*"'
        $ReleaseWorkflow | Should -Not -Match '(?m)^\s+- "tests/\*\*"'
        $ReleaseWorkflow | Should -Not -Match '(?m)^\s+- "tools/\*\*"'
        $ReleaseWorkflow | Should -Not -Match '(?m)^\s+- "build/\*\*"'
    }

    It 'exposes workflow_dispatch as the deliberate-release escape hatch with an explicit bump choice' {
        $ReleaseWorkflow | Should -Match '(?m)^\s+workflow_dispatch:'
        $ReleaseWorkflow | Should -Match ([regex]::Escape('version_bump'))
        $ReleaseWorkflow | Should -Match '(?ms)options:\s+- auto\s+- major\s+- minor\s+- patch'
    }
}

Describe 'PowerShell support lifecycle workflow guardrails' -Tag 'Unit' {
    It 'runs a scheduled and manually dispatchable lifecycle check' {
        $LifecycleWorkflowPath | Should -Exist
        $lifecycleWorkflow = Get-Content -LiteralPath $LifecycleWorkflowPath -Raw

        $lifecycleWorkflow | Should -Match '(?m)^\s+schedule:'
        $lifecycleWorkflow | Should -Match '(?m)^\s+workflow_dispatch:'
        $lifecycleWorkflow | Should -Match '(?ms)workflow_dispatch:.*?publish:.*?type: boolean.*?default: false'
        $lifecycleWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleRuntimeProfilePolicy.ps1'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('-Mode Scheduled'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('tools/Get-DLLPicklePowerShellSupportUpdate.ps1'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('powershell-support-update.json'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('tools/Update-DLLPicklePowerShellTestMatrix.ps1'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('tools/Install-DLLPickleTestPowerShell.ps1'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('fromJson(needs.discover.outputs.runtime_matrix)'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('PatchProposalFingerprint'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('SupportContractFingerprint'))
        $lifecycleWorkflow | Should -Match '(?ms)Discover servicing and support-contract updates.*?GH_TOKEN: \$\{\{ github\.token \}\}'
    }

    It 'separates read-only verification from trusted main publication' {
        $Workflow = Get-Content -LiteralPath $LifecycleWorkflowPath -Raw
        $Validation, $Publication = $Workflow -split '(?m)^  publish-patch-proposal:'
        $Validation | Should -Not -Match 'contents: write|issues: write|pull-requests: write|secrets\.APP'
        $Validation | Should -Match 'Scheduled -LifecycleEvidencePath'
        $Validation | Should -Match 'merge-multiple: false'
        $Validation | Should -Match 'CandidateSha256'
        $Validation | Should -Match 'ArchiveSha256'
        $Validation | Should -Match "(?m)^    if: .*policy_current == 'true'.*has_patch == 'true'"
        ([regex]::Matches($Publication, "(?m)^    if: .*success\(\).*!cancelled\(\).*github.ref == 'refs/heads/main'")).Count | Should -Be 2
        ([regex]::Matches($Publication, 'Main -ne \$env:GITHUB_SHA')).Count | Should -BeGreaterOrEqual 2
        $Publication | Should -Match 'Unexpected proposal paths'
        $Publication | Should -Match 'gh api --paginate .*pulls\?state=all'
        $Publication | Should -Match '(?s)git ls-remote --heads.*?\$BranchName-retry-\$env:GITHUB_RUN_ID-\$env:GITHUB_RUN_ATTEMPT'
        ([regex]::Matches($Publication, '(?m)^\s+Assert-CurrentMain\s*\r?\n\s+(git push|& gh @Arguments|gh issue (create|comment|reopen))')).Count | Should -Be 5
        $Publication | Should -Not -Match 'git push[^\r\n]*--force'
        $Publication | Should -Match '(?s)support-contract-warning:.*lifecycle-policy-gate:.*DISCOVERY_RESULT.*LIFECYCLE_POLICY_CURRENT'
    }

    It 'keeps discovery read-only and scopes repository writes to fingerprinted publication jobs' {
        $lifecycleWorkflow = Get-Content -LiteralPath $LifecycleWorkflowPath -Raw

        $lifecycleWorkflow | Should -Match '(?ms)^permissions:\s+contents: read\s*$'
        $lifecycleWorkflow | Should -Match '(?ms)^  publish-patch-proposal:.*?permissions:\s+contents: write\s+pull-requests: write'
        $lifecycleWorkflow | Should -Match '(?ms)^  support-contract-warning:.*?permissions:\s+contents: read\s+issues: write'
        $lifecycleWorkflow | Should -Match "(?m)^    if: .*needs\.discover\.outputs\.support_review == 'true'.*github\.event_name == 'schedule' \|\| inputs\.publish"
        $lifecycleWorkflow | Should -Match ([regex]::Escape('automation/powershell-patch-$($Fingerprint.Substring(0, 16))'))
        $lifecycleWorkflow | Should -Match ([regex]::Escape('tools/Test-DLLPickleFindingFingerprintReported.ps1'))
        $lifecycleWorkflow | Should -Match 'gh\s+pr\s+create|@\(''pr'', ''create'''
        $lifecycleWorkflow | Should -Match ([regex]::Escape("'--draft'"))
        $lifecycleWorkflow | Should -Match 'requires maintainer adjudication and acceptance of the nine regenerated profile-evidence artifacts'
        $lifecycleWorkflow | Should -Match ([regex]::Escape("github.event_name == 'schedule' || inputs.publish"))
        $lifecycleWorkflow | Should -Match 'Validation-only servicing proposal'
        $lifecycleWorkflow | Should -Match 'gh\s+issue\s+(create|comment)'
        $lifecycleWorkflow | Should -Not -Match 'gh\s+pr\s+merge|git\s+push\s+--force'
    }

    It 'treats runtime policy and SDK changes as build relevant' {
        $BuildWorkflow | Should -Match ([regex]::Escape("'^global\.json$'"))
        $BuildWorkflow | Should -Match ([regex]::Escape("'^build/powershell-test-matrix\.json$'"))
    }
}

Describe 'Exact PowerShell runtime matrix workflow guardrails' -Tag 'Unit' {
    It 'generates the authoritative matrix from policy rather than a handwritten version list' {
        $BuildWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPicklePowerShellTestMatrix.ps1'))
        $BuildWorkflow | Should -Match ([regex]::Escape('fromJson(needs.runtime-matrix.outputs.matrix)'))
    }

    It 'provisions and directly invokes each exact stock executable in fresh processes' {
        $BuildWorkflow | Should -Match ([regex]::Escape('tools/Install-DLLPickleTestPowerShell.ps1'))
        $BuildWorkflow | Should -Match ([regex]::Escape('$env:DLLPICKLE_TEST_PWSH -NoLogo -NoProfile -NonInteractive'))
        $BuildWorkflow | Should -Not -Match 'multi-pwsh\s+host|pwsh-7\.'
    }

    It 'captures structured selected-bundle and assembly load-context evidence' {
        $BuildWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleRuntimeProfileEvidence.ps1'))
        $BuildWorkflow | Should -Match ([regex]::Escape('runtime-evidence-'))
        $BuildWorkflow | Should -Match 'upload-artifact@'
    }

    It 'runs strict package composition and resolved-TFM checks in every exact-runtime cell' {
        $RuntimeJob = [regex]::Match($BuildWorkflow, '(?ms)^  runtime-tests:.*?(?=^  dependency-change-report:)').Value
        $RuntimeJob | Should -Match ([regex]::Escape('tools/Test-DLLPicklePackageArtifact.ps1 -Strict'))
        $RuntimeJob | Should -Match ([regex]::Escape('tools/Test-DLLPickleTfmAlignment.ps1 -Strict'))
    }

    It 'keeps Build gate stable and aggregates both hosted and exact-runtime jobs' {
        $BuildWorkflow | Should -Match '(?m)^\s+name: Build gate\s*$'
        $BuildWorkflow | Should -Match 'needs: \[changes, runtime-matrix, build, runtime-tests, dependency-change-report, oss-scanner\]'
        $BuildWorkflow | Should -Match ([regex]::Escape("foreach (`$RequiredJob in @('runtimeMatrix', 'build', 'runtimeTests', 'ossScanner'))"))
        $BuildWorkflow | Should -Match ([regex]::Escape('needs.runtime-matrix.result'))
        $BuildWorkflow | Should -Match ([regex]::Escape('runtimeTests ='))
        $BuildWorkflow | Should -Match ([regex]::Escape('needs.runtime-tests.result'))
        $BuildWorkflow | Should -Match ([regex]::Escape('needs.dependency-change-report.result'))
        $BuildWorkflow | Should -Match ([regex]::Escape('needs.oss-scanner.result'))
    }

    It 'requires offline scanner tests without credentials or host-mounted source' {
        $ScannerWorkflow = Get-Content -LiteralPath (Join-Path $ProjectRoot '.github/workflows/OSS-Scanner.yml') -Raw
        $BuildWorkflow | Should -Match ([regex]::Escape("'^\.oss-scanner/'"))
        $BuildWorkflow | Should -Match ([regex]::Escape("'^\.github/workflows/OSS-Scanner\.yml$'"))
        $BuildWorkflow | Should -Match 'uses: \./\.github/workflows/OSS-Scanner\.yml'
        $ScannerWorkflow | Should -Match 'persist-credentials: false'
        $ScannerWorkflow | Should -Match 'docker create --name dllpickle-offline --network none --cpus 2 --memory 8g'
        $ScannerWorkflow | Should -Not -Match 'secrets:|secrets\.|--privileged|--mount|--volume|(?:^|\s)-v(?:\s|\\|$)'
        $ScannerWorkflow | Should -Match ([regex]::Escape('test "$status" -eq 0'))
        $ScannerWorkflow | Should -Match ([regex]::Escape('.status == "passed"'))
    }

    It 'runs upstream evidence after a successful matrix even when PR detection was skipped, unless cancelled' {
        $MatrixJob = [regex]::Match($UpstreamWorkflow, '(?ms)^  profile-matrix:.*?(?=^  \S)').Value
        $EvidenceJob = [regex]::Match($UpstreamWorkflow, '(?ms)^  profile-evidence:.*?(?=^  \S)').Value

        # GitHub adds success() across the dependency chain unless the job has a status function.
        [regex]::Match($MatrixJob, '(?m)^    if: (.+)$').Groups[1].Value.Trim() |
            Should -BeExactly '${{ always() && (github.event_name != ''pull_request'' || needs.pr-changes.outputs.live_validation == ''true'') }}'
        $EvidenceJob | Should -Match '(?m)^    needs: profile-matrix\s*$'
        [regex]::Match($EvidenceJob, '(?m)^    if: (.+)$').Groups[1].Value.Trim() |
            Should -BeExactly '${{ !cancelled() && needs.profile-matrix.result == ''success'' }}'
        $EvidenceJob | Should -Match 'fail-fast: false'
        $EvidenceJob | Should -Match 'Upload profile-aware upstream evidence\s+if: always\(\)'
    }

    It 'requires successful profile-matrix generation whenever live upstream evidence is required' {
        $UpstreamWorkflow | Should -Match 'needs: \[pr-changes, profile-matrix, profile-evidence\]'
        $UpstreamWorkflow | Should -Match ([regex]::Escape("if (`$MatrixResult -ne 'success')"))
        $UpstreamWorkflow | Should -Match ([regex]::Escape('Required exact profile matrix generation did not succeed'))
    }

    It 'enforces artifact composition and material size growth in the hosted build gate' {
        $BuildWorkflow | Should -Match ([regex]::Escape('Test-DLLPicklePackageArtifact.ps1'))
        $BuildWorkflow | Should -Match ([regex]::Escape('New-DLLPickleArtifactSizeReport.ps1'))
        $BuildWorkflow | Should -Match ([regex]::Escape('package-policy-reports'))
    }

    It 'attaches a base-versus-candidate per-TFM report for Dependabot changes' {
        $BuildWorkflow | Should -Match ([regex]::Escape('tools/New-DLLPickleDependencyChangeReport.ps1'))
        $BuildWorkflow | Should -Match ([regex]::Escape('dependency-change-report.json'))
        $BuildWorkflow | Should -Match ([regex]::Escape('BaselineProjectAssetsPath'))
        $BuildWorkflow | Should -Match ([regex]::Escape('ScenarioEvidencePath'))
    }
}
