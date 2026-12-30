# Integration engine evaluation

## Decision

Use the custom worker for this synthetic exchange. The sender contract is a single HTTP endpoint with a bounded HL7 profile, and success depends on preserving the exact ACK across a retry, durably holding ambiguous records, and explaining decisions through repeatable tests. Those requirements fit one typed validation pipeline and one SQL transaction. Azure hosts and monitors the exchange, and Data Factory handles public reference data on its own cadence.

Revisit the engine choice if the exchange adds multiple partners, MLLP endpoints, several HL7 versions, or a larger group of interface operators. Those changes would raise the value of an engine with established healthcare connectors and a message operations console.

## Evaluation criteria

| Criterion | Rhapsody | Azure Integration Services | Custom worker |
| --- | --- | --- | --- |
| HL7 fit | Healthcare-focused tooling includes HL7 handling and filters. Verify the target edition and partner transport. | Azure can orchestrate and transport messages. The selected services still need a tested implementation of this project's v2.5.1 validation and ACK rules. | Delimiters, error locations, and timestamp fallbacks are explicit in code and tested against synthetic fixtures. |
| Acknowledgments and retries | Communication points and tracking map naturally to acknowledgments and resend workflows. The sender-scoped idempotency key still needs to be enforced at the durable write. | A synchronous gateway and backend can return an ACK after commit. A broker can extend downstream delivery, with a separate decision about which acknowledgment a sender gets and when. | The stored procedure atomically persists intake and ACK. Retries compare payload digests and return the recorded receipt. |
| Routing and operations | Visual routes, filters, error queues, and monitoring support interface operators. | Logic Apps and Azure Monitor give workflow and service visibility. A custom SQL backlog or operator tool handles this application's replay rules. | SQL views and the replay CLI cover the current hold rules. Additional operator workflows would require implementation. |
| Security and data boundaries | Evaluate deployment configuration, engine roles, message retention, and audit export in a vendor trial. | Entra identities, Key Vault, APIM, and Azure Monitor provide managed access and telemetry controls. | Data access is bounded by stored procedures and views. The team owns application parsing, retention, deployment, and security review. |
| Verification and change control | Demonstrate route promotion, repeatable configuration export, and automated partner fixtures in a trial. | Use infrastructure as code and deployment validation for service configuration, and contract tests for HL7 behavior. | Parser and route changes are reviewed as source. CI tests the stored procedure, replay, restore, and failure recovery together. |

[Rhapsody Integration Engine technical brochure](https://rhapsody.health/wp-content/uploads/2023/03/Product_brochure_Rhapsody-Integration-Engine_2023.pdf) · [Rhapsody message tracking reference](https://han.ne.gov/JAH/Rhapsody%20Integration%20Engine%202.4%20-%20Administration%20Manual.pdf#page=66) · [Microsoft Azure integration architecture](https://learn.microsoft.com/en-us/azure/architecture/integration/integration-get-started)

## Operational tradeoffs

### Rhapsody

Rhapsody's communication points are a strong fit for partner interfaces, and routes make it easier for operators to see validation, mapping, and routing in one flow. The Management Console provides message inspection and reprocessing, which can matter when an on-call analyst owns numerous feeds. A trial should trace a duplicate, conflicting control ID, and jurisdiction hold across the interface and database. It should establish how much of the report stays in engine archives, who can view those records, and how a failed downstream write affects the sender's ACK.

A procurement decision would need a vendor quote and the edition's supported connectors, environments, availability options, and support terms. Training and the labor required to migrate or test interfaces belong in the cost model.

### Azure integration services

API Management applies subscription authentication and a request limit. A Function implements the HL7 wire contract, and Azure SQL enforces transactional receipt. Logic Apps becomes useful when partner workflows require several connectors, manual steps, or coordinated downstream actions. Service Bus becomes useful when jurisdiction delivery needs an independent retry lifecycle. Either addition should preserve the acknowledgment boundary: the caller receives AA only after the agreed durable write.

Estimate total Azure cost from actual request volume, workflow executions, storage, monitoring retention, database usage, and data transfer. The current template uses bounded service options for a sandbox. Forecast charges with the selected regions and service tiers before scheduling regular loads or extending retention.

[Basic enterprise integration on Azure](https://learn.microsoft.com/en-us/azure/architecture/reference-architectures/enterprise-integration/) · [Message brokers and events on Azure](https://learn.microsoft.com/en-us/azure/architecture/example-scenario/integration/queues-events) · [Azure pricing calculator](https://azure.microsoft.com/en-us/pricing/calculator/)

### Custom worker

Custom code keeps validation and routing rules testable at the field level. The SQL transaction is also inspectable in isolation. Those are valuable properties for reproducing an ambiguous receipt, tracing an error to its field, and testing whether two simultaneous retries create one record. The tradeoff is ownership of the HL7 profile, operator tooling, and each new integration. This is manageable for the current synthetic workflow and should be reassessed before expanding to a production partner network.

## Proof-of-concept exit criteria

A candidate solution should take the same synthetic fixtures and demonstrate matching ACK and duplicate behavior, traceability from receipt to route or hold, and recovery from an unavailable database. An operator should also be able to resolve an unknown jurisdiction using approved permissions, and an observer should confirm that telemetry contains no patient fields. Evaluate onboarding time and operational effort with identical scenarios across the options.
