output "ase_name" {
  description = "The internal App Service Environment v3."
  value       = local.ase_name
}

output "ase_zone" {
  description = "The ASE's private DNS zone: every app answers on <app>.<this>, and its scm site on <app>.scm.<this>."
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

output "package_sha256" {
  description = "Map of app name to its deployed package hash: the promotion and rollback record."
  value = {
    (local.logic_app_1) = module.logic_app_1_workflows.package_sha256
    (local.logic_app_2) = module.logic_app_2_workflows.package_sha256
  }
}

output "package_storage_account_name" {
  description = "The deployment package account: public only for the runner's IP, or not at all with allow_runner_ip = false."
  value       = local.sa_name
}

output "resource_group_name" {
  description = "The resource group holding everything this example builds."
  value       = local.rg_name
}

output "workspace_guid" {
  description = "The Log Analytics workspace (customer) id, for az monitor log-analytics query."
  value       = module.log_analytics.workspace_guids[local.law_name]
}
