# Disease report exchange

Disease report exchange receives synthetic HL7 v2.5.1 laboratory reports and assigns them to California health jurisdictions. It pairs a durable, retry-safe intake with a separate public reference dataset for comparing reported disease counts.

## Overview

This independent project uses fictional patients and facilities. Intake returns an HL7 application acknowledgment, stores the report in SQL Server, and places unresolved jurisdiction assignments or other exceptions in a manual-review queue.

The public reference file, [idbcounts.csv](data/reference/idbcounts.csv), is from the California Department of Public Health Infectious Diseases Branch dataset [Monthly Summary Reports of Selected California Reportable Diseases](https://publish.data.ca.gov/dataset/monthly-summary-reports-of-selected-california-reportable-diseases). The snapshot was downloaded from [data.chhs.ca.gov](https://data.chhs.ca.gov/dataset/monthly-summary-reports-of-selected-california-reportable-diseases) on December 30, 2026.

## Architecture

```mermaid
flowchart LR
    Lab[Synthetic lab] --> Gateway[API Management]
    Gateway --> Worker[Azure Functions]
    Lab --> SFTP[Optional SFTP batch drop]
    SFTP --> Worker
    Worker --> Core[HL7 validation and routing]
    Core --> SQL[(SQL Server or Azure SQL)]
    SQL --> Review[Manual review and replay]
    Review --> Logic[Optional Logic App callback]
    SQL --> Reports[Reporting views]
    CSV[Public counts CSV] --> ADF[Data Factory]
    ADF --> Blob[Private blob landing]
    Blob --> SQL
    CSV --> Spark[Databricks Delta notebook]
    Worker --> Monitor[Application Insights and alerts]
```

The GitHub Actions workflow exercises Functions directly against SQL Server 2022 and Azurite. In Azure, API Management fronts the Functions app, Data Factory handles the public reference feed, and managed identities authenticate to storage, telemetry, and SQL.

The system ran in temporary Azure resource groups on January 1, 2027, and an Azure DevOps release promoted one artifact from test to production after manual approval. The [test report](docs/test-report.md#live-azure-checks) lists the live results and the defects they exposed. To repeat the run, sign in with Azure CLI, set `EXCHANGE_OPERATOR_EMAIL` and `EXCHANGE_DEPLOY_IPV4`, and use the [deployment](scripts/azure/deploy.sh), [gateway smoke](scripts/azure/smoke.sh), and [teardown](scripts/azure/teardown.sh) scripts. See the [cost estimate](scripts/azure/estimate.md).

See the [partner onboarding and renewal guide](docs/partner-connections.md), [manual review workflow](docs/review-workflow.md), and [release pipeline](docs/release-pipeline.md).

## Design decisions

- SQL preserves the original acknowledgment for each sender and control ID. It commits the intake, normalized rows, and any manual-review item together. The same ID with changed content is recorded as a conflict.
- The jurisdiction decision uses residence county, with eligible cities taking precedence within their county. A valid report with an unmapped county receives an acknowledgment after the queue item commits.
- A reference load stages and checks rows before moving the current snapshot pointer. Counts retain nulls and source annotations. State discrepancies include the known jurisdiction sum and the number of missing values.
- Application logs record a synthetic control ID and an outcome for intake. SQL stores the synthetic message and canonical data under role-based access.

See the [interface specification](docs/interface-specification.md) and [database standards](docs/database-standards.md).

## Getting started

### Prerequisites

Use the .NET 10 SDK. The integration workflow uses SQL Server 2022 with SQL Server Agent, Node.js with Azure Functions Core Tools v4 and Azurite, and PowerShell 7. Local Bicep checks use the Bicep CLI. The Spark checks use a Python venv and JDK 21.

### Run

Set `EXCHANGE_SQL` to a connection string for a provisioned database. Use a database administrator for migrations and the intake/reference roles for the local Functions runtime.

```bash
scripts/dotnet.sh build -warnaserror
scripts/dotnet.sh run --no-build --project src/Exchange.Cli -- migrate db
scripts/dotnet.sh run --no-build --project src/Exchange.Cli -- load data/reference/idbcounts.csv
```

For a loopback-only parser exercise, set `EXCHANGE_REQUIRE_PARTNER_CERTIFICATE=false`. To test certificate admission, leave the default in place, register a test leaf, and supply its SHA-256 fingerprint to the local Function host as described in the [partner guide](docs/partner-connections.md). With Azurite running, set `AzureWebJobsStorage=UseDevelopmentStorage=true` and `FUNCTIONS_WORKER_RUNTIME=dotnet-isolated`. From the repository root, start Functions and post the synthetic report.

```bash
npx --yes --package azure-functions-core-tools@4 func start --no-build \
  --script-root "$PWD/src/Exchange.Functions/bin/Debug/net10.0"
```

```bash
curl -i -H 'Content-Type: application/hl7-v2' \
  --data-binary @data/synthetic/report.hl7 http://127.0.0.1:7071/api/reports
```

An operator can assign a jurisdiction to an open manual-review item through the replay procedure or CLI.

```bash
scripts/dotnet.sh run --no-build --project src/Exchange.Cli -- replay 1 Alameda
```

### Test

Run `scripts/dotnet.sh test` for parser, validation, routing, and legacy parity checks. Run `scripts/smoke.sh` against an active Functions app. The [CI workflow](.github/workflows/ci.yml) provisions SQL Server and runs migration, role, load, query tuning, point-in-time restore, SQL Agent, partner admission, SFTP batch, health, and blocking checks. See the [test report](docs/test-report.md) for evidence and acceptance criteria.

## Results

These figures come from a [GitHub Actions run](https://github.com/evwalt/disease-report-exchange/actions/runs/52827826378) on December 30, 2026. Timings vary with the runner.

| Evidence | Result |
| --- | --- |
| Baseline and tuned logical reads | 5,427 to 5 on 200,000 synthetic rows, with matching results |
| Restore elapsed time and checksum comparison | 500,000 synthetic rows recovered in 13.8 seconds, with matching row count and checksum and a clean `DBCC CHECKDB` |
| State and jurisdiction discrepancies | 4,550 rows loaded. Of 650 comparison groups, 20 show a nonzero difference and 616 cannot be compared because the jurisdiction or state value is missing. |
| Blocked intake recovery time | 9 seconds from induced lock to verified recovery, with both reports stored once |

## Roadmap

- Run the [SQL Managed Instance template](docs/managed-instance.md) in a subscription with quota for it.
- Run the notebook on Databricks against the public CSV in a governed volume and verify the Delta tables and reconciliation.
- Add a jurisdiction delivery connector with an agreed transport, acknowledgment policy, and delivery SLO.

## Repository structure

| Path | Contents |
| --- | --- |
| `src/` | HL7 parser, SQL access, Functions worker, CLI, and VB.NET flat-file parser |
| `tests/` | xUnit tests |
| `db/` | Versioned SQL, rollback scripts, server and Agent config, and restore drill |
| `data/` | Public counts and synthetic report fixtures |
| `infra/` | Azure infrastructure, partner gateway, and optional workflow and managed instance |
| `pipelines/` | Azure DevOps build, security, and release templates |
| `monitoring/` | KQL for the workbook and alerts |
| `scripts/` | SQL, smoke, health, fault injection, and Azure operations |
| `databricks/` | Delta notebook source and Spark transformation tests |
| `docs/` | Interface, requirements, operations, and evaluation |
