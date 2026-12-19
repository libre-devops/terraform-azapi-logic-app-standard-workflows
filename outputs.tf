output "package_uri" {
  description = "Where the package lives, without any SAS: the uploaded blob's URL when the module built the package, or the staged package_uri as given. The SAS itself is ephemeral and never stored. Kept sensitive because a staged package_uri may carry the caller's own SAS."
  value       = local.package_location
  sensitive   = true
}

output "package_sha256" {
  description = "SHA256 of the built package. This is the promotion and rollback record: it is what changed when the deployment re-ran, and the only stable identity a Standard content deploy has."
  value       = local.build_package ? data.archive_file.package[0].output_sha256 : null
}

output "package_blob_name" {
  description = "Name of the uploaded package blob, which carries the content hash. Null when package_uri was supplied."
  value       = local.build_package ? azurerm_storage_blob.package[0].name : null
}

output "package_files" {
  description = "The package contents by path, as deployed. Useful in a test to assert what was built without unzipping anything."
  value       = keys(local.package_files)
}

output "workflow_names" {
  description = "The workflow names deployed, which are the folder names in the package and the names shown in the portal."
  value       = sort(keys(var.workflows))
}

output "deployment_id" {
  description = "Resource id of the ZipDeploy extension the deployment is sent to."
  value       = azapi_resource_action.deploy.resource_id
}

output "deployment_status" {
  description = "The Kudu deployment record from the last ZipDeploy: provisioningState, status (4 is success), complete and end_time. Null when nothing was deployed in this run."
  value       = try(azapi_resource_action.deploy.output.properties, null)
}
