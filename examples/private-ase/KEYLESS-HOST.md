# Proposed keyless host storage for Logic Apps Standard on ASE v3

This design has no live result. The example still uses host 5.2, which writes storage
connection strings to a private Key Vault through ARM. Terraform state can still contain
the keys. The package account already uses user delegation and is independent of host storage.

## Scope and interface

Provide a separate AzAPI host path with the same per-app map and outputs used here.
Use `Microsoft.Web/sites` with kind `functionapp,workflowapp` on a dedicated ASE v3 plan.
Expose the [site API version](https://learn.microsoft.com/azure/templates/microsoft.web/2024-04-01/sites)
and `schema_validation_enabled` as inputs. Retain the plan ID, app IDs, host names,
principal IDs, storage account IDs and private connection outputs that callers use.

Default `keyless_host_storage` to true on a confirmed ASE v3 plan in that path. Let each
app opt out with `keyless_host_storage = false` to use the vault path. Require an explicit
plan type for a supplied plan ID. Reject keyless mode on Workflow Service Plans and reject
conflicting account keys, secret IDs, content share inputs and app settings. Check names
case-insensitively. Leave existing AzureRM sites on their present path until an explicit
migration has been tested.

## Provisioning order

1. Create a private account per app with shared keys disabled. Link blob, queue and table
   private endpoints and DNS before starting the site. Use the service URIs returned by the
   account. Private DNS resolves their normal host names.
2. Give each app its own user-assigned identity. At the account scope grant Storage Account
   Contributor, Storage Blob Data Owner, Storage Queue Data Contributor and Storage Table
   Data Contributor. Keep the site's system identity for DCR publishing, telemetry and
   workflow calls. Attach both identities at site creation.
3. Wait for the network and role assignments. Allow for RBAC propagation with bounded
   readiness checks. Create the site with Always On, `FUNCTIONS_WORKER_RUNTIME=dotnet`,
   the same ingress restrictions and telemetry settings, and the following storage settings.

   | Setting | Value |
   |---|---|
   | `AzureWebJobsStorage__credential` | `managedIdentity` |
   | `AzureWebJobsStorage__managedIdentityResourceId` | User-assigned identity resource ID |
   | `AzureWebJobsStorage__blobServiceUri` | Blob service URI |
   | `AzureWebJobsStorage__queueServiceUri` | Queue service URI |
   | `AzureWebJobsStorage__tableServiceUri` | Table service URI |

4. Omit `AzureWebJobsStorage`, `WEBSITE_CONTENTAZUREFILECONNECTIONSTRING`,
   `WEBSITE_CONTENTSHARE` and the Azure Files share and endpoint. Microsoft documents
   [managed identity for Standard on ASE v3](https://learn.microsoft.com/azure/logic-apps/create-single-tenant-workflows-azure-portal#set-up-managed-identity-access-to-your-storage-account)
   and [the content setting exemption on dedicated plans](https://learn.microsoft.com/azure/azure-functions/functions-app-settings#website_contentazurefileconnectionstring).
   Confirm that Standard can deploy and retain workflow content through a cold start on
   this configuration. Treat that as a live test condition.
5. Deploy through ARM ZipDeploy using the existing package module. Use a narrow response
   projection and keep credentials out of outputs. Check provider state separately for
   computed keys even when Azure rejects their use.

## Acceptance and migration

Mock both paths and test conflicting inputs and supplied plans. On a separately approved
fresh stack, verify both hosts start, all four workflows succeed and stateful history
survives a restart. Check storage diagnostics for OAuth and the absence of shared key
requests. Confirm private ingestion and peer calls, a second plan with no changes and a
clean destroy. Record any role or network failures without exposing identifiers or secrets.

Before converting an existing site, rehearse the state move or import on a disposable copy.
Require a reviewed plan with no replacement of the sites, plans or accounts. Preserve the
previous secret path until the identity checks pass. Retire the old grants and rotate
previously stored keys after migration. Protect historic state versions throughout.
