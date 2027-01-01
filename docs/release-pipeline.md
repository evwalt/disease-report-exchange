# Release pipeline

Azure Pipelines validates pull requests targeting `main` and commits to `main`. Build and unit tests precede three blocking security jobs. Bicep lint and build run before packaging. Test and production each download the same `exchange-release` artifact from the current run and verify its SHA-256 manifest. The artifact contains the Linux Functions ZIP, compiled ARM templates, SQL migration and rollback scripts, the migration CLI, and the source commit ID.

Each release applies pending migrations, submits the ZIP to the existing Flex Consumption app, and checks the app's liveness and SQL readiness endpoints. Test must succeed before the production environment requests approval. Resource groups, infrastructure, application configuration, and database principals are provisioned separately. The compiled ARM templates are available for review with the release. [Azure Pipelines artifacts](https://learn.microsoft.com/azure/devops/pipelines/artifacts/pipeline-artifacts) · [Functions ZIP deployment](https://learn.microsoft.com/azure/azure-functions/deployment-zip-push)

## Branch policy and agent pools

Connect the GitHub repository through the Azure Pipelines GitHub App, restricted to this repository. Protect `main` with required reviews and status checks for Azure Pipelines and the GitHub integration workflow. Require review of pipeline, scripts, and scanner configuration changes. In Azure Repos, configure the equivalent required build validation policy on `main`.

The `poolName` parameter defaults to `SelfHostedMac`. Configure Intel macOS agents with CPython 3.13 and its venv module, Git, Bash, curl, OpenSSL, zip, unzip, and shasum. The installer puts the pinned .NET SDK, Bicep, Gitleaks, Semgrep, and Azure CLI in the pipeline workspace and checks the publisher SHA-256 or SHA-512 digests. Python transitive dependencies resolve as binary wheels from PyPI. Semgrep 1.182.1 and Azure CLI 2.94.0 have compatible Intel macOS toolchains. Docker and Homebrew are unnecessary.

Keep fork builds disabled on the self-hosted agent pool unless an isolated, disposable validation agent is available. Keep fork secrets and elevated permissions disabled. Use a dedicated release agent in the separate `releasePoolName` pool, which defaults to `SelfHostedMacRelease`. Restrict that pool to the release pipeline and add a protected-`main` branch control check. [GitHub branch and fork validation](https://learn.microsoft.com/azure/devops/pipelines/repos/github) · [Azure Pipelines agent security](https://learn.microsoft.com/azure/devops/pipelines/security/repos) · [Semgrep platform support](https://docs.semgrep.dev/prerequisites)

## Release configuration

1. Create separate Azure Resource Manager service connections using workload identity federation for test and production. Authorize only this pipeline. Use separate identities, grant Website Contributor on the corresponding Functions app, and set protected-`main` branch controls on both connections. Avoid a subscription-wide role assignment.
2. Provision both environments using the infrastructure templates. Set up the Functions runtime identity and its database role separately. In each sandbox database, map the matching release identity as a contained Entra user with permission to run migrations. A database-scoped `db_owner` membership covers the repository's DDL and role migrations. Give the dedicated release agent network access to each SQL endpoint.
3. Create the `exchange-test` and `exchange-production` Azure DevOps environments. Restrict both to this pipeline. On production, configure an approval check with an independent approver and prevent self-approval. Protect `main` in an environment branch control check and use an exclusive lock for overlapping production releases.
4. Set the defaults for `testServiceConnection` and `productionServiceConnection` in YAML for automatic releases from `main`. For a manually queued run of `main`, supply the two names as parameter values. Set pipeline variables `exchangeTestGroup`, `exchangeTestApp`, and `exchangeTestSqlHost`, and the corresponding `exchangeProductionGroup`, `exchangeProductionApp`, and `exchangeProductionSqlHost`. SQL hosts are full `*.database.windows.net` DNS names. Restrict editing and queue-time overrides for these values. Set `exchangeDeployEnabled=true` to enable releases from `main`.

The default connection names omit both release stages during template expansion and leave validation and artifact publication available before Azure setup. Azure CLI receives a short-lived federated assertion from the service connection. The migration CLI consumes the same assertion through a temporary, private token file. [Workload identity federation](https://learn.microsoft.com/azure/devops/pipelines/release/configure-workload-identity) · [Azure CLI task](https://learn.microsoft.com/azure/devops/pipelines/tasks/deploy/azure-cli) · [SqlClient workload identity](https://learn.microsoft.com/sql/connect/ado-net/sql/azure-active-directory-authentication) · [Environment approvals and checks](https://learn.microsoft.com/azure/devops/pipelines/process/approvals)

## Security gates

| Control | Reason |
| --- | --- |
| Semgrep with versioned C# rules and blocking findings | Flags SQL built inline from concatenation or interpolation. The rule runs from the repository. The pinned Intel parser can partially parse C# primary constructors, and the gate blocks findings in the parsed code. |
| NuGet Audit on all direct and transitive dependencies | Fails on known advisories at every severity and on warnings that the advisory data is unavailable. The gate uses the public NuGet audit feed. |
| Gitleaks on Git history and the working tree | Finds committed credentials and secrets removed by later commits. Redacted output keeps matches out of logs. |
| Pinned tool checksums and artifact checksum verification | Detect corrupt or substituted installer payloads and mismatched artifacts at each deployment. Trust in the artifact comes from protected source, the build pipeline, and Azure DevOps artifact permissions. |
| Federated, environment-scoped release identities | Remove the need to store cloud credentials and limit each identity to its target app and database. |
| Production approval and branch checks outside YAML | Enforce independent review even when pipeline code changes. |

Run `scripts/pipeline/prove-gates.sh` on the Mac agent or an equivalent local workspace. It first verifies the clean source, then requires the expected finding and exit code for a fabricated token, an interpolated SQL statement, and a package with a published advisory in temporary fixtures. [NuGet Audit](https://learn.microsoft.com/nuget/concepts/auditing-packages)

## Rollback

Retain the last approved artifact and its test evidence. If a release smoke check fails, pause promotion and find the last healthy run. After approval, verify that artifact's checksum manifest and redeploy its `function.zip` using the authorized environment connection. Rerun both health checks. Keep additive database changes in place when the previous package supports them. If a database rollback is necessary, take a recovery point and use the matching rollback scripts from the release that introduced the changes. Evaluate the data impact using the [database standards](database-standards.md) and [recovery plan](recovery-plan.md).
