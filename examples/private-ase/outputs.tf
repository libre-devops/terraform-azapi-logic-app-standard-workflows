output "ase_name" {
  description = "The App Service Environment v3: internal in internal mode, external in external mode."
  value       = local.ase_name
}

output "ase_zone" {
  description = "The ASE's domain suffix: every app answers on <app>.<this>, and its scm site on <app>.scm.<this>. Internal mode: <ase>.appserviceenvironment.net, a VNet-linked private zone. External mode: <ase>.p.azurewebsites.net in public DNS, plus a private zone for app 1's host name alone."
  value       = local.ase_zone
}

output "data_collection_endpoint_id" {
  description = "The DCE the workflows post to; its public network access is disabled."
  value       = module.data_collection.data_collection_endpoint_ids[local.dce_name]
}

output "deployment_ids" {
  description = "Map of app name to its ZipDeploy deployment record id: GET it through ARM to read the status (4 is success)."
  value = {
    (local.logic_app_1) = module.logic_app_1_workflows.deployment_id
    (local.logic_app_2) = module.logic_app_2_workflows.deployment_id
  }
}

output "logic_app_ids" {
  description = "Map of app name to its resource id."
  value       = module.logic_app_standard.logic_app_ids
}

output "logs_ingestion_uri" {
  description = "The logs ingestion URI the workflows read from the LOGS_INGESTION_URI app setting."
  value       = local.logs_ingestion_uri
}

output "outside_workspace_guid" {
  description = "The workspace (customer) id of the workspace outside the perimeter, which holds metrics and the resource logs of everything that is not a perimeter member. In external mode it is the main workspace."
  value       = module.log_analytics.workspace_guids[local.diag_law_name]
}

output "package_sha256" {
  description = "Map of app name to its deployed package hash: the promotion and rollback record."
  value = {
    (local.logic_app_1) = module.logic_app_1_workflows.package_sha256
    (local.logic_app_2) = module.logic_app_2_workflows.package_sha256
  }
}

output "package_storage_account_name" {
  description = "The deployment package account. The runner perimeter profile controls access to its public endpoint."
  value       = local.sa_name
}

output "perimeter_workspace_guid" {
  description = "The workspace (customer) id of the workspace inside the perimeter, which holds the perimeter's access logs and its members' resource logs. In internal mode it is the main workspace."
  value       = module.log_analytics.workspace_guids[local.nsp_law_name]
}

output "resource_group_name" {
  description = "The example's resource group. The flow log lives in the regional Network Watcher group."
  value       = local.rg_name
}

output "workspace_guid" {
  description = "The main Log Analytics workspace (customer) id, for az monitor log-analytics query: the proof rows and, in external mode, Microsoft Sentinel."
  value       = module.log_analytics.workspace_guids[local.law_name]
}

output "sentinel_automation_rule_id" {
  description = "External mode: the automation rule that runs the playbook on every new incident; the workspace id is everything before /providers/Microsoft.SecurityInsights. Null in internal mode."
  value       = local.external ? module.automation_rule[0].automation_rule_ids["run-sentinel-incident-playbook"] : null
}

output "sentinel_connection_id" {
  description = "External mode: the V2 azuresentinel connection the playbook uses. Null in internal mode."
  value       = local.external ? module.sentinel_connection[0].api_connection_ids[local.sentinel_connection] : null
}

output "sentinel_playbook_workflow_id" {
  description = "External mode: the playbook, app 1's sentinel-incident workflow (site id plus /workflows/<name>), as the automation rule names it. Null in internal mode."
  value       = local.external ? time_sleep.sentinel_roles[0].triggers.playbook_id : null
}
