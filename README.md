<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform AzAPI Logic App Standard Workflows

Logic App **Standard** workflow content as code: workflows rendered from portal-shaped templates by
`templatefile`, packaged with `connections.json` and `host.json`, and deployed through the ARM
ZipDeploy extension, so a content change plans before it applies and needs no publishing profile.

---

## Overview

This is the Standard counterpart to
[`terraform-azapi-logic-app-workflow`](https://github.com/libre-devops/terraform-azapi-logic-app-workflow),
and it is deliberately **not** a port of it, because the platform is not the same underneath.

> **On Standard, a workflow is not an ARM resource.** There is no `Microsoft.Web/sites/workflows`
> type. A workflow is a file, `<name>/workflow.json`, inside a package the Functions host loads
> alongside `connections.json` and `host.json`.

So the Consumption module's whole shape (one PUT per workflow, per-workflow lifecycle, `deploy_tier`
ordering) has no equivalent here, and imitating it would be a lie about the platform.

What **is** an ARM resource is the deployment: `Microsoft.Web/sites/extensions` named `ZipDeploy`,
carrying a `packageUri` the platform fetches. That is why this module is azapi rather than a shell
script, and it buys two things that matter:

- **No publishing profile.** ZipDeploy through ARM is a control-plane call, so basic authentication
  can stay disabled on the site. The `azurerm` `zip_deploy_file` path needs the basic-auth
  publishing profile, which is why the Libre DevOps function app modules disable it and tell you to
  push from outside Terraform.
- **It plans.** The package hash is in the plan, so a content change is visible before apply, and
  the hash is the promotion and rollback record.

### What carries over from Consumption, and what does not

| | Consumption module | This module |
|---|---|---|
| Export you start from | portal **code view** | portal **Download app content** zip |
| Artefact | one definition | `workflow.json` per workflow, plus `connections.json` and `host.json` |
| Deployed by | one PUT to `Microsoft.Logic/workflows` | one package, one ZipDeploy extension |
| `templatefile` token contract | identical | identical |
| Ordering | `deploy_tier` | not needed: one package, loaded together |
| Lifecycle | per workflow create/update/destroy | whole-app content replace |
| Parameter values | ARM body `parameters` | app settings and `@appsetting()`, owned by the host |
| Secrets | `sensitive_body` | app settings or Key Vault references, owned by the host |
| Connections | V1, no access policies | V2, access policies **required** |

### It owns content, never the host

The plan, storage account and site come from
[`libre-devops/logic-app-standard/azurerm`](https://registry.terraform.io/modules/libre-devops/logic-app-standard/azurerm)
or your own configuration. Two reasons, both practical: the host module is mature and duplicating it
to make one call look tidier is a bad trade, and app settings have exactly one owner. A content
module that also wrote `WEBSITE_RUN_FROM_PACKAGE` would fight the host module over the same
attribute on every apply. ZipDeploy touches no app settings at all, which is the other reason to
prefer it.

## Usage

```hcl
module "logic_app_workflows" {
  source  = "libre-devops/logic-app-standard-workflows/azapi"
  version = "~> 5.2"

  logic_app_id = module.logic_app_standard.logic_app_ids["logic-ldo-uks-prd-01"]

  # A deployment-package account of its own (libre-devops/storage-account 5.1 or later, which
  # also creates the container), never the app's runtime storage. Whatever runs Terraform needs
  # Storage Blob Data Contributor on it.
  package_storage = {
    storage_account_id = module.package_storage.ids["stldouksprdpkg001"]
    container_name     = module.package_storage.containers["stldouksprdpkg001/deployments"].name
  }

  # V2 connections with an access policy for the app's identity, from
  # libre-devops/api-connection/azapi 5.1 or later: its standard_managed_api_connections output
  # is this variable's shape, and it waits for the access policies.
  managed_api_connections = module.api_connection.standard_managed_api_connections

  workflows = {
    "incident-ack" = {
      definition = templatefile("${path.module}/templates/incident-ack.json.tftpl", {
        workspace_id = module.law.workspace_ids["log-ldo-uks-prd-001"]
      })
    }
  }
}
```

## Examples

- [`examples/minimal`](./examples/minimal): one Logic App on a WS1 plan, one workflow, the package
  account from the storage-account module. The CI self-test applies and destroys it.
- [`examples/private-ase`](./examples/private-ase): two Logic Apps on an internal App Service
  Environment v3 with private runtime storage, a private package fetch, a private DCE behind an
  Azure Monitor private link scope, an app-to-app call over the ASE's internal load balancer, NSGs
  and a network security perimeter, all from libre-devops modules. `ase_mode = "external"` proves
  a Microsoft Sentinel playbook on the ASE instead: an external ASE whose apps admit only the
  `AzureSentinel` service tag, with storage, the package fetch and the DCE still private. Not in the
  self-test: an ASE takes hours to create and bills from the first hour. Its README has the cost,
  the reasons for an ASE and the commands that verify a run.

## The deployment package

Use a separate account for deployment artefacts. The runner uploads a content-addressed zip to
an existing private container. The app fetches that blob over HTTPS with a read-only shared
access signature (SAS). Set `storage_use_azuread = true` on the AzureRM provider so the upload
uses the runner's Entra identity. Both examples grant Storage Blob Data Contributor on the
account. A new role assignment can take several minutes to take effect.

## Choosing the package SAS

| Runner | Configuration | Permissions and trade-off |
|---|---|---|
| Local shell or GitHub Actions with Azure CLI | `package_storage.sas_type = "user_delegation"` (default) | Sign in with `az login` or `azure/login` as the Terraform identity. Storage Blob Data Contributor at **account scope** covers upload and delegation. Shared keys can stay off. |
| HCP Terraform or an image without Azure CLI | `package_storage.sas_type = "service"` | Enable shared key access on the package account. In addition to upload rights, grant `Microsoft.Storage/storageAccounts/read` and `Microsoft.Storage/storageAccounts/listServiceSas/action`. ARM signs the SAS with the account key. |
| A pipeline that already stages the zip | Set `package_uri` and omit `package_storage` | The caller supplies a reachable HTTPS URL and controls its lifetime. Terraform stores the supplied URI, including any credentials, in state. |

The default uses [Azure CLI user delegation](https://learn.microsoft.com/azure/storage/blobs/storage-blob-user-delegation-sas-create-cli):
`az storage blob generate-sas --account-name <account> --container-name <container> --name <blob> --as-user --auth-mode login`.
A container-scoped grant alone cannot request a delegation key. The default lifetime is two
hours from apply. Set `sas_expiry_hours` on `package_storage` to change it. User delegation
keys have a maximum lifetime of seven days.

Both built-in signers run as ephemeral resources. The signed URL goes into AzAPI's write-only
`sensitive_body`. The blob name versions that field and the trigger stores the plain URL and API
version. An unchanged plan can request a short-lived signature without redeploying the app.
Treat provider debug output as confidential.

## Private networking

Two different callers reach the package, over two different paths, and each has its own needs.

| Step | Who | Path | Needs |
|---|---|---|---|
| Upload the blob | whatever runs Terraform | storage data plane (`blob.core.windows.net`) | a network path to the account's blob endpoint, and a data-plane role |
| Request a user delegation key | Azure CLI on the runner | Blob data plane | The same network path as the upload and account-level permission |
| Request a service SAS or start ZipDeploy | Terraform | ARM control plane | ARM permissions on the account or app |
| Fetch the package | the Logic App's workers | storage data plane, from the app | a network path from the app to the account's blob endpoint |

So, for a package account behind a private endpoint (public network access off):

1. **The runner must be inside the network.** A hosted runner on the public internet cannot write
   the blob, whatever the bypass says: the `AzureServices` bypass covers trusted Azure services, not
   your CI agent. That was proven the hard way (see Status). Use a self-hosted runner or agent in a
   VNet that resolves `privatelink.blob.core.windows.net` to the private endpoint, with
   `storage_use_azuread = true` and Storage Blob Data Contributor, or allow-list the runner's egress
   IP on the account's firewall instead of a private endpoint.
2. **The app must reach the account.** The fetch comes from the app's workers, so on a Workflow
   Standard plan it goes out through VNet integration: route all traffic through the VNet
   (`vnet_route_all_enabled`, which the host module's `private_storage` turns on), and make sure the
   integration subnet resolves the package account's blob private endpoint, normally by linking the
   same `privatelink.blob.core.windows.net` zone to that VNet. On an App Service Environment v3 the
   app is already in the ASE's VNet and needs the same DNS. A blob private endpoint for the package
   account is enough; it needs no file, queue or table endpoints.
3. **Starting ZipDeploy uses ARM.** The runner needs no route to the app or to `scm`.
   The default signer uses the same blob endpoint as the upload.

The runtime account is a separate matter, handled by the host module's `private_storage` (its four
private endpoints, the content share, VNet integration).

### App Service Environment v3

The [`private-ase`](./examples/private-ase) example puts all three steps behind private endpoints
on an internal ASE v3, and shows what is left public and why.

- **Private.** The apps have no public endpoint: they and their scm sites answer on the ASE's
  internal load balancer, through a `<ase>.appserviceenvironment.net` zone linked to the VNet. Each
  app's runtime account has public access off and four private endpoints. The package account has a
  blob private endpoint, so the fetch (step 2) never leaves the VNet; an app on an ASE needs no VNet
  integration or route-all for that, only the `privatelink.blob.core.windows.net` zone. Monitoring
  goes through an Azure Monitor private link scope with private-only ingestion.
- **Still public, and only for the runner.** The package upload (step 1) is a data-plane write from
  wherever Terraform runs. With `allow_runner_ip = true` (the default) the package account admits
  the runner's egress IP and nothing else: firewall default Deny, no `AzureServices` bypass, and a
  network security perimeter whose one inbound rule is that IP. The perimeter's rule also lets the
  runner query the workspace for the proof. The default signer also uses the blob endpoint.
  ZipDeploy itself uses ARM.
- **Runners inside the VNet remove it.** Set `allow_runner_ip = false` and pass the runner's
  subnet in `runner_address_prefixes`: the package account's public endpoint is then off, the
  perimeter has no inbound rule, and the private endpoint subnet's NSG admits the runner on 443. The
  runner's network must resolve `privatelink.blob.core.windows.net` to the private endpoint.

The [internal ASE runs](examples/private-ase/README.md#live-runs) used a service SAS. A live
test with shared keys off is still needed to verify that ZipDeploy accepts a user delegation SAS.

## Application Insights telemetry

`app_insights_enhanced_telemetry = true` adds Microsoft's enhanced telemetry switch to the default
`host.json`:

```json
{ "extensions": { "workflow": { "Settings": { "Runtime.ApplicationInsightTelemetryVersion": "v2" } } } }
```

The enhanced format records trigger and action types, retries and exceptions in their own fields,
and supports filtering at the source. It needs the app connected to Application Insights (the host
module's `app_insights_connection_string`) and the Functions v4 runtime. Off by default; turning it
on or off changes `host.json`, so the package is deployed again. With your own `host_json`, set the
key there: the flag is rejected alongside a custom `host_json` rather than silently doing nothing.

## Upgrading from 5.1.x to 5.2.0

- Run `terraform init` for AzAPI 2.11 or later and `hashicorp/local` 2.7 or later. Terraform may
  still install `hashicorp/time` to retire the old `time_static.sas` from state.
- Grant the runner Storage Blob Data Contributor on the package account and sign in with
  Azure CLI. The default no longer requires `listServiceSas/action`. For a runner without the
  CLI, select `sas_type = "service"` explicitly before upgrading.
- The deployment trigger changes shape. Expect one deployment of the existing zip. The
  `package_uri` output for a built zip now contains only the blob URL. Update callers that
  relied on its previous token. Protect older state versions that may still contain signed URLs.
- The minimal example now creates its container through the storage module. For an existing
  example stack, back up the state and move the container before applying. Substitute the
  actual package account name for `ACCOUNT` and check the plan for unexpected replacements.

  ```bash
  terraform state mv azurerm_storage_container.packages 'module.package_storage.azurerm_storage_container.this["ACCOUNT/deployments"]'
  ```

## Upgrading from 5.0.x to 5.1.0

- **The package SAS changes source.** 5.0.x read the storage account through the
  `azurerm_storage_account` data source (which puts its keys and connection strings in state) and
  signed a container-scoped SAS with the key locally. 5.1.0 asks the storage resource provider for a
  blob-scoped SAS through `azapi_resource_action` (`listServiceSas`). Both data sources leave state
  on their own; nothing to move.
- **The deployment is now an action, and 5.0.x deploys never finished.** 5.0.x declared ZipDeploy
  as `azapi_resource.deploy`. ARM has no GET route for `sites/extensions/ZipDeploy`, and
  `azapi_resource` reads every resource back after creating it, so a 5.0.x apply landed the content
  in seconds and then failed after azapi's 30 minute retry of a 404. 5.1.0 sends the same PUT as
  `azapi_resource_action.deploy`, polls it to the deployment record and fails the apply if that
  record says `Failed`. A `removed` block forgets the old address without a DELETE, so nothing is
  needed in state. `deployment_id` is now the extension id the deployment is sent to, and the new
  `deployment_status` output carries the record (`provisioningState`, `status`, `end_time`).
- **The first apply after the upgrade deploys the same package once more.** The new SAS is a
  different string, so the `packageUri` changes, `terraform_data.package_version` is replaced and,
  through `replace_triggered_by`, the ZipDeploy extension runs again with the content you already
  have. After that, an unchanged package plans no change, as before.
- **Permissions.** Whatever runs Terraform now needs `Microsoft.Storage/storageAccounts/read` and
  `listServiceSas/action` on the package account, and no longer needs `listKeys/action` for the SAS
  (the blob upload still does, unless the azurerm provider has `storage_use_azuread = true`).
- **Two new plan-time errors.** A package account with shared key access off now fails the plan. It
  never worked (the platform cannot use the SAS), but 5.0.x let it reach the deploy. A workflow
  that declares the Consumption `$connections` parameter or reads it with
  `parameters('$connections')` also fails the plan, naming the workflow; it would have deployed and
  then failed on its first run.
- **New inputs.** `storage_api_version` (default `2025-01-01`) for the account read and the SAS
  action, and `app_insights_enhanced_telemetry` (default `false`). The azapi floor stays 2.5.0.
- **`managed_api_connections` gains three optional fields.** `identity_id`, `target_audience` and
  `target_identity_id` write the user-assigned identity and the `connectionProperties` block
  Microsoft documents (see [Two authentication blocks](#two-authentication-blocks)). Entries that
  set none of them write exactly the 5.0.x `connections.json`, so the package does not change.

## Upgrading from 1.x

Version 5.0.0 follows the Libre DevOps convention that a module's major version matches the
azurerm major it requires: 1.x required azurerm 4, and 5.x requires azurerm `>= 5.0.0, < 6.0.0`.
Nothing else changes for a caller. The module's azurerm resources were already on their azurerm 5
form (the package blob is addressed by `storage_container_id`), and azurerm 5 changed nothing in
the storage account and SAS data sources it reads. The calling stack's provider block needs
`Microsoft.Storage` and `Microsoft.Web` in `resource_providers_to_register`, since azurerm 5
registers none by default, and the host module moves to `~> 5.0` alongside.

## Authoring: the same round trip as Consumption

1. Build it in the designer.
2. **Download app content** from the app's Overview blade, or copy one workflow's code view.
3. Paste each workflow into `templates/<name>.json.tftpl`.
4. Ctrl+F the values Terraform owns into `${tokens}`.
5. Plan.

Both shapes paste in unchanged: a Standard `workflow.json` (`{"definition": {...}, "kind": ...}`)
and a bare definition. A definition has no top-level `definition` key of its own, so the unwrap is
unambiguous, and the definition itself is never reshaped, which is what keeps a committed template
diffable against a fresh export.

Point your editor at the
[annotated WDL schema](https://github.com/libre-devops/terraform-azapi-logic-app-workflow/tree/main/schema)
while you write: it validates the `definition` block of a Standard `workflow.json` too, and unlike
the published schema it does not redline correct code.

### Pasting a Consumption workflow

Built-in triggers and actions (HTTP, Recurrence, Compose, conditions, loops) paste across unchanged.
Managed connector actions do not. Consumption declares a `$connections` parameter and each action
reads it with `@parameters('$connections')['office365']['connectionId']`; Standard has no such
parameter, and an action names its connection with `"connection": {"referenceName": "office365"}`,
backed by an entry in `managed_api_connections`. The Consumption shape would plan, deploy and then
fail on the first run, so the plan rejects any workflow that declares `$connections` or reads it
with `parameters('$connections')`, and names the workflow. The word on its own, in text, is allowed.

## The connections.json trap

Locally, Visual Studio Code writes managed API connections with a `Raw` scheme and an appsetting
key. **Azure expects `ManagedServiceIdentity`.** Releasing the local shape unchanged is the classic
Standard deployment failure, so `managed_identity_auth` (default `true`) writes the Azure format for
you.

Standard uses **V2** connections, which **require** an access policy granting the app's identity
access; Microsoft documents access policies for Standard (V2) connections only. This module does
not create those policies: they belong with the connection, not with the content.
[`libre-devops/api-connection/azapi`](https://registry.terraform.io/modules/libre-devops/api-connection/azapi)
5.1 or later creates V2 connections and their policies, and its `standard_managed_api_connections`
output can be passed to `managed_api_connections` as it is.

### Two authentication blocks

Microsoft's `connections.json` entry has two, and they answer different questions:

- **`authentication`**: how the app reaches the connection's token store. `managed_identity_auth`
  writes `ManagedServiceIdentity`; `identity_id` adds a user-assigned identity, and without one the
  platform uses the app's system-assigned identity.
- **`connectionProperties.authentication`**: how the connection reaches its target, for a
  connection whose own authentication is a managed identity (Key Vault, Blob, Service Bus, Monitor
  Logs and so on). Set `target_audience` to the target's resource URL to write it, and
  `target_identity_id` for a user-assigned identity. Without this block a managed identity
  connection can fail with a 401 from the target.

```hcl
  managed_api_connections = {
    for k, c in module.api_connection.standard_managed_api_connections : k => merge(c,
      k == "keyvault" ? { target_audience = "https://vault.azure.net" } : {},
    )
  }
```

A connection that sets neither field writes exactly the 5.0 entry. See
[Authenticate with managed identities](https://learn.microsoft.com/azure/logic-apps/authenticate-with-managed-identity)
(Standard tab) for both blocks.

## Guard rails

Validation checks JSON, workflow names and triggers, Consumption connection references and the
signing method. The service path checks shared key access. The CLI path fails with the CLI's own
error when `az` exits non-zero, and rejects empty output. Checks warn about unused connections,
key authentication, Stateless workflows, long signature lifetimes and packages over 100 MB.

## Developing

```bash
terraform init -backend=false && terraform test    # offline: mocked providers, no Azure, no cost
terraform fmt -recursive -check
tflint --recursive
trivy config --skip-dirs '**/.terraform/**' .
```

The 29 offline cases cover both signers, failed CLI calls, disabled shared keys, staged URLs,
deployment versions, workflow packaging, authentication and telemetry. Mocked tests check the
request options and stored metadata. Only a live deployment can confirm the platform fetch.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| `AVD-AZU-0012` | `azurerm_storage_account` in `libre-devops/logic-app-standard/azurerm` | Storage account network rules default action should be Deny | Raised against the **dependency** host module this module composes with and does not own. Trivy follows registry module sources, so a finding inside the host module surfaces here even though nothing in this repository declares that resource. The host module carries its own documented waiver for the same id, and its reasoning holds: a Logic App Standard reaches its runtime storage from platform ranges, so deny-by-default without private endpoints would break the app; the working lockdown is VNet integration plus private endpoints, which its `private_storage` mode wires once the caller provides that topology. Scoped to downloaded module paths only, so it can never mask a finding in this repository's own code. |
| `AVD-AZU-0012` | the example's deployment-package account (`libre-devops/storage-account/azurerm`) in `examples/` | Storage account network rules default action should be Deny | The minimal example's deployment-package account sets `network_rules.default_action = "Allow"` on purpose. An earlier version set Deny with the `AzureServices` bypass and the live self-test failed with a 403 writing the package blob: the bypass covers the platform fetching the package, not the runner writing it. The working lockdowns are caller topology (an `ip_rules` allow-list of the runner's egress IP, or a blob private endpoint with a runner inside the VNet), described under Private networking. Scoped to `examples/` only. |
| `AVD-AZU-0010` | the `private-ase` example's deployment-package account (`libre-devops/storage-account/azurerm`) | Storage account network rules should allow the trusted Microsoft services bypass | The example sets `bypass = ["None"]` on purpose: nothing relies on a trusted-service exception. The ASE apps fetch the package through the account's blob private endpoint, the runner writes it from the one allow-listed IP (or from inside the VNet), and `listServiceSas` is a management-plane call. The account also sits in a network security perimeter in Enforced mode, where Microsoft documents that trusted-service exceptions are not honoured. Scoped to downloaded module paths only. |

## Status

The [private ASE example](examples/private-ase/README.md#live-runs) records three internal
attempts. The earlier minimal example below used the service SAS path.

The live run used the minimal example in the Libre DevOps test subscription, in UK West, with this
module and the host module's 5.1.0 code. UK South was not usable: the subscription's App Service
"Total Regional VMs" quota there is 0, which is what stopped the August 2026 attempt. From an empty
resource group:

- **A clean apply** created all 11 resources in 162 seconds: the WS1 plan, the Logic App, both
  storage accounts, the package blob, the `listServiceSas` SAS and the deployment, which took 37
  seconds and ended with the record `Succeeded` (Kudu status 4).
- **The content landed and ran.** The platform fetched the package with the `listServiceSas` token,
  the workflow was listed `Healthy`, a fired trigger produced a `Succeeded` run, and the deployed
  `workflow.json` carried the `templatefile` value.
- **A re-plan** showed no change in this module.
- **A content change** produced a new blob, a new SAS and a new deployment (31 seconds), and the new
  text was in the deployed `workflow.json`.
- **A package that does not exist** failed the apply with the record `Failed`, and the existing
  workflow stayed in place and `Healthy`.
- **Destroy** removed everything, and the resource group was gone afterwards.

The run found one defect, fixed in 5.1.0: up to 5.0.x every apply deployed the content and then
failed after a 30 minute timeout (see Upgrading from 5.0.x to 5.1.0).

The August 2026 attempt stopped before the host existed, for two reasons: the example's package
account denied the runner that writes the blob (fixed; see the comment in
`examples/minimal/main.tf`), and the UK South quota above.

Not run live: a package account behind a private endpoint, the fetch over VNet integration, an App
Service Environment v3 (the `private-ase` example is validated and planned, 104 resources in
internal mode and 111 in external mode, but not applied), and the `app_insights_enhanced_telemetry`
setting.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_archive"></a> [archive](#requirement\_archive) | >= 2.4.0, < 3.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.11.0, < 3.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |
| <a name="requirement_local"></a> [local](#requirement\_local) | >= 2.7.0, < 3.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_archive"></a> [archive](#provider\_archive) | 2.8.0 |
| <a name="provider_azapi"></a> [azapi](#provider\_azapi) | 2.12.0 |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | 5.16.0 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [azapi_resource_action.deploy](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource_action) | resource |
| [azurerm_storage_blob.package](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/storage_blob) | resource |
| [terraform_data.package_version](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [archive_file.package](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [azapi_resource.package_account](https://registry.terraform.io/providers/Azure/azapi/latest/docs/data-sources/resource) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_api_version"></a> [api\_version](#input\_api\_version) | API version for the Microsoft.Web/sites/extensions deployment resource. | `string` | `"2024-04-01"` | no |
| <a name="input_app_insights_enhanced_telemetry"></a> [app\_insights\_enhanced\_telemetry](#input\_app\_insights\_enhanced\_telemetry) | Adds extensions.workflow.Settings."Runtime.ApplicationInsightTelemetryVersion" = "v2" to the default host.json, which switches the app's Application Insights telemetry to Microsoft's enhanced format (trigger and action types, retries, exceptions, filtering at the source). Needs the app connected to Application Insights. Changing it changes the package, so the content is deployed again. Off by default; with your own host\_json, set the key there instead. | `bool` | `false` | no |
| <a name="input_extra_files"></a> [extra\_files](#input\_extra\_files) | Extra files placed in the package, keyed by path relative to the package root, value is the file content. Use for artifacts a workflow references, such as a Liquid map or an XSLT. Keys may contain forward slashes to nest. | `map(string)` | `{}` | no |
| <a name="input_host_json"></a> [host\_json](#input\_host\_json) | host.json content, as a string. Defaults to the extension bundle host.json a Standard project is scaffolded with. Override to pin a different bundle range or to set runtime options. | `string` | `null` | no |
| <a name="input_logic_app_id"></a> [logic\_app\_id](#input\_logic\_app\_id) | Resource id of the EXISTING Logic App Standard site the workflows deploy into (Microsoft.Web/sites). This module owns content, never the host: the plan, storage account and site come from libre-devops/logic-app-standard/azurerm or your own configuration. | `string` | n/a | yes |
| <a name="input_managed_api_connections"></a> [managed\_api\_connections](#input\_managed\_api\_connections) | Managed API connections written into connections.json, keyed by the name the workflows<br/>reference. Standard is not Consumption here, and the differences bite:<br/><br/>  - Standard uses V2 connections, and every one needs an access policy granting the app's<br/>    identity access; Microsoft documents access policies for Standard (V2) connections only.<br/>    This module does not create those policies: they belong with the connection, not with<br/>    the content (libre-devops/api-connection/azapi 5.1.0 creates them, and its<br/>    standard\_managed\_api\_connections output feeds this variable directly).<br/>  - The authentication block must be the AZURE format, not the Visual Studio Code format.<br/>    managed\_identity\_auth writes {"type": "ManagedServiceIdentity"}, which is what Azure<br/>    expects; the local VS Code shape (Raw plus an appsetting key) must be converted before<br/>    release, and forgetting is the classic Standard deployment failure.<br/><br/>Two authentication blocks, as Microsoft's connections.json has them:<br/><br/>  - authentication: how the app reaches the connection's token store. identity\_id names a<br/>    user-assigned identity for it; null uses the app's system-assigned identity.<br/>  - connectionProperties.authentication: how the connection reaches its target, for a<br/>    connection whose own authentication is a managed identity (Key Vault, Blob, Service Bus<br/>    and so on). Set target\_audience to the target's resource URL (for example<br/>    "https://vault.azure.net") to write it; target\_identity\_id names a user-assigned identity<br/>    for it, null uses the system-assigned one. Without it a managed identity connection can<br/>    fail with a 401 from the target. | <pre>map(object({<br/>    connection_id          = string<br/>    managed_api_id         = string<br/>    connection_runtime_url = string<br/>    managed_identity_auth  = optional(bool, true)<br/>    identity_id            = optional(string)<br/>    target_audience        = optional(string)<br/>    target_identity_id     = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_package_blob_prefix"></a> [package\_blob\_prefix](#input\_package\_blob\_prefix) | Prefix for the package blob name inside the container. The content hash is always appended, so a content change is a new blob and the deploy is re-triggered. | `string` | `"logic-app-standard"` | no |
| <a name="input_package_output_path"></a> [package\_output\_path](#input\_package\_output\_path) | Where the built zip is written locally before upload. Defaults to the root module's .terraform directory, which is already gitignored and already ephemeral. | `string` | `null` | no |
| <a name="input_package_storage"></a> [package\_storage](#input\_package\_storage) | Supply storage\_account\_id and an existing private container\_name on a separate package<br/>account. The runner needs access to its blob endpoint and permission to upload.<br/>sas\_type defaults to "user\_delegation". Sign in to the Azure CLI as the Terraform identity<br/>and grant Storage Blob Data Contributor at account scope. Shared key access can stay off.<br/>Use "service" on runners without the CLI. This needs shared key access enabled and the<br/>Microsoft.Storage/storageAccounts/read and listServiceSas/action permissions on the account.<br/>Both signatures allow HTTPS reads of one blob. sas\_expiry\_hours defaults to two hours.<br/>Leave null and set package\_uri instead if you stage the package yourself. | <pre>object({<br/>    storage_account_id = string<br/>    container_name     = string<br/>    sas_expiry_hours   = optional(number, 2)<br/>    sas_type           = optional(string, "user_delegation")<br/>  })</pre> | `null` | no |
| <a name="input_package_uri"></a> [package\_uri](#input\_package\_uri) | A URI the platform can GET the package from, when you stage it yourself. Mutually exclusive with package\_storage: the module then deploys this URI and builds nothing. | `string` | `null` | no |
| <a name="input_service_provider_connections"></a> [service\_provider\_connections](#input\_service\_provider\_connections) | Service provider (built-in) connections written into connections.json, keyed by name, each an object passed through as authored. These are the in-process connectors (Azure Blob, Service Bus, SQL and friends), which use no managed connector infrastructure and therefore carry no access policy and no managed API id. | `any` | `{}` | no |
| <a name="input_storage_api_version"></a> [storage\_api\_version](#input\_storage\_api\_version) | API version used only with service SAS for the package storage account read (its allowSharedKeyAccess setting) and its listServiceSas action. Both are plain ARM calls that azapi does not check against its embedded schema, so there is no schema\_validation\_enabled to set for them. | `string` | `"2025-01-01"` | no |
| <a name="input_workflows"></a> [workflows](#input\_workflows) | The workflows to deploy, keyed by workflow name. The key becomes the folder name in the<br/>package, so it is the name shown in the portal and in every run history entry.<br/><br/>  definition  The workflow.json content, as a STRING, normally rendered with templatefile.<br/>              Two shapes are accepted, because both are what Azure gives you:<br/>                a Standard workflow.json   {"definition": {...}, "kind": "Stateful"}<br/>                a bare definition          {"$schema": ..., "triggers": {...}, ...}<br/>              A bare definition is wrapped with `kind` below. An already-wrapped shape keeps<br/>              its own kind unless `kind` is set here, which wins.<br/><br/>  kind        Stateful (default) or Stateless. Stateless has a 5 minute execution ceiling and<br/>              no run history, which is the wrong trade for almost every playbook: the Libre<br/>              DevOps standard says Stateful unless you have MEASURED that 5 minutes is always<br/>              enough.<br/><br/>There is no deploy\_tier here, unlike the Consumption module. Every workflow in a Standard app<br/>ships in one package and the host loads them together, so there is no ordering to express. | <pre>map(object({<br/>    definition = string<br/>    kind       = optional(string)<br/>  }))</pre> | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_deployment_id"></a> [deployment\_id](#output\_deployment\_id) | Resource id of the ZipDeploy extension the deployment is sent to. |
| <a name="output_deployment_status"></a> [deployment\_status](#output\_deployment\_status) | The Kudu deployment record from the last ZipDeploy: provisioningState, status (4 is success), complete and end\_time. Null when nothing was deployed in this run. |
| <a name="output_package_blob_name"></a> [package\_blob\_name](#output\_package\_blob\_name) | Name of the uploaded package blob, which carries the content hash. Null when package\_uri was supplied. |
| <a name="output_package_files"></a> [package\_files](#output\_package\_files) | The package contents by path, as deployed. Useful in a test to assert what was built without unzipping anything. |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | SHA256 of the built package. This is the promotion and rollback record: it is what changed when the deployment re-ran, and the only stable identity a Standard content deploy has. |
| <a name="output_package_uri"></a> [package\_uri](#output\_package\_uri) | The uploaded blob URL without the generated SAS, or the staged package\_uri as given. The output is sensitive because a staged URI may carry the caller's own SAS. |
| <a name="output_workflow_names"></a> [workflow\_names](#output\_workflow\_names) | The workflow names deployed, which are the folder names in the package and the names shown in the portal. |
<!-- END_TF_DOCS -->
