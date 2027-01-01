# SQL Managed Instance restore drill

The [standalone template](../infra/managed-instance.bicep) has `enableManagedInstance=false` by default. With the flag set, it requests four General Purpose Gen5 vCores, 64 GB of storage, and a delegated `/27` subnet with its own network security group and route table. Azure maintains the network rules and routes required by the service. The main application continues to use its Azure SQL Database.

The SQL resource uses `Microsoft.Sql/managedInstances@2025-01-01` with `pricingModel: 'Freemium'`. A supported subscription can claim one free instance for the first 12 months, with up to 720 vCore-hours per month. Azure stops the instance when the allowance is exhausted. Check offer eligibility and provision enough time for the instance to finish creating before scheduling the drill. [Free offer](https://learn.microsoft.com/en-us/azure/azure-sql/managed-instance/free-offer) · [Microsoft Bicep example](https://learn.microsoft.com/en-us/samples/azure/azure-quickstart-templates/sqlmi-free-offer/) · [Resource definition](https://learn.microsoft.com/en-us/azure/templates/microsoft.sql/2025-01-01/managedinstances)

## Provision the sandbox

Use the Exchange resource group or a separate dedicated group. Supply the user principal name and object ID of an Entra user in the same tenant. Azure requires an initial SQL administrator during provisioning. The template derives a password from a secure, randomly generated parameter and enables Entra-only authentication immediately afterward. The password is never returned. During provisioning, the optional public endpoint is restricted to the configured client address. The optional `clientIpv4` input enables the public SQL endpoint on TCP 3342 and opens the port to that single IPv4 address. With the parameter omitted, connect using an existing private network path on TCP 1433. [Entra-only authentication](https://learn.microsoft.com/en-us/azure/azure-sql/database/authentication-azure-ad-only-authentication) · [Connectivity architecture](https://learn.microsoft.com/en-us/azure/azure-sql/managed-instance/connectivity-architecture)

```bash
az deployment group create -g "$EXCHANGE_GROUP" -n exchange-managed-instance \
  --template-file infra/managed-instance.bicep \
  --parameters enableManagedInstance=true \
  "administratorName=$ENTRA_USER_PRINCIPAL_NAME" "administratorObjectId=$ENTRA_USER_OBJECT_ID"
```

For public access, append `"clientIpv4=$CLIENT_IPV4"` to the same command and copy the public hostname from the instance overview. For a repeat deployment against the same subnet, use the same instance name and set `createNetwork=false` so that the service-managed subnet configuration stays in place.

## Restore from URL

Upload a checksummed full backup of the synthetic Exchange database to a private Azure Blob container in the sandbox group. The container must be reachable from the managed instance. Create a short-lived read/list SAS scoped to the container. Connect as the Entra administrator, using encryption and server certificate validation. Use the container URL without the trailing slash as the credential name, and omit the leading `?` from the SAS. Substitute values interactively and keep the SAS out of source control and execution logs. [Native migration guide](https://learn.microsoft.com/en-us/azure/azure-sql/migration-guides/managed-instance/sql-server-to-managed-instance-guide) · [Restore quickstart](https://learn.microsoft.com/en-us/azure/azure-sql/managed-instance/restore-sample-database-quickstart)

```sql
USE master;
GO
CREATE CREDENTIAL [https://<account>.blob.core.windows.net/<container>]
WITH IDENTITY = 'SHARED ACCESS SIGNATURE', SECRET = '<short-lived SAS>';
GO
RESTORE FILELISTONLY FROM URL = 'https://<account>.blob.core.windows.net/<container>/Exchange.bak';
RESTORE DATABASE [ExchangeRestore] FROM URL = 'https://<account>.blob.core.windows.net/<container>/Exchange.bak';
GO
DBCC CHECKDB ([ExchangeRestore]) WITH NO_INFOMSGS;
SELECT COUNT_BIG(*) AS IntakeRows FROM ExchangeRestore.dbo.Intake;
DROP CREDENTIAL [https://<account>.blob.core.windows.net/<container>];
```

Compare the restored intake count and representative reports with the source. At the end of the drill, run [teardown.sh](../scripts/azure/teardown.sh) for the dedicated group. The script deletes the instance first and waits for its virtual cluster before deleting the group. [Virtual cluster deletion](https://learn.microsoft.com/en-us/azure/azure-sql/managed-instance/virtual-cluster-architecture)

## Run the restore on a SQL Server VM

The sandbox subscription has no Managed Instance quota. The same restore path runs on SQL Server 2022 Developer on an Azure VM with no inbound access. SQL Server on a VM leaves patching, networking, and backups to the operator, which Managed Instance handles.

1. Create the VM from the `sql2022-ws2022` Developer image with an empty network security group, and schedule automatic shutdown.
2. Create a storage account with two private containers. Upload a ZIP of the `config`, `changes`, and `drill` directories from `db` as `db.zip`.
3. Run [grant-system.ps1](../scripts/azure/sql-vm/grant-system.ps1) and then [restore-drill.ps1](../scripts/azure/sql-vm/restore-drill.ps1) with `az vm run-command create`. Pass both shared access signatures with `--protected-parameters`.
4. Check for `RESTORE DRILL PASSED`, and then delete the resource group.

The drill applies the schema, backs up 500,000 synthetic rows to Blob Storage, verifies and restores the backup, compares row counts and checksums, runs `DBCC CHECKDB`, and runs the full backup, log backup, and integrity jobs in SQL Server Agent.
