# Partner connections

## Onboard a sender

1. Agree on the synthetic MSH-4 namespace, including case. The certificate subject is descriptive. The registry binds the exact decoded MSH-4 namespace to each registered leaf.
2. Receive the public client leaf over a trusted channel. Confirm its SHA-256 fingerprint with the partner. Keep private keys on the client. For a local exercise, run `scripts/partners/issue-test-certificates.sh build/test-certs` to create a disposable test CA and leaf set.
3. Apply migration 004 and set `EXCHANGE_SQL` to an operator connection. Run `scripts/partners/registry.sh register SYNTHETIC-FACILITY build/test-certs/valid.pem`. The register command reads the leaf dates and SHA-256 fingerprint directly from the PEM or DER certificate. The intake role can only look up a supplied digest. The operator role can register, revoke, and report expiry. Registration and revocation write audit events with the certificate ID.
4. Post the synthetic report to the gateway with the APIM subscription key and the client certificate. For the repository smoke suite, set `EXCHANGE_CLIENT_CERT` and `EXCHANGE_CLIENT_KEY` to absolute PEM paths and run `scripts/azure/smoke.sh RESOURCE_GROUP`.

## Trust boundary

Consumption uses `properties.enableClientCertificate` to request the certificate at the gateway. The policy reads the TLS leaf from `context.Request.Certificate`, computes the SHA-256 fingerprint over its DER bytes, and replaces any inbound `x-exchange-certificate-sha256`. If the TLS certificate is absent, the policy removes the header. Consumption cannot install CA certificates for client certificate validation. The Functions worker checks the fingerprint against SQL and enforces the registered validity window, revocation, and MSH-4 binding.

APIM authenticates to the Function with a function-scoped key in Key Vault and overwrites `x-functions-key`. The Function host requires this key before calling the intake handler. Give partners only APIM subscription keys and keep Function and host keys accessible to trusted operators. A direct caller without a Function key cannot use a forged fingerprint. Azure enforces certificate admission by default. When explicitly set to `false` on a loopback development host, `EXCHANGE_REQUIRE_PARTNER_CERTIFICATE` lets existing fixtures bypass enrollment.

Microsoft Learn covers [Consumption certificate configuration](https://learn.microsoft.com/en-us/azure/templates/microsoft.apimanagement/2024-05-01/service), [request certificate behavior and CA limitations](https://learn.microsoft.com/en-us/azure/api-management/api-management-howto-mutual-certificates-for-clients), [policy expressions](https://learn.microsoft.com/en-us/azure/api-management/api-management-policy-expressions), [overriding request headers](https://learn.microsoft.com/en-us/azure/api-management/set-header-policy), and [Function access keys](https://learn.microsoft.com/en-us/azure/azure-functions/function-keys-how-to).

## Renew and revoke

Register a new leaf for the same MSH-4 namespace before the current leaf expires. During the overlap, test the new leaf independently while the old leaf remains active. After the partner switches, revoke the old leaf using `scripts/partners/registry.sh revoke SHA256_WITHOUT_COLONS`. Revocation is effective on the next lookup and leaves an audit trail. Register a new leaf after suspected compromise.

Run `scripts/partners/registry.sh expiring 14` to list active certificates expiring within 14 days. The command returns 3 if any match, 0 for an empty result, and another nonzero code for input or execution errors.

## SFTP batches

SFTP is off by default. To enable it, set `EXCHANGE_SFTP_PARTNERS_FILE` for the Azure deployment script. Supply a JSON array of entries with unique `container` and `username` names, the exact `facility`, and a partner `sshPublicKey`. Reserve `batch-results` for the worker. The deployment provisions the HNS account and local users and then subscribes the function after code publication. The SSH identity and container mapping authorize SFTP independently of the TLS registry.

Connect to `ACCOUNT.blob.core.windows.net` as `ACCOUNT.USERNAME`. Upload UTF-8 files with unique, immutable, lower-case `.hl7` file extensions. A file may hold up to 100 MSH-delimited messages and 2 MiB. The parser supports one optional BHS/BTS pair and enclosing FHS/FTS pair. The worker uses one [BlobCreated subscription with a SftpCommit filter](https://learn.microsoft.com/en-us/azure/event-grid/event-schema-blob-storage#sftp-events) across the partner containers. The Event Grid binding avoids needing a fixed BlobTrigger binding per partner container.

Find the acknowledgment in the private `batch-results` container under the sender container prefix. The result name is the uppercase SHA-256 of the event subject, a newline, and the event ETag. An operator with blob data access can retrieve it. Validation and sender errors reject the batch before any SQL writes. An intake conflict quarantines a copy and returns that message's stored error ACK. Other messages can commit in the same batch. Quarantine retains the original bytes for in-limit files. For oversized files, it records a marker and leaves the upload in place. The copy or marker is written before the ACK. Redelivery uses the existing file ACK or SQL's report-level deduplication after a partial failure. Give corrected files new names and corrected messages new MSH-10 IDs.

CI uses actual Azurite blobs and sends synthetic SFTP event envelopes to the local Function host because Azurite does not provide SFTP or Event Grid delivery.

## Troubleshoot a connection

Run `scripts/partners/Test-PartnerConnection.ps1` with the HTTPS gateway URL, leaf, private key, and optional test CA and expected registry thumbprint. It reports the local client chain, UTC dates, fingerprint, and negotiated TLS version. The TLS probe checks the gateway server certificate. A local client-chain failure can explain local setup errors without proving that Consumption rejected a registered leaf.

| Signal | Check |
| --- | --- |
| TLS error | Confirm the gateway host name and a trusted server chain. Confirm TLS 1.2 or 1.3 and that the issuer supplied the client certificate and key as a pair. The gateway may reject a connection before a Function response. |
| `MissingCertificate` | Configure the client to present the leaf. Check the Consumption certificate setting and gateway policy. The live Consumption gateway refuses these requests with its own 403 page before the worker sees them. |
| `UnknownCertificate` | Compare the SHA-256 leaf digest with the enrolled certificate. |
| `CertificateNotYetValid` or `ExpiredCertificate` | Compare the registry dates with UTC. Use the current leaf within its UTC validity window. |
| `RevokedCertificate` | Switch to the active replacement or contact the operator. |
| `WrongSender` | Check the MSH-4 namespace against the registry. Matching is case-sensitive. |
| SFTP upload has no ACK | Confirm the user/container mapping, the `.hl7` suffix, and the close of the upload. Inspect Event Grid delivery and Function logs. |
