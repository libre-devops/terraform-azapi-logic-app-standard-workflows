<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform AzAPI Logic App Standard Workflows

Logic App **Standard** workflows as code: rendered from templates, packaged with `connections.json`
and `host.json`, and deployed through the ARM ZipDeploy extension.

[![CI](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azapi-logic-app-standard-workflows?sort=semver&label=release)](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azapi-logic-app-standard-workflows)](./LICENSE)

---

## Overview

On Logic App Standard a workflow is not an ARM resource. It is a file, `<name>/workflow.json`, in
the app's content, next to `connections.json` and `host.json`. This module builds that content as
one zip, uploads it to a storage account and deploys it with the ARM ZipDeploy extension. That is
an ARM call, so basic authentication and the publishing profile can stay off, and a content change
shows in the plan as a new package hash. Each deployment replaces the app's whole content: to
remove a workflow, deploy a package without it.

The module owns content, never the host. The plan, runtime storage and site come from
[`libre-devops/logic-app-standard/azurerm`](https://registry.terraform.io/modules/libre-devops/logic-app-standard/azurerm),
from [`libre-devops/logic-app-standard/azapi`](https://registry.terraform.io/modules/libre-devops/logic-app-standard/azapi)
(the same inputs, and on an App Service Environment v3 a host with no storage keys), or from your
own configuration. App settings belong to the host; ZipDeploy changes none of them.

For Logic Apps Consumption, use
[`terraform-azapi-logic-app-workflow`](https://github.com/libre-devops/terraform-azapi-logic-app-workflow).
Its `templatefile` tokens work the same here. There is no `deploy_tier`, because the host loads
every workflow in the package together.

## The deployment package

Give packages a storage account of their own, never the app's runtime storage. The module uploads
a zip named by its content hash to an existing private container and gives the app a read-only SAS
for that one blob. Set `storage_use_azuread = true` on the azurerm provider, and grant the identity
running Terraform Storage Blob Data Contributor on the account. A new role assignment can take a
few minutes to reach the data plane: the minimal example waits 180 seconds with `time_sleep`.

| Runner | `package_storage.sas_type` | Needs |
|---|---|---|
| Azure CLI available (local shell, GitHub Actions with `azure/login`) | `"user_delegation"` (default) | `az` signed in as the Terraform identity, with Storage Blob Data Contributor at **account** scope. Shared keys can stay off. |
| No Azure CLI (HCP Terraform, images without `az`) | `"service"` | Shared key access on for the package account, plus `Microsoft.Storage/storageAccounts/read` and `listServiceSas/action`. |
| You stage the zip yourself | set `package_uri` instead | An HTTPS URL the app can reach. Terraform keeps it, and any credentials in it, in state. |

The default runs
[`az storage blob generate-sas --as-user --auth-mode login`](https://learn.microsoft.com/azure/storage/blobs/storage-blob-user-delegation-sas-create-cli).
It also runs when you plan an unchanged package, so `az` must be signed in for plans too. The SAS
lasts two hours; `package_storage.sas_expiry_hours` changes it, up to seven days. The signed URL is
sent in azapi's write-only `sensitive_body` and never stored in state, but provider debug output
can show it.

## Private networking

| Step | Who | Path | Needs |
|---|---|---|---|
| Upload the blob, get the user delegation key | the runner | blob data plane | a network path to the blob endpoint, and a data role |
| Get a service SAS, start ZipDeploy | Terraform | ARM | ARM permissions only |
| Fetch the package | the app | blob data plane | a network path from the app to the blob endpoint |

For a package account with public network access off:

- **The runner must be inside the network**, in a VNet that resolves
  `privatelink.blob.core.windows.net` to the private endpoint, or be allow-listed by egress IP on
  the account firewall. The `AzureServices` bypass does not cover a CI runner.
- **The app must reach the account.** On a Workflow Standard plan that means VNet integration with
  all traffic routed through it (the host module's `private_storage` does this) and the same
  private DNS zone linked to that VNet. A blob private endpoint is enough.

### App Service Environment v3

[`examples/private-ase`](./examples/private-ase) runs this module on an ASE v3. An app there is
already in the VNet, so the package fetch needs only the private DNS zone. Each app reaches its
runtime storage with a managed identity, with shared key access off. The default is an internal
ASE; `ase_mode = "external"` gives the ASE a public address so Microsoft Sentinel can run a
playbook on it, with access restricted to the `AzureSentinel` service tag. The example's README
covers both modes, cost, and the limits you will meet.

## Connections

`connections.json` is written in the Azure format: each managed API connection authenticates with
`ManagedServiceIdentity` (`managed_identity_auth`, default `true`), not the `Raw` key shape Visual
Studio Code writes locally. Standard uses V2 connections, and each needs an access policy for the
app's identity, which this module does not create.
[`libre-devops/api-connection/azapi`](https://registry.terraform.io/modules/libre-devops/api-connection/azapi)
5.1 or later creates both, and its `standard_managed_api_connections` output fits
`managed_api_connections` as it is.

A connection that reaches its target with a managed identity (Key Vault, Blob, Service Bus, Azure
Monitor Logs) also needs `target_audience`, the target's resource URL, or the target can answer
401. `identity_id` and `target_identity_id` select user-assigned identities; without them the app's
system-assigned identity is used. See
[Authenticate with managed identities](https://learn.microsoft.com/azure/logic-apps/authenticate-with-managed-identity)
(Standard tab).

```hcl
managed_api_connections = {
  for k, c in module.api_connection.standard_managed_api_connections : k => merge(c,
    k == "keyvault" ? { target_audience = "https://vault.azure.net" } : {},
  )
}
```

## Authoring workflows

1. Build the workflow in the designer.
2. Use **Download app content** on the app's Overview page, or copy one workflow's code view.
3. Paste each workflow into `templates/<name>.json.tftpl`.
4. Replace the values Terraform owns with `${tokens}`.
5. Plan.

A Standard `workflow.json` and a bare definition are both accepted, and the definition is never
reshaped, so a template stays diffable against a fresh export. The
[annotated WDL schema](https://github.com/libre-devops/terraform-azapi-logic-app-workflow/tree/main/schema)
validates it in your editor. A workflow copied from Consumption that reads
`@parameters('$connections')` fails the plan: on Standard an action names its connection with
`"connection": {"referenceName": "<name>"}`.

## Things to know

- **A restart during ZipDeploy fails the deployment**, with an empty error. Creating a diagnostic
  setting on the app restarts its deployment service for about 20 seconds. Pass the app id through
  something that waits for those writes, as `examples/private-ase` does with
  `time_sleep.apps_settled`, or apply again.
- **Stateless workflows** have a five minute limit and no run history. Workflows are Stateful
  unless `kind` says otherwise, and a check warns on each Stateless one.
- **Enhanced telemetry.** `app_insights_enhanced_telemetry = true` adds
  `"Runtime.ApplicationInsightTelemetryVersion": "v2"` to the default `host.json`. The app must be
  connected to Application Insights. With your own `host_json`, set the key there instead.

## Usage

```hcl
module "logic_app_workflows" {
  source  = "libre-devops/logic-app-standard-workflows/azapi"
  version = "~> 5.4"

  logic_app_id = module.logic_app_standard.logic_app_ids["logic-ldo-uks-prd-01"]

  # A package account of its own, never the app's runtime storage.
  package_storage = {
    storage_account_id = module.package_storage.ids["stldouksprdpkg001"]
    container_name     = module.package_storage.containers["stldouksprdpkg001/deployments"].name
  }

  # V2 connections with access policies, from libre-devops/api-connection/azapi 5.1 or later.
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

## Upgrading from 5.1.x to 5.2.0

- Run `terraform init` to get azapi 2.11 or later and `hashicorp/local` 2.7 or later.
- The default SAS is now a user delegation SAS from the Azure CLI. Sign the runner in with `az` and
  grant it Storage Blob Data Contributor on the package account, or set
  `package_storage.sas_type = "service"` before you upgrade.
- The first apply deploys the same zip once more.
- The `package_uri` output for a built package is now the blob URL with no SAS. Older state
  versions can still hold signed URLs, so protect them.

## Upgrading from 5.0.x to 5.1.0

5.0.x applies deployed the content and then failed after 30 minutes; 5.1.0 fixes this with no state
moves. The first apply deploys the same package once more. The plan now fails on a package account
with shared key access off and on the Consumption `$connections` parameter. `deployment_id` is now
the extension id, and `deployment_status` holds the deployment record.

## Upgrading from 1.x

5.0.0 needs azurerm `>= 5.0.0, < 6.0.0`, which registers no resource providers by default: list
`Microsoft.Storage` and `Microsoft.Web` in the provider's `resource_providers_to_register`, and
move the host module to `~> 5.0`. Nothing else changes.

## Examples

- [`examples/minimal`](./examples/minimal) - one Logic App on a WS1 plan, one workflow, and a
  package account from the storage-account module. The CI self-test applies it and then destroys it.
- [`examples/private-ase`](./examples/private-ase) - Logic Apps on an App Service Environment v3,
  internal or external (for Microsoft Sentinel), with private storage and no storage keys, a
  private package fetch, NSGs and a network security perimeter. Not in the self-test: an ASE bills
  from its first hour.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `app_package_sas_not_in_state` | `azapi_resource_action` | Move `packageUri` from body to `sensitive_body`, so that its SAS token is not stored in state. With the Libre DevOps module, use `package_storage`, and ignore this if you have to stage the package yourself with `package_uri`. |
| `app_package_over_https` | `azapi_resource_action` | Set `packageUri` to an https address, so that nobody can read or change the package on its way to the app. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-azure` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just plan`, `just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform
policies and their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy recipes mirror
the action; `just e2e` applies an example then always destroys it, defaulting to `minimal`, so
nothing is left running). Releasing is also `just`: `just increment-release [patch|minor|major]`
bumps, tags, and publishes a GitHub release, and the Terraform Registry picks up the tag.

`just test` runs `terraform test` offline with mocked providers, so it needs no Azure. It checks
what the module sends and stores; the minimal example's self-test checks the real deployment.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| `AVD-AZU-0012` | `azurerm_storage_account` in `libre-devops/logic-app-standard/azurerm` | Storage account network rules default action should be Deny | Raised inside the host module, which this module uses but does not own (Trivy follows registry module sources). The host module waives the same id: a Logic App Standard reaches its runtime storage from platform ranges unless `private_storage` adds private endpoints. Scoped to downloaded module paths. |
| `AVD-AZU-0012` | the `minimal` example's package account (`libre-devops/storage-account/azurerm`) | Storage account network rules default action should be Deny | The example sets `network_rules.default_action = "Allow"` on purpose: a hosted runner writes the package blob, and the `AzureServices` bypass does not cover it. To lock it down, allow-list the runner's egress IP or use a blob private endpoint with a runner inside the VNet (see Private networking). Scoped to `examples/`. |
| `AVD-AZU-0010` | the `private-ase` example's package account (`libre-devops/storage-account/azurerm`) | Storage account network rules should allow the trusted Microsoft services bypass | The example sets `bypass = ["None"]` on purpose: the apps fetch the package through the blob private endpoint, the runner writes it from its one allow-listed IP or from inside the VNet, and the account sits in a network security perimeter in Enforced mode, which does not honour trusted-service exceptions. Scoped to downloaded module paths. |

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.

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
| <a name="input_host_json"></a> [host\_json](#input\_host\_json) | host.json content, as a string. Defaults to the extension bundle host.json a new Standard project starts with. Override to pin a different bundle range or to set runtime options. | `string` | `null` | no |
| <a name="input_logic_app_id"></a> [logic\_app\_id](#input\_logic\_app\_id) | Resource id of the existing Logic App Standard site (Microsoft.Web/sites) the workflows deploy into. This module never creates the host: the plan, storage account and site come from libre-devops/logic-app-standard/azurerm, libre-devops/logic-app-standard/azapi or your own configuration. | `string` | n/a | yes |
| <a name="input_managed_api_connections"></a> [managed\_api\_connections](#input\_managed\_api\_connections) | Managed API connections written into connections.json, keyed by the name the workflows<br/>reference.<br/><br/>  - Standard uses V2 connections, and each needs an access policy granting the app's identity<br/>    access. This module does not create the policies. libre-devops/api-connection/azapi 5.1.0<br/>    or later creates them, and its standard\_managed\_api\_connections output fits this<br/>    variable as it is.<br/>  - managed\_identity\_auth (default true) writes {"type": "ManagedServiceIdentity"}, the Azure<br/>    format. The Visual Studio Code shape (Raw plus an appsetting key) does not work in Azure.<br/><br/>Two authentication blocks, as connections.json has them:<br/><br/>  - authentication: how the app reaches the connection's token store. identity\_id names a<br/>    user-assigned identity for it; null uses the app's system-assigned identity.<br/>  - connectionProperties.authentication: how the connection reaches its target, for a<br/>    connection whose own authentication is a managed identity (Key Vault, Blob, Service Bus<br/>    and so on). Set target\_audience to the target's resource URL (for example<br/>    "https://vault.azure.net") to write it; target\_identity\_id names a user-assigned identity<br/>    for it, null uses the system-assigned one. Without it a managed identity connection can<br/>    fail with a 401 from the target. | <pre>map(object({<br/>    connection_id          = string<br/>    managed_api_id         = string<br/>    connection_runtime_url = string<br/>    managed_identity_auth  = optional(bool, true)<br/>    identity_id            = optional(string)<br/>    target_audience        = optional(string)<br/>    target_identity_id     = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_package_blob_prefix"></a> [package\_blob\_prefix](#input\_package\_blob\_prefix) | Prefix for the package blob name inside the container. The content hash is always appended, so a content change is a new blob and the deploy is re-triggered. | `string` | `"logic-app-standard"` | no |
| <a name="input_package_output_path"></a> [package\_output\_path](#input\_package\_output\_path) | Where the built zip is written locally before upload. Defaults to the root module's .terraform directory, which is normally git-ignored. | `string` | `null` | no |
| <a name="input_package_storage"></a> [package\_storage](#input\_package\_storage) | Supply storage\_account\_id and an existing private container\_name on a separate package<br/>account. The runner needs access to its blob endpoint and permission to upload.<br/>sas\_type defaults to "user\_delegation". Sign in to the Azure CLI as the Terraform identity<br/>and grant Storage Blob Data Contributor at account scope. Shared key access can stay off.<br/>Use "service" on runners without the CLI. This needs shared key access enabled and the<br/>Microsoft.Storage/storageAccounts/read and listServiceSas/action permissions on the account.<br/>Both signatures allow HTTPS reads of one blob. sas\_expiry\_hours defaults to two hours.<br/>Leave null and set package\_uri instead if you stage the package yourself. | <pre>object({<br/>    storage_account_id = string<br/>    container_name     = string<br/>    sas_expiry_hours   = optional(number, 2)<br/>    sas_type           = optional(string, "user_delegation")<br/>  })</pre> | `null` | no |
| <a name="input_package_uri"></a> [package\_uri](#input\_package\_uri) | A URI the platform can GET the package from, when you stage it yourself. Mutually exclusive with package\_storage: the module then deploys this URI and builds nothing. | `string` | `null` | no |
| <a name="input_service_provider_connections"></a> [service\_provider\_connections](#input\_service\_provider\_connections) | Service provider (built-in) connections written into connections.json, keyed by name, each an object passed through as written. These are the built-in connectors (Azure Blob, Service Bus, SQL and others), which run in the app and need no access policy or managed API id. | `any` | `{}` | no |
| <a name="input_storage_api_version"></a> [storage\_api\_version](#input\_storage\_api\_version) | API version for the package storage account calls made with the service SAS only: reading allowSharedKeyAccess and the listServiceSas action. azapi does not check these calls against its schema, so they have no schema\_validation\_enabled setting. | `string` | `"2025-01-01"` | no |
| <a name="input_workflows"></a> [workflows](#input\_workflows) | The workflows to deploy, keyed by workflow name. The key is the folder name in the package<br/>and the name shown in the portal and in run history.<br/><br/>  definition  The workflow.json content as a string, normally rendered with templatefile.<br/>              Two shapes are accepted:<br/>                a Standard workflow.json   {"definition": {...}, "kind": "Stateful"}<br/>                a bare definition          {"$schema": ..., "triggers": {...}, ...}<br/>              A bare definition is wrapped with `kind` below. A wrapped one keeps its own<br/>              kind unless `kind` is set here.<br/><br/>  kind        Stateful (default) or Stateless. Stateless has a 5 minute limit and no run<br/>              history; use it only when every run is sure to finish within 5 minutes.<br/><br/>All workflows ship in one package and the host loads them together, so there is no ordering<br/>to set. | <pre>map(object({<br/>    definition = string<br/>    kind       = optional(string)<br/>  }))</pre> | n/a | yes |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_deployment_id"></a> [deployment\_id](#output\_deployment\_id) | Resource id of the ZipDeploy extension the deployment is sent to. |
| <a name="output_deployment_status"></a> [deployment\_status](#output\_deployment\_status) | The Kudu deployment record from the last ZipDeploy: provisioningState, status (4 is success), complete and end\_time. Null when nothing was deployed in this run. |
| <a name="output_package_blob_name"></a> [package\_blob\_name](#output\_package\_blob\_name) | Name of the uploaded package blob, which carries the content hash. Null when package\_uri was supplied. |
| <a name="output_package_files"></a> [package\_files](#output\_package\_files) | The package contents by path, as deployed. Useful in tests to check what was built without unzipping it. |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | SHA256 of the built package: the record of what was deployed, for promotion and rollback. Null when package\_uri was supplied. |
| <a name="output_package_uri"></a> [package\_uri](#output\_package\_uri) | The uploaded blob URL without the generated SAS, or the staged package\_uri as given. The output is sensitive because a staged URI may carry the caller's own SAS. |
| <a name="output_workflow_names"></a> [workflow\_names](#output\_workflow\_names) | The workflow names deployed, which are the folder names in the package and the names shown in the portal. |
<!-- END_TF_DOCS -->
