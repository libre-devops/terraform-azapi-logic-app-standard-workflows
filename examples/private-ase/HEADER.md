<!--
  Header for the private-ase example README. Edit this file, then regenerate the README; the
  section between the markers comes from terraform-docs (see .terraform-docs.yml), which also
  embeds the example's main.tf.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Private App Service Environment example

Two Logic App Standard apps on an internal (ILB) App Service Environment v3, fully private: runtime
storage, the deployment package fetch, the Azure Monitor ingestion path and an app-to-app call all
stay inside the VNet. Every supporting resource comes from a libre-devops Registry module; this
module deploys the workflows. Not part of the CI self-test.

## Cost and time

Read this before applying.

- **Time.** An ASE v3 takes 2 to 4 hours to create (Microsoft Learn says "more than one hour") and
  over an hour to delete. A proof run, apply to destroy, is about 8 hours of wall clock.
- **Floor.** An ASE v3 bills at least one Windows I1v2 instance per hour even when it is empty. The
  one I1v2 plan here is that instance, so the charge is not added twice.
- **Prices.** UK South retail prices from the
  [Azure Retail Prices API](https://prices.azure.com/api/retail/prices) on 18 December 2026, pay as
  you go, before tax:

  | Meter | Price | Here |
  |---|---|---|
  | App Service Isolated v2, Windows I1v2 | GBP 0.4308 (USD 0.565) per hour | 1 instance |
  | Private endpoint | GBP 0.0076 (USD 0.01) per hour | 10 endpoints |
  | Private DNS zone | GBP 0.3813 (USD 0.50) per month, plus GBP 0.305 per million queries | 9 zones |
  | Log Analytics ingestion | GBP 2.196 per GB after the free allowance | a few rows |

- **One 8 hour run:** about GBP 3.45 for the I1v2, GBP 0.61 for the endpoints, up to GBP 3.43 for
  the zones, and pennies for storage, ingestion and queries: under GBP 8 (about USD 10).
- **Forgotten for a month:** about GBP 315 for the I1v2 and GBP 55 for the endpoints.
- **No meter.** NSGs, the network security perimeter, the Azure Monitor private link scope, the DCE
  and the DCR have no meter in the retail price list. Microsoft Learn publishes no price for a
  network security perimeter either, so treat it as free but unconfirmed.

Destroy straight after the proof, and check that nothing is left behind.

## Why an App Service Environment, and why private

Microsoft's own comparison says private inbound access, or removing public exposure, does not on its
own need an ASE: a Workflow Standard (WS) plan with VNet integration and private endpoints gets
there. An ASE is for the rest of the list below.

| | WS plan, VNet integration, private endpoints | Internal ASE v3 |
|---|---|---|
| Compute | Dedicated workers, but the front ends and file servers are shared with other customers. | Single tenant: the whole environment, front ends included, is yours. Dedicated hosts are optional (I1v2 to I3v2, at extra cost). |
| Inbound | A private endpoint per app on the shared front ends, with public access turned off per app. The scm site uses the same endpoint through its own DNS record. | No public endpoint at all: every app and scm site answers on your internal load balancer's IP in the ASE subnet. |
| Outbound | Regional VNet integration, with route-all set per app. | All outbound traffic leaves from the ASE subnet by default, so one route table or firewall covers every app. |
| NSGs | Inbound through the private endpoint's subnet, outbound through the integration subnet. | Inbound and outbound on the ASE subnet, including the platform's non-HTTP ports. |
| Storage keys | Must stay on: Learn says key access cannot be disabled for Standard on the Workflow Service Plan. | Can be disabled once host storage authenticates with a managed identity (see the first caveat). |
| Scale | WS1 to WS3. | Isolated v2: I1v2 to I6v2 and memory-optimised I1mv2 to I5mv2 in UK South, up to 100 instances per plan and 200 per ASE. |
| Cost floor | Per plan instance. | One Windows I1v2 billed even when the ASE is empty: GBP 0.4308 an hour, about GBP 315 a month (UK South retail, 18 December 2026). |
| Change speed | Minutes. | Hours to create, slow to delete, and slower to scale out than the multitenant service. |

### Why it is a common enterprise pattern

- **Security baselines map straight onto it.** No public endpoints, all egress through a firewall,
  dedicated compute, and no shared-key storage (the built-in Azure Policy "Storage accounts should
  prevent shared key access"). An ASE gives the first three at environment level and makes the
  fourth possible.
- **One network boundary to audit.** On an ASE the network controls sit outside the apps'
  configuration. On the multitenant service each feature is enabled per app, and RBAC or a policy
  has to stop anyone changing it.

### When not to use it

A handful of apps, no requirement for single tenancy or keyless host storage, or a need to stay
cheap and fast to change. A WS plan with VNet integration, private endpoints, NSGs and a network
security perimeter gets most of the way for far less; the host module's
[`private` example](https://github.com/libre-devops/terraform-azurerm-logic-app-standard/tree/main/examples/private)
is that shape.

### Two caveats

- **Keyless host storage is not reachable from azurerm.** Turning storage keys off needs host
  storage that authenticates with a managed identity (the `AzureWebJobsStorage__*` settings Learn
  documents). `azurerm_logic_app_standard` cannot do that: it takes the account key, or a Key Vault
  secret holding a connection string, and the request for a keyless option
  ([azurerm #25419](https://github.com/hashicorp/terraform-provider-azurerm/issues/25419)) was
  closed as not planned. The keyless path needs a host built with azapi. This example keeps keys on.
- **An ASE does not make managed API connectors private.** Managed connections are hosted in
  Microsoft's global, multitenant connector service and reached through each connection's
  `connectionRuntimeUrl`. For a fully private workflow use the built-in connectors, which run in the
  same process as the Logic Apps runtime: HTTP with a managed identity (as here), Service Bus, Blob
  and Key Vault among them.

### Where the reasons show up in this example

- **The internal ASE:** single-tenant compute, no public inbound, and environment-level networking.
- **Private runtime storage:** each app's account has public access off and four private
  endpoints, the shape the storage-key and firewall baselines expect.
- **Private package fetch:** the apps pull their package through a blob private endpoint; the only
  public address the package account admits is the runner's, and none with a VNet runner.
- **Private DCE and private link scope:** the DCE has no public endpoint and ingestion is private
  only, so a row in the workspace can only have arrived through the VNet.
- **App-to-app call over the internal load balancer:** inbound traffic between apps never leaves the
  ASE's VNet.
- **NSGs:** the subnet-level inbound control an ASE supports, with only the required ports open.
- **Network security perimeter:** one place that governs the public endpoints of the PaaS resources
  and logs every allowed and denied access.

Sources:
[App Service Environment overview](https://learn.microsoft.com/azure/app-service/environment/overview),
[ASE v3 and multitenant comparison](https://learn.microsoft.com/azure/app-service/environment/ase-multi-tenant-comparison),
[ASE networking](https://learn.microsoft.com/azure/app-service/environment/networking),
[Create an ASE](https://learn.microsoft.com/azure/app-service/environment/creation),
[App Service private endpoints](https://learn.microsoft.com/azure/app-service/overview-private-endpoint),
[Standard host storage with a managed identity](https://learn.microsoft.com/azure/logic-apps/create-single-tenant-workflows-azure-portal#set-up-managed-identity-access-to-your-storage-account),
[Built-in and managed connectors](https://learn.microsoft.com/azure/logic-apps/custom-connector-overview),
[Prevent Shared Key authorization](https://learn.microsoft.com/azure/storage/common/shared-key-authorization-prevent),
[azurerm #25419](https://github.com/hashicorp/terraform-provider-azurerm/issues/25419).

## What it builds

| Part | Module |
|---|---|
| VNet with an ASE subnet (delegated, /24) and a private endpoint subnet | `libre-devops/network/azurerm` |
| One NSG per subnet; an optional rule for a VNet runner | `libre-devops/nsg/azurerm`, `libre-devops/nsg-rules/azurerm` |
| Internal ASE v3, its `<ase>.appserviceenvironment.net` zone and `@`, `*`, `*.scm` records | `libre-devops/app-service-environment/azurerm`, `libre-devops/private-dns-zone/azurerm`, `libre-devops/private-dns-records/azurerm` |
| One I1v2 Windows plan on the ASE, two Logic Apps with private runtime storage and Always On | `libre-devops/logic-app-standard/azurerm` |
| Eight runtime storage private endpoints, one package blob endpoint, one Azure Monitor endpoint | `libre-devops/private-endpoint/azurerm` |
| Package account with its `deployments` container | `libre-devops/storage-account/azurerm` |
| Workspace with the `LogicAppPrivateProof_CL` table; workspace-based Application Insights | `libre-devops/log-analytics-workspace/azurerm`, `libre-devops/application-insights/azurerm` |
| DCE (public access off) and logs ingestion DCR | `libre-devops/data-collection/azurerm` |
| Azure Monitor private link scope, ingestion private only | `libre-devops/monitor-private-link-scope/azurerm` |
| Network security perimeter and its access logs | `libre-devops/network-security-perimeter/azurerm`, `libre-devops/diagnostic-settings/azurerm` |
| Role grants (package writer, DCR publishers, the peer caller) | `libre-devops/role-assignment/azurerm` |
| The runner's IP | `libre-devops/get-ip-address/external` |
| The workflows, one package per app | this module |

App 1 runs `private-proof` (every five minutes, one row to the DCE) and `called-by-peer` (a Request
trigger that writes a row naming its caller). App 2 runs `private-proof` and `call-peer`, which asks
ARM for app 1's trigger callback URL with its own identity and posts to it. That URL's host is
`<app 1>.<ase>.appserviceenvironment.net`, which the VNet-linked ASE zone resolves to the internal
load balancer. The URL is fetched at run time, so it is never in Terraform state, and secure inputs
and outputs keep its SAS out of run history.

The workflows read the logs ingestion URI from the `LOGS_INGESTION_URI` app setting through
`parameters.json` (`@appsetting()` is documented there), so a rebuilt DCR changes an app setting,
not the package.

## What is private, and what still needs the runner's IP

- **Never public:** the apps and their scm sites (internal load balancer only), both runtime
  accounts, the DCE, Application Insights ingestion and workspace ingestion.
- **Public for the runner only:** the package upload is a data-plane write from wherever Terraform
  runs, so with `allow_runner_ip = true` (the default) the package account admits the runner's
  egress IP: firewall default Deny, no trusted-service bypass, and a perimeter inbound rule for that
  one address. The same rule lets the runner query the workspace for the proof below.
- **No network path needed:** minting the package SAS and starting ZipDeploy are ARM calls.

For a runner inside the VNet (or a peered one), set `allow_runner_ip = false` and pass its subnet
in `runner_address_prefixes`. The package account's public endpoint is then off, the perimeter has
no inbound rule, and the private endpoint subnet's NSG admits the runner on 443. The runner's
network must resolve `privatelink.blob.core.windows.net` to the private endpoint, and the
verification queries then run from inside the network too.

If the perimeter in Enforced mode blocks something unexpected during a live run, set
`nsp_access_mode = "Learning"`: each resource then falls back to its own firewall when no perimeter
rule matches, and the access logs show what Enforced would have denied.

## How to verify

Run these from `examples/private-ase` after the apply, from the runner's IP (the perimeter admits
nothing else to the workspace). Every command reads; none changes anything. Allow up to 30 minutes
for the first rows: a new role grant on the DCR can return 403 for that long, and the perimeter's
access logs are sampled every 30 minutes.

```bash
rg=$(terraform output -raw resource_group_name)
ws=$(terraform output -raw workspace_guid)

# 1. The content landed: each app's ZipDeploy record. Status 4 is success.
for id in $(terraform output -json logic_app_ids | jq -r '.[]'); do
  az rest --method get \
    --url "https://management.azure.com${id}/deployments?api-version=2024-04-01" \
    --query "value[].{id:name, status:properties.status, complete:properties.complete, end:properties.end_time}" \
    --output table
done

# 2. Rows arrived through the private DCE: a private-proof row from each app, and called-by-peer
#    rows from app 1 whose Message is "called by <app 2>" (the app-to-app call over the ILB).
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | summarize rows = count(), last = max(TimeGenerated) by App, Workflow, Message"

# 3. The DCE has no public endpoint: prints Disabled.
az rest --method get \
  --url "https://management.azure.com$(terraform output -raw data_collection_endpoint_id)?api-version=2023-03-11" \
  --query properties.networkAcls.publicNetworkAccess --output tsv

# 4. The runtime accounts are off the public network; the package account denies by default with
#    no bypass.
az storage account list --resource-group "$rg" --output table \
  --query "[].{name:name, publicNetworkAccess:publicNetworkAccess, defaultAction:networkRuleSet.defaultAction, bypass:networkRuleSet.bypass}"

# 5. The ASE is internal.
az appservice ase show --name "$(terraform output -raw ase_name)" --resource-group "$rg" \
  --query "{name:name, internalLoadBalancingMode:internalLoadBalancingMode}" --output table

# 6. The perimeter's access logs: Private rows (NspPrivateInboundAllowed) for the runtime accounts
#    show the apps reaching storage through their private endpoints; Denied rows show public
#    attempts the perimeter refused.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "NSPAccessLogs | summarize events = sum(coalesce(Count, 1)) by Category, TrafficType, ResultAction, ServiceResourceId"
```

To see a denial land in step 6, send one anonymous read to the package account from any network
other than the runner's (a phone hotspot will do). It returns 403 and is logged as
`NspPublicInboundPerimeterRulesDenied`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' \
  "https://$(terraform output -raw package_storage_account_name).blob.core.windows.net/deployments?restype=container&comp=list"
```

## What only a live run proves

Validated and planned against a real subscription (104 resources); never applied. These rest on
Microsoft's documentation, not an observed run:

- that ARM ZipDeploy reaches the Kudu site of an app on an internal ASE, and that the apps fetch
  the package through the blob private endpoint;
- that the ASE builds on this subnet with default outbound access on and the NSGs in place;
- that rows reach the workspace through the DCE and the private link scope with ingestion private
  only, and that Application Insights telemetry follows the same path;
- that the callback URL's host is the ASE domain, resolves to the internal load balancer, and
  presents a certificate the HTTP action accepts;
- that the perimeter in Enforced mode lets the upload and the queries in from the runner's IP and
  leaves the private endpoints alone, and that Application Insights data still lands in a
  workspace inside the perimeter;
- that the subscription has Isolated v2 capacity in UK South.
