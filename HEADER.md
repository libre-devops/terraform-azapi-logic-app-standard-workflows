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
